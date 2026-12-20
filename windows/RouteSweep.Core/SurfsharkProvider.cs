using System.Reflection;
using System.Text.Json;

namespace RouteSweep.Core;

/// <summary>
/// Direct non-destructive Surfshark cluster benchmarker for Windows.
/// Probes Surfshark's live cluster hostnames via IPv4 DNS + TCP 1443/443 handshake + native ICMP ping.
/// Never disconnects, modifies, or touches the user's active VPN connection.
/// </summary>
public sealed class SurfsharkProvider : IVpnProvider
{
    public ProviderKind Kind => ProviderKind.Surfshark;
    public string DisplayName => "Surfshark";
    public bool ManagesSystemTunnel => false;

    private static readonly IReadOnlyList<ProtocolOption> Protocols =
    [
        new("dausos", "Dausos (TLS 443 · Post-Quantum)",
            "Surfshark's post-quantum protocol. Probes TCP port 443 (Dausos TLS 1.3 control channel) plus live ping/jitter without touching your current VPN.",
            Array.Empty<int>()),
        new("wireguard", "WireGuard",
            "Tests Surfshark server reachability, port 443/1443 readiness, and live ping/jitter without touching your current VPN.",
            Array.Empty<int>()),
        new("openvpntcp", "OpenVPN TCP (1443/443)",
            "Tests direct TCP handshake reachability on Surfshark's OpenVPN TCP port 1443 (with 443 fallback) — ideal for restricted networks.",
            Array.Empty<int>()),
        new("openvpnudp", "OpenVPN UDP (1194)",
            "Tests DNS resolution, ICMP latency/packet loss, and server reachability to each Surfshark cluster.",
            Array.Empty<int>())
    ];

    private static string? FindInstallDir() =>
        VpnClientLocator.FindInstallDirectory(
            ["Surfshark"],
            ["Surfshark"]);

    private static string? FindAppExe(string? installDir) =>
        VpnClientLocator.FindExecutable(
            installDir,
            ["Surfshark.exe"],
            ["Surfshark.exe"]);

    public Task<ProviderStatus> ProbeStatusAsync(CancellationToken ct = default)
    {
        var dir = FindInstallDir();
        var exe = FindAppExe(dir);
        var version = VpnClientLocator.ReadFileVersion(exe);
        var (vpnUp, _) = VpnClientLocator.DetectActiveVpnAdapter("surfshark");
        var tunnel = vpnUp ? TunnelState.Connected : TunnelState.Disconnected;

        string detail = exe is null
            ? "Works without installing · Direct server check"
            : tunnel == TunnelState.Connected
                ? "Connected · Direct check (keeps active VPN)"
                : "Detected · Direct check (keeps active VPN)";

        return Task.FromResult(new ProviderStatus(
            CliPath: exe ?? AppPaths.CachedSurfsharkLocations,
            Installed: true,
            LoggedIn: true,
            Detail: detail,
            Tunnel: tunnel,
            PublicIp: null,
            Advisory: null,
            AppVersion: version,
            AppPath: exe,
            ManagesSystemTunnel: false));
    }

    public Task<IReadOnlyList<ProtocolOption>> ProtocolOptionsAsync(CancellationToken ct = default)
        => Task.FromResult(Protocols);

    public Task<IReadOnlyList<VpnLocation>> LoadLocationsAsync(CancellationToken ct = default)
    {
        if (File.Exists(AppPaths.CachedSurfsharkLocations))
        {
            var cached = ParseClustersJson(File.ReadAllText(AppPaths.CachedSurfsharkLocations));
            if (cached.Count > 0) return Task.FromResult<IReadOnlyList<VpnLocation>>(cached);
        }

        var installDir = FindInstallDir();
        var appClusters = VpnClientLocator.FindResourceFile(installDir, "clusters.json");
        if (appClusters is not null && File.Exists(appClusters))
        {
            var local = ParseClustersJson(File.ReadAllText(appClusters));
            if (local.Count > 0) return Task.FromResult<IReadOnlyList<VpnLocation>>(local);
        }

        var embedded = ReadEmbeddedResource("RouteSweep.Core.surfshark_clusters.json");
        if (!string.IsNullOrEmpty(embedded))
        {
            var locs = ParseClustersJson(embedded);
            if (locs.Count > 0) return Task.FromResult<IReadOnlyList<VpnLocation>>(locs);
        }

        return Task.FromResult<IReadOnlyList<VpnLocation>>(Array.Empty<VpnLocation>());
    }

