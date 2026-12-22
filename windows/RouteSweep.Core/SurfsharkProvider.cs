using System.Reflection;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace RouteSweep.Core;

/// <summary>
/// Direct non-destructive Surfshark cluster benchmarker for Windows.
/// Probes Surfshark's live cluster hostnames via IPv4 DNS + TCP 443/1443 handshake + native ICMP ping.
/// Never disconnects, modifies, or touches the user's active VPN connection.
/// </summary>
public sealed class SurfsharkProvider : IVpnProvider
{
    public ProviderKind Kind => ProviderKind.Surfshark;
    public string DisplayName => "Surfshark";
    public bool ManagesSystemTunnel => false;

    private static readonly IReadOnlyList<ProtocolOption> Protocols =
    [
        new("dausos", "TCP 443 Endpoint Check (Dausos host)",
            "Direct reachability check on Surfshark's TCP 443 control endpoint plus ICMP ping. Does not establish an authenticated VPN tunnel or touch your active VPN.",
            Array.Empty<int>(),
            Transport: RouteTransport.Tls,
            Availability: ProtocolAvailability.DirectReachable,
            DefaultPort: 443),
        new("openvpntcp", "TCP 1443/443 Endpoint Check",
            "Direct TCP handshake check on Surfshark's port 1443 (fallback 443) plus ICMP ping. Does not establish an authenticated tunnel.",
            Array.Empty<int>(),
            Transport: RouteTransport.Tcp,
            Availability: ProtocolAvailability.DirectReachable,
            DefaultPort: 1443),
        new("wireguard", "WireGuard (UDP 51820 · Requires Tunnel)",
            "WireGuard is UDP-only and silent without authenticated client keys. Surfshark exposes no CLI on desktop, so WireGuard cannot be verified directly without connecting in the Surfshark app.",
            Array.Empty<int>(),
            Transport: RouteTransport.Udp,
            Availability: ProtocolAvailability.RequiresTunnel,
            DefaultPort: 51820),
        new("openvpnudp", "OpenVPN UDP (1194 · Requires Tunnel)",
            "OpenVPN UDP requires an authenticated client handshake. Cannot be verified honestly via direct TCP/ICMP probing.",
            Array.Empty<int>(),
            Transport: RouteTransport.Udp,
            Availability: ProtocolAvailability.RequiresTunnel,
            DefaultPort: 1194)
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
            ? "Direct endpoint check · active VPN untouched"
            : tunnel == TunnelState.Connected
                ? "Connected · Direct endpoint check (keeps active VPN)"
                : "Detected · Direct endpoint check (keeps active VPN)";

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
        // Prefer installed Surfshark app clusters.json when present & newer than cache
        var installDir = FindInstallDir();
        var appClusters = VpnClientLocator.FindResourceFile(installDir, "clusters.json");

        DateTime? cacheTime = File.Exists(AppPaths.CachedSurfsharkLocations)
            ? File.GetLastWriteTimeUtc(AppPaths.CachedSurfsharkLocations)
            : null;
        DateTime? appTime = appClusters is not null && File.Exists(appClusters)
            ? File.GetLastWriteTimeUtc(appClusters)
            : null;

        if (cacheTime.HasValue && (!appTime.HasValue || cacheTime.Value >= appTime.Value))
        {
            var cached = ParseClustersJson(File.ReadAllText(AppPaths.CachedSurfsharkLocations));
            if (cached.Count > 0) return Task.FromResult<IReadOnlyList<VpnLocation>>(cached);
        }

        if (appClusters is not null && File.Exists(appClusters))
        {
            var local = ParseClustersJson(File.ReadAllText(appClusters));
            if (local.Count > 0) return Task.FromResult<IReadOnlyList<VpnLocation>>(local);
        }

        if (File.Exists(AppPaths.CachedSurfsharkLocations))
        {
            var cached = ParseClustersJson(File.ReadAllText(AppPaths.CachedSurfsharkLocations));
            if (cached.Count > 0) return Task.FromResult<IReadOnlyList<VpnLocation>>(cached);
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
        http.DefaultRequestHeaders.UserAgent.ParseAdd($"RouteSweep/{BuildInfo.CurrentVersion}");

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
                string rawType = (FirstString(item, "type") ?? "").ToLowerInvariant();
                bool inferredStatic = string.IsNullOrEmpty(rawType)
                    && Regex.IsMatch(host, @"-st\d+", RegexOptions.IgnoreCase);
                string serverType = (rawType == "static" || inferredStatic)
                    ? "static"
                    : "standard";

                if (string.IsNullOrWhiteSpace(country) || string.IsNullOrWhiteSpace(host)) continue;

                list.Add(new VpnLocation(
                    Id: host,
                    City: string.IsNullOrWhiteSpace(location) ? host : location,
                    Node: host,
                    Country: country,
                    CountryCode: countryCode.ToUpperInvariant(),
                    Continent: region,
                    IsPremium: false,
                    ConnectIdentifier: host,
                    ServerType: serverType));
            }
        }
        catch
        {
            return new List<VpnLocation>();
        }

        return VpnLocation.NormalizeCatalog(list);
    }

    public async Task<SweepResult?> ProbeDirectRouteAsync(
        RouteTarget target,
        SweepOptions options,
        string probeHost,
        string probeUrl,
        CancellationToken ct = default)
    {
        var result = new SweepResult
        {
            Target = target,
            VerificationMode = VerificationMode.DirectReachability
        };

        if (target.Proto is "wireguard" or "openvpnudp")
        {
            result.Outcome = RouteOutcome.Skipped;
            result.FailureReason = $"{target.Proto.ToUpperInvariant()} requires an authenticated VPN tunnel and cannot be verified directly.";
            return result;
        }
        if (target.Proto is not ("dausos" or "openvpntcp"))
        {
            result.Outcome = RouteOutcome.Skipped;
            result.FailureReason = $"Unsupported protocol '{target.Proto}' for Surfshark direct endpoint checks.";
            return result;
        }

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

        if (tcpSeconds.HasValue)
        {
            result.ConnectSeconds = tcpSeconds.Value;
            result.DirectReachable = true;
            result.FetchSucceeded = false;
            result.FetchSeconds = null;
            if (result.PingMs is null)
            {
                result.PingMs = tcpSeconds.Value * 1000.0;
                result.PacketLoss = 0.0;
            }
            result.Outcome = RouteOutcome.Succeeded;
        }
        else
        {
            result.Outcome = RouteOutcome.Failed;
            result.FailureReason = target.Proto == "dausos"
                ? $"TCP port 443 (Dausos control channel) unreachable or filtered on {hostname}"
                : $"TCP ports 1443/443 unreachable or filtered on {hostname}";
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
