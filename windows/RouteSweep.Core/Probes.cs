using System.Diagnostics;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace RouteSweep.Core;

public sealed record PingSample(
    int Transmitted,
    int Received,
    double AvgMs,
    double StddevMs,
    double Loss);

public sealed record FetchSample(
    double Seconds,
    int Bytes,
    int StatusCode,
    string? ExitIp,
    string? ExitCountry)
{
    public bool Succeeded => StatusCode >= 200 && StatusCode < 400 && Bytes > 0;
}

public static class Probes
{
    private static readonly HttpClient SharedHttp = CreateHttpClient();

    private static HttpClient CreateHttpClient()
    {
        var handler = new SocketsHttpHandler
        {
            AllowAutoRedirect = true,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate,
            PooledConnectionLifetime = TimeSpan.FromSeconds(15),
            ConnectTimeout = TimeSpan.FromSeconds(12)
        };
        var client = new HttpClient(handler, disposeHandler: true);
        client.DefaultRequestHeaders.UserAgent.ParseAdd("RouteSweep/0.4.0");
        return client;
    }

    /// <summary>
    /// Resolves an IPv4 address only (never IPv6), with strict cancellation and timeout.
    /// </summary>
    public static async Task<string?> ResolveIpv4Async(string host, double timeoutSeconds, CancellationToken ct)
    {
        if (IPAddress.TryParse(host, out var parsed) && parsed.AddressFamily == AddressFamily.InterNetwork)
            return parsed.ToString();

        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(timeoutSeconds, 0.5, 10.0)));
        try
        {
            var addrs = await Dns.GetHostAddressesAsync(host, AddressFamily.InterNetwork, cts.Token).ConfigureAwait(false);
            return addrs.FirstOrDefault(a => a.AddressFamily == AddressFamily.InterNetwork)?.ToString();
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch
        {
            return null;
        }
    }

    /// <summary>
    /// Non-blocking IPv4 TCP connect handshake with strict timeout and zero leaked sockets.
    /// </summary>
    public static async Task<double?> TcpConnectSecondsAsync(string ipv4, int port, double timeoutSeconds, CancellationToken ct)
    {
        if (!IPAddress.TryParse(ipv4, out var addr) || addr.AddressFamily != AddressFamily.InterNetwork)
            return null;

        using var client = new TcpClient(AddressFamily.InterNetwork);
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(timeoutSeconds, 0.4, 8.0)));

        var sw = Stopwatch.StartNew();
        try
        {
            await client.ConnectAsync(addr, port, cts.Token).ConfigureAwait(false);
            sw.Stop();
            return Math.Max(0.001, sw.Elapsed.TotalSeconds);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch
        {
            return null;
        }
    }

    /// <summary>
    /// OS-language-independent native ICMP ping via .NET NetworkInformation (IcmpSendEcho on Windows).
    /// Avoids localized ping.exe output parsing bugs across Persian/German/Russian/French Windows OSes.
    /// </summary>
    public static async Task<PingSample?> PingAsync(string host, int count, double timeoutSeconds, CancellationToken ct)
    {
        int n = Math.Clamp(count, 1, 20);
        int perReplyMs = Math.Clamp((int)(timeoutSeconds * 1000.0 / n), 300, 3000);

        string? ip = await ResolveIpv4Async(host, Math.Min(timeoutSeconds, 3.0), ct).ConfigureAwait(false);
        if (string.IsNullOrEmpty(ip)) return null;

        var samples = new List<double>(n);
        int sent = 0;

        for (int i = 0; i < n; i++)
        {
            ct.ThrowIfCancellationRequested();
            sent++;
            try
            {
                using var pinger = new Ping();
                var pingTask = pinger.SendPingAsync(ip, perReplyMs);
                var delayTask = Task.Delay(perReplyMs + 350, ct);
                var winner = await Task.WhenAny(pingTask, delayTask).ConfigureAwait(false);
                ct.ThrowIfCancellationRequested();

                if (winner == pingTask)
                {
                    var reply = await pingTask.ConfigureAwait(false);
                    if (reply.Status == IPStatus.Success)
                        samples.Add(Math.Max(0.5, reply.RoundtripTime));
                }
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                throw;
            }
            catch
            {
                // Treat ICMP error as a lost packet rather than crashing the sweep.
            }

            if (i < n - 1)
                await Task.Delay(180, ct).ConfigureAwait(false);
        }

        return ComputePingSample(sent, samples);
    }

    public static PingSample ComputePingSample(int transmitted, IReadOnlyList<double> rttSamples)
    {
        int sent = Math.Max(1, transmitted);
        int received = rttSamples.Count;
        double loss = Math.Clamp((double)(sent - received) / sent, 0.0, 1.0);
        if (received == 0)
            return new PingSample(sent, 0, 0.0, 0.0, loss);

        double avg = rttSamples.Average();
        double variance = rttSamples.Sum(v => (v - avg) * (v - avg)) / received;
        double stddev = Math.Sqrt(Math.Max(0.0, variance));
        return new PingSample(sent, received, avg, stddev, loss);
    }

    /// <summary>
    /// Performs a real TLS HTTP GET request through the active tunnel and parses Cloudflare trace fields.
    /// </summary>
    public static async Task<FetchSample?> FetchAsync(string url, double timeoutSeconds, CancellationToken ct)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) ||
            (uri.Scheme != Uri.UriSchemeHttps && uri.Scheme != Uri.UriSchemeHttp))
        {
            return null;
        }

        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(timeoutSeconds, 2.0, 30.0)));

        var sw = Stopwatch.StartNew();
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, uri);
            req.Headers.CacheControl = new System.Net.Http.Headers.CacheControlHeaderValue { NoCache = true };

            using var resp = await SharedHttp.SendAsync(req, HttpCompletionOption.ResponseContentRead, cts.Token).ConfigureAwait(false);
            var body = await resp.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false);
            sw.Stop();

            return ParseFetchBody(body, sw.Elapsed.TotalSeconds, (int)resp.StatusCode);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch
        {
            return null;
        }
    }

    public static FetchSample ParseFetchBody(string body, double seconds, int statusCode)
    {
        string? exitIp = null;
        string? exitCountry = null;

        foreach (var raw in (body ?? "").Replace("\r\n", "\n").Split('\n'))
        {
            var line = raw.Trim();
            if (line.StartsWith("ip=", StringComparison.OrdinalIgnoreCase))
                exitIp = line[3..].Trim();
            else if (line.StartsWith("loc=", StringComparison.OrdinalIgnoreCase))
                exitCountry = line[4..].Trim();
        }

        int bytes = System.Text.Encoding.UTF8.GetByteCount(body ?? "");
        return new FetchSample(Math.Max(0.001, seconds), bytes, statusCode, exitIp, exitCountry);
    }
}