    public async Task<int> RefreshLocationsAsync(CancellationToken ct = default)
    {
        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(14) };
        http.DefaultRequestHeaders.UserAgent.ParseAdd("RouteSweep/0.4.0");

        try
        {
            var json = await http.GetStringAsync("https://api.surfshark.com/v4/server/clusters/all", ct).ConfigureAwait(false);
            var parsed = ParseClustersJson(json);
            if (parsed.Count > 0)
            {
                Directory.CreateDirectory(AppPaths.SupportDirectory);
                await File.WriteAllTextAsync(AppPaths.CachedSurfsharkLocations, json, ct).ConfigureAwait(false);
                return parsed.Count;
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch { }

        var fallback = await LoadLocationsAsync(ct).ConfigureAwait(false);
        return fallback.Count;
    }

    public static List<VpnLocation> ParseClustersJson(string json)
    {
        var list = new List<VpnLocation>();
        if (string.IsNullOrWhiteSpace(json)) return list;

        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Array) return list;

            foreach (var item in doc.RootElement.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object) continue;
                string country = FirstString(item, "country", "countryName") ?? "Unknown";
                string countryCode = FirstString(item, "countryCode", "code") ?? "";
                string location = FirstString(item, "location", "city") ?? "";
                string host = FirstString(item, "connectionName", "hostname", "host", "domain") ?? "";
                string region = FirstString(item, "region") ?? "";

                if (string.IsNullOrWhiteSpace(country) || string.IsNullOrWhiteSpace(host)) continue;

                list.Add(new VpnLocation(
                    Id: host,
                    City: string.IsNullOrWhiteSpace(location) ? host : location,
                    Node: host,
                    Country: country,
                    CountryCode: countryCode.ToUpperInvariant(),
                    Continent: region,
                    IsPremium: false));
            }
        }
        catch
        {
            return new List<VpnLocation>();
        }

        return list
            .OrderBy(l => l.Country, StringComparer.OrdinalIgnoreCase)
            .ThenBy(l => l.City, StringComparer.OrdinalIgnoreCase)
            .ThenBy(l => l.Node, StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    public async Task<SweepResult?> ProbeDirectRouteAsync(
        RouteTarget target,
        SweepOptions options,
        string probeHost,
        string probeUrl,
        CancellationToken ct = default)
    {
        var result = new SweepResult { Target = target };
        string hostname = target.Location.Node.Contains('.') ? target.Location.Node : target.Identifier;
        if (!hostname.Contains('.'))
        {
            result.FailureReason = $"Missing Surfshark server hostname for {target.Location.City}";
            return result;
        }

        ct.ThrowIfCancellationRequested();
        double probeTimeout = Math.Clamp(options.ConnectTimeout, 2.5, 4.5);

        string? ip = await Probes.ResolveIpv4Async(hostname, Math.Min(probeTimeout, 3.5), ct).ConfigureAwait(false);
        if (string.IsNullOrEmpty(ip))
        {
            result.FailureReason = $"DNS did not resolve {hostname}";
            return result;
        }

        result.ExitIp = ip;
        result.ExitCountry = string.IsNullOrEmpty(target.Location.CountryCode) ? null : target.Location.CountryCode;
        ct.ThrowIfCancellationRequested();

        int[] tcpPorts = target.Proto switch
        {
            "dausos" => [443],
            "openvpntcp" => [1443, 443],
            _ => [443, 1443]
        };
        double? tcpSeconds = null;
        foreach (int port in tcpPorts)
        {
            ct.ThrowIfCancellationRequested();
            tcpSeconds = await Probes.TcpConnectSecondsAsync(ip, port, Math.Min(probeTimeout, 3.0), ct).ConfigureAwait(false);
            if (tcpSeconds.HasValue) break;
        }

        ct.ThrowIfCancellationRequested();

        int pingCount = Math.Clamp(options.PingCount, 2, 4);
        var ping = await Probes.PingAsync(ip, pingCount, Math.Min(probeTimeout, 4.0), ct).ConfigureAwait(false);
        ct.ThrowIfCancellationRequested();

        if (ping is not null && ping.Received > 0)
        {
            result.PingMs = ping.AvgMs;
            result.JitterMs = ping.StddevMs;
            result.PacketLoss = ping.Loss;
        }

        switch (target.Proto)
        {
            case "dausos":
                if (tcpSeconds.HasValue)
                {
                    result.ConnectSeconds = tcpSeconds.Value;
                    result.FetchSeconds = tcpSeconds.Value;
                    result.FetchSucceeded = true;
                    if (result.PingMs is null)
                    {
                        result.PingMs = tcpSeconds.Value * 1000.0;
                        result.PacketLoss = 0.0;
                    }
                }
                else
                {
                    result.FailureReason = $"TCP port 443 (Dausos control channel) unreachable or filtered on {hostname}";
                }
                break;

            case "openvpntcp":
                if (tcpSeconds.HasValue)
                {
                    result.ConnectSeconds = tcpSeconds.Value;
                    result.FetchSeconds = tcpSeconds.Value;
                    result.FetchSucceeded = true;
                    if (result.PingMs is null)
                    {
                        result.PingMs = tcpSeconds.Value * 1000.0;
                        result.PacketLoss = 0.0;
                    }
                }
                else
                {
                    result.FailureReason = $"TCP ports 1443/443 unreachable or filtered on {hostname}";
                }
                break;

            case "wireguard":
                if (tcpSeconds.HasValue)
                {
                    result.ConnectSeconds = tcpSeconds.Value;
                    result.FetchSeconds = tcpSeconds.Value;
                    result.FetchSucceeded = true;
                    if (result.PingMs is null)
                    {
                        result.PingMs = tcpSeconds.Value * 1000.0;
                        result.PacketLoss = 0.0;
                    }
                }
                else if (ping is not null && ping.Received > 0)
                {
                    result.ConnectSeconds = ping.AvgMs / 1000.0;
                    result.FetchSeconds = ping.AvgMs / 1000.0;
                    result.FetchSucceeded = true;
                }
                else
                {
                    result.FailureReason = $"Server unreachable (TCP & ping timed out on {hostname})";
                }
                break;

            default:
                if (ping is not null && ping.Received > 0)
                {
                    result.ConnectSeconds = tcpSeconds ?? (ping.AvgMs / 1000.0);
                    result.FetchSeconds = tcpSeconds ?? (ping.AvgMs / 1000.0);
                    result.FetchSucceeded = true;
                }
                else if (tcpSeconds.HasValue)
                {
                    result.ConnectSeconds = tcpSeconds.Value;
                    result.FetchSeconds = tcpSeconds.Value;
                    result.PingMs = tcpSeconds.Value * 1000.0;
                    result.PacketLoss = 0.0;
                    result.FetchSucceeded = true;
                }
                else
                {
                    result.FailureReason = $"100% packet loss — {hostname} unreachable";
                }
                break;
        }

        return result;
    }

    public Task PrepareAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;
    public Task BeginConnectAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;
    public Task DisconnectAsync(CancellationToken ct = default) => Task.CompletedTask;

    public Task<TunnelState> TunnelStateAsync(CancellationToken ct = default)
    {
        var (up, _) = VpnClientLocator.DetectActiveVpnAdapter("surfshark");
        return Task.FromResult(up ? TunnelState.Connected : TunnelState.Disconnected);
    }

    private static string? FirstString(JsonElement obj, params string[] keys)
    {
        foreach (var k in keys)
        {
            if (obj.TryGetProperty(k, out var el) && el.ValueKind == JsonValueKind.String)
            {
                var v = el.GetString()?.Trim();
                if (!string.IsNullOrEmpty(v)) return v;
            }
        }
        return null;
    }

    internal static string? ReadEmbeddedResource(string logicalName)
    {
        var asm = Assembly.GetExecutingAssembly();
        using var stream = asm.GetManifestResourceStream(logicalName);
        if (stream is null) return null;
        using var reader = new StreamReader(stream);
        return reader.ReadToEnd();
    }
}
