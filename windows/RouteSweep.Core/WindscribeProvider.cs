using System.Text.Json;
using System.Text.RegularExpressions;

namespace RouteSweep.Core;

public sealed partial class WindscribeProvider : IVpnProvider
{
    public ProviderKind Kind => ProviderKind.Windscribe;
    public string DisplayName => "Windscribe";
    public bool ManagesSystemTunnel => true;

    private static readonly Dictionary<string, int[]> FallbackPorts = new(StringComparer.OrdinalIgnoreCase)
    {
        ["wireguard"] = [443, 80, 53, 123, 1194, 65142],
        ["ikev2"] = [500],
        ["udp"] = [443, 80, 53, 123, 1194, 54783],
        ["tcp"] = [443, 587, 21, 22, 80, 123, 143, 3306, 8080, 54783, 1194],
        ["stealth"] = [443, 587, 21, 22, 80, 123, 143, 3306, 8080, 54783, 8443],
        ["wstunnel"] = [443]
    };

    private static readonly string[] ProtocolOrder = ["wireguard", "ikev2", "udp", "tcp", "stealth", "wstunnel"];

    private static readonly Dictionary<string, string> ProtocolNotes = new(StringComparer.OrdinalIgnoreCase)
    {
        ["wireguard"] = "Fastest, least overhead — and the first thing an ISP will fingerprint.",
        ["ikev2"] = "Fixed on port 500. Hard to move out of the way of a block.",
        ["udp"] = "OpenVPN over UDP. Quick, but a dead-silent protocol if UDP is throttled.",
        ["tcp"] = "OpenVPN over TCP. Slower, but it looks like ordinary TLS traffic.",
        ["stealth"] = "Obfuscated and TCP-based — the one built to survive active filtering.",
        ["wstunnel"] = "Wraps the tunnel in a WebSocket on 443. Reads as plain web traffic."
    };

    [GeneratedRegex(@"\s*\([^)]*\)\s*$")]
    private static partial Regex TrailingParensRegex();

    public static string? FindInstallDir() =>
        VpnClientLocator.FindInstallDirectory(["Windscribe"], ["Windscribe"]);

    public static string? FindCliPath() =>
        VpnClientLocator.FindExecutable(
            FindInstallDir(),
            ["windscribe-cli.exe", "windscribe-cli"],
            ["windscribe-cli.exe", "windscribe-cli"]);

    public static string? FindAppExe() =>
        VpnClientLocator.FindExecutable(
            FindInstallDir(),
            ["Windscribe.exe"],
            ["Windscribe.exe"]);

    private static async Task<string> RunCliAsync(string[] args, double timeoutSeconds = 20.0, CancellationToken ct = default)
    {
        var cli = FindCliPath() ?? throw new ProcessRunException(
            "windscribe-cli.exe not found. Install or open the Windscribe app for Windows first.");
        var output = await ProcessRunner.RunAsync(cli, args, timeoutSeconds, ct).ConfigureAwait(false);
        if (output.TimedOut)
            throw new ProcessRunException($"Windscribe CLI timed out after {(int)timeoutSeconds}s.");
        return CliOutput.StripLogLines(output.Stdout + "\n" + output.Stderr);
    }

    public async Task<ProviderStatus> ProbeStatusAsync(CancellationToken ct = default)
    {
        var appExe = FindAppExe();
        var version = VpnClientLocator.ReadFileVersion(appExe);
        var cli = FindCliPath();

        if (cli is null)
        {
            if (appExe is not null)
            {
                return new ProviderStatus(
                    CliPath: null,
                    Installed: true,
                    LoggedIn: false,
                    Detail: "Windscribe app found, but windscribe-cli.exe was missing.",
                    Advisory: "Open Windscribe once or reinstall if an update moved windscribe-cli.exe.",
                    AppVersion: version,
                    AppPath: appExe,
                    ManagesSystemTunnel: true);
            }
            return ProviderStatus.Unavailable(managesTunnel: true);
        }

        string text;
        try
        {
            text = await RunCliAsync(["status"], 12.0, ct).ConfigureAwait(false);
        }
        catch
        {
            return new ProviderStatus(
                CliPath: cli,
                Installed: true,
                LoggedIn: false,
                Detail: "Installed, but the Windscribe app is not answering.",
                Advisory: "Open the Windscribe app and sign in, then press Refresh.",
                AppVersion: version,
                AppPath: appExe,
                ManagesSystemTunnel: true);
        }

        return ParseStatusText(text, cli, version, appExe);
    }

    public static ProviderStatus ParseStatusText(string text, string? cliPath, string? appVersion = null, string? appPath = null)
    {
        var cleaned = CliOutput.StripLogLines(text).Trim();
        var fields = CliOutput.KeyValuePairs(cleaned);

        string login = FirstField(fields, "login", "login state", "account", "auth");
        string connect = FirstField(fields, "connection", "connect state", "status", "state");
        string internet = FirstField(fields, "internet", "internet connectivity", "network");
        string rawIp = FirstField(fields, "ip", "public ip", "vpn ip", "external ip");
        string? ip = CliOutput.ExtractIpv4(rawIp);

        var lowText = cleaned.ToLowerInvariant();
        bool hasRecognizableSchema = !string.IsNullOrEmpty(login)
            || !string.IsNullOrEmpty(connect)
            || lowText.Contains("logged in")
            || lowText.Contains("disconnected")
            || lowText.Contains("connected");

        if (string.IsNullOrEmpty(cleaned) || !hasRecognizableSchema)
        {
            return new ProviderStatus(
                CliPath: cliPath,
                Installed: true,
                LoggedIn: false,
                Detail: "Incompatible Windscribe CLI status output",
                Tunnel: TunnelState.Unknown,
                PublicIp: null,
                Advisory: "Windscribe CLI returned empty or unrecognized status output. Check for a Windscribe update before sweeping.",
                AppVersion: appVersion,
                AppPath: appPath,
                ManagesSystemTunnel: true,
                CliState: CliResolutionState.Incompatible);
        }

        if (string.IsNullOrEmpty(connect)) connect = "Disconnected";
        var lowLogin = login.ToLowerInvariant();
        bool isLoggingIn = lowLogin.Contains("logging in");
        bool isLoggedIn = !isLoggingIn && (
            lowLogin.Contains("logged in")
            || lowLogin.Contains("signed in")
            || lowLogin == "true"
            || (lowText.Contains("logged in") && !lowText.Contains("not logged in")));

        var parts = new List<string> { isLoggingIn ? "Signing in" : connect };
        if (!string.IsNullOrEmpty(internet) && !internet.Equals("available", StringComparison.OrdinalIgnoreCase))
            parts.Add($"Internet: {internet}");

        string? advisory = isLoggedIn
            ? null
            : isLoggingIn
                ? "Windscribe is still signing in. Finish signing in inside Windscribe, then refresh."
                : "Sign in inside the Windscribe app to sweep live Windscribe tunnels.";

        return new ProviderStatus(
            CliPath: cliPath,
            Installed: true,
            LoggedIn: isLoggedIn,
            Detail: string.Join(" · ", parts),
            Tunnel: TunnelStateParser.Parse(connect),
            PublicIp: ip,
            Advisory: advisory,
            AppVersion: appVersion,
            AppPath: appPath,
            ManagesSystemTunnel: true,
            CliState: CliResolutionState.Verified);
    }

    public async Task<TunnelState> TunnelStateAsync(CancellationToken ct = default)
    {
        try
        {
            var text = await RunCliAsync(["status"], 12.0, ct).ConfigureAwait(false);
            var fields = CliOutput.KeyValuePairs(text);
            string connect = FirstField(fields, "connection", "connect state", "status", "state");
            return TunnelStateParser.Parse(connect);
        }
        catch
        {
            return TunnelState.Unknown;
        }
    }

    public async Task<IReadOnlyList<ProtocolOption>> ProtocolOptionsAsync(CancellationToken ct = default)
    {
        var cli = FindCliPath();
        string? help = null;
        if (cli is not null)
        {
            try { help = await RunCliAsync(["ports", "--help"], 8.0, ct).ConfigureAwait(false); }
            catch (Exception) when (!ct.IsCancellationRequested) { }
        }
        return await DiscoverProtocolsAsync(cli is not null, help, async (id, token) =>
        {
            if (cli is null) return null;
            var output = await ProcessRunner.RunAsync(cli, ["ports", id], 8.0, token).ConfigureAwait(false);
            return !output.TimedOut && output.ExitCode == 0 ? output.Stdout : null;
        }, ct).ConfigureAwait(false);
    }

    public static async Task<IReadOnlyList<ProtocolOption>> DiscoverProtocolsAsync(bool available, string? help,
        Func<string, CancellationToken, Task<string?>> readPorts, CancellationToken ct = default)
    {
        var order = new List<string>(ProtocolOrder);
        foreach (var raw in (help ?? "").Split('\n'))
        {
            var line = raw.Trim().ToLowerInvariant();
            if (!line.StartsWith("protocol ", StringComparison.Ordinal)) continue;
            var ids = line["protocol ".Length..].Split(',').Select(id => id.Trim()).ToArray();
            if (!ids.All(id => id.Length is >= 1 and <= 40 && id[0] is >= 'a' and <= 'z'
                && id.All(c => char.IsAsciiLetterOrDigit(c) || c == '-' || c == '_'))) continue;
            foreach (var id in ids)
                if (order.Count < 32 && !order.Contains(id)) order.Add(id);
        }

        var list = new List<ProtocolOption>();
        foreach (var proto in order)
        {
            ct.ThrowIfCancellationRequested();
            string? output = null;
            if (available)
            {
                try { output = await readPorts(proto, ct).ConfigureAwait(false); }
                catch (Exception) when (!ct.IsCancellationRequested) { }
            }
            var live = CliOutput.ParsePortList(output ?? "");
            bool verified = live.Count != 0;
            if (!verified && !FallbackPorts.ContainsKey(proto)) continue;
            var ports = verified ? live.ToArray() : FallbackPorts[proto];
            list.Add(new ProtocolOption(
                Id: proto, Title: PrettyProto(proto),
                Note: verified ? ProtocolNotes.GetValueOrDefault(proto, "Reported by your installed Windscribe client.")
                    : "Ports not confirmed by the installed client. This protocol will not be tested.",
                Ports: ports, Transport: TransportFor(proto),
                Availability: verified ? ProtocolAvailability.LiveTunnel : ProtocolAvailability.Unavailable,
                DefaultPort: verified ? ports[0] : null));
        }
        return list;
    }

    public async Task<IReadOnlyList<VpnLocation>> LoadLocationsAsync(CancellationToken ct = default)
    {
        var metadata = LoadJsonMetadata();

        // 1. Live windscribe-cli locations (authoritative for the installed client)
        var cliLocs = await LoadLocationsFromCliAsync(metadata, ct).ConfigureAwait(false);
        if (cliLocs is { Count: > 0 }) return cliLocs;

        // 2. Cached JSON
        if (File.Exists(AppPaths.CachedWindscribeLocations))
        {
            var cached = ParseLocationsJson(await File.ReadAllTextAsync(AppPaths.CachedWindscribeLocations, ct).ConfigureAwait(false));
            if (cached.Count > 0) return cached;
        }

        // 3. Embedded JSON snapshot
        var embedded = SurfsharkProvider.ReadEmbeddedResource("RouteSweep.Core.locations.json");
        if (!string.IsNullOrEmpty(embedded))
        {
            var locs = ParseLocationsJson(embedded);
            if (locs.Count > 0) return locs;
        }

        return Array.Empty<VpnLocation>();
    }

    private static List<VpnLocation> LoadJsonMetadata()
    {
        if (File.Exists(AppPaths.CachedWindscribeLocations))
        {
            var cached = ParseLocationsJson(File.ReadAllText(AppPaths.CachedWindscribeLocations));
            if (cached.Count > 0) return cached;
        }
        var embedded = SurfsharkProvider.ReadEmbeddedResource("RouteSweep.Core.locations.json");
        return string.IsNullOrEmpty(embedded) ? new List<VpnLocation>() : ParseLocationsJson(embedded);
    }

    public async Task<int> RefreshLocationsAsync(CancellationToken ct = default)
    {
        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(25) };
        http.DefaultRequestHeaders.UserAgent.ParseAdd($"RouteSweep/{BuildInfo.CurrentVersion}");
        try
        {
            var json = await http.GetStringAsync("https://api.windscribe.com/WebsiteStatus", ct).ConfigureAwait(false);
            var parsed = ParseLocationsJson(json);
            if (parsed.Count > 0)
            {
                Directory.CreateDirectory(AppPaths.SupportDirectory);
                await File.WriteAllTextAsync(AppPaths.CachedWindscribeLocations, json, ct).ConfigureAwait(false);
                return parsed.Count;
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch { }

        var live = await LoadLocationsFromCliAsync(LoadJsonMetadata(), ct).ConfigureAwait(false);
        if (live is { Count: > 0 }) return live.Count;
        throw new ProcessRunException("Could not reach Windscribe's API or local CLI for a fresh server list.");
    }

    public static (string Country, string Code) NormalizeGroupCountry(string rawCountry, string rawCode)
    {
        var trimmed = (rawCountry ?? "").Trim();
        var code = (rawCode ?? "").Trim().ToUpperInvariant();
        if (trimmed.Equals("US", StringComparison.OrdinalIgnoreCase) ||
            trimmed.StartsWith("US ", StringComparison.OrdinalIgnoreCase) ||
            trimmed.Equals("United States", StringComparison.OrdinalIgnoreCase) ||
            code == "US")
            return ("United States", "US");
        if (trimmed.StartsWith("Canada", StringComparison.OrdinalIgnoreCase) || code == "CA")
            return ("Canada", "CA");
        if (trimmed.Equals("UK", StringComparison.OrdinalIgnoreCase) ||
            trimmed.Equals("United Kingdom", StringComparison.OrdinalIgnoreCase) ||
            code == "GB")
            return ("United Kingdom", "GB");
        return (trimmed, code);
    }

    public static List<VpnLocation> ParseLocationsJson(string json)
    {
        var list = new List<VpnLocation>();
        if (string.IsNullOrWhiteSpace(json)) return list;

        try
        {
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("data", out var dataEl) ||
                !dataEl.TryGetProperty("locations", out var locsEl) ||
                locsEl.ValueKind != JsonValueKind.Object)
            {
                return list;
            }

            foreach (var entryProp in locsEl.EnumerateObject())
            {
                var entry = entryProp.Value;
                if (entry.ValueKind != JsonValueKind.Object) continue;

                string rawCountry = entry.TryGetProperty("name", out var nEl) ? (nEl.GetString()?.Trim() ?? "Unknown") : "Unknown";
                string continent = entry.TryGetProperty("continent", out var cEl) ? (cEl.GetString() ?? "") : "";
                string rawCode = entry.TryGetProperty("country_code", out var ccEl) ? (ccEl.GetString() ?? "") : "";
                var (country, code) = NormalizeGroupCountry(rawCountry, rawCode);

                if (!entry.TryGetProperty("pops", out var popsEl) || popsEl.ValueKind != JsonValueKind.Array)
                    continue;

                foreach (var pop in popsEl.EnumerateArray())
                {
                    if (pop.TryGetProperty("status", out var stEl) && stEl.ValueKind == JsonValueKind.Number && stEl.GetInt32() != 1)
                        continue;

                    string raw = pop.TryGetProperty("name", out var pName) ? (pName.GetString()?.Trim() ?? "") : "";
                    if (string.IsNullOrEmpty(raw)) continue;

                    string city;
                    string node;
                    int sep = raw.IndexOf(" - ", StringComparison.Ordinal);
                    if (sep >= 0)
                    {
                        city = raw[..sep].Trim();
                        node = raw[(sep + 3)..].Trim();
                    }
                    else
                    {
                        city = raw;
                        node = "";
                    }

                    bool isPremium = pop.TryGetProperty("is_premium", out var premEl) &&
                                     premEl.ValueKind == JsonValueKind.Number &&
                                     premEl.GetInt32() == 1;

                    list.Add(new VpnLocation(
                        Id: string.IsNullOrEmpty(code) ? $"cli|{country}|{city}|{node}" : $"{code}|{city}|{node}",
                        City: city,
                        Node: node,
                        Country: country,
                        CountryCode: code,
                        Continent: continent,
                        IsPremium: isPremium,
                        ConnectIdentifier: string.IsNullOrEmpty(node) ? city : node,
                        ServerType: "standard"));
                }
            }
        }
        catch
        {
            return new List<VpnLocation>();
        }

        return VpnLocation.NormalizeCatalog(list);
    }

    public static List<VpnLocation> ParseLocationsFromCliText(string rawText, IReadOnlyList<VpnLocation>? metadata = null)
    {
        var metaByCityNode = new Dictionary<string, VpnLocation>(StringComparer.OrdinalIgnoreCase);
        var metaByCountry = new Dictionary<string, VpnLocation>(StringComparer.OrdinalIgnoreCase);
        if (metadata is not null)
        {
            foreach (var m in metadata)
            {
                metaByCityNode.TryAdd($"{m.Country}|{m.City}|{m.Node}", m);
                metaByCountry.TryAdd(m.Country, m);
            }
        }

        var cleaned = CliOutput.StripLogLines(rawText);
        var list = new List<VpnLocation>();
        foreach (var raw in cleaned.Replace("\r\n", "\n").Split('\n'))
        {
            var line = raw.Trim();
            if (string.IsNullOrEmpty(line)) continue;
            var low = line.ToLowerInvariant();
            string[] rejectedPrefixes = ["best location", "error", "usage", "warning", "failed", "unable", "cannot", "not logged in", "please ", "daemon", "invalid"];
            if (rejectedPrefixes.Any(low.StartsWith)) continue;

            bool isPro = line.Contains("(Pro)", StringComparison.OrdinalIgnoreCase);
            line = TrailingParensRegex().Replace(line, "").Trim();
            var parts = line.Split(" - ", StringSplitOptions.RemoveEmptyEntries)
                .Select(p => p.Trim())
                .Where(p => !string.IsNullOrEmpty(p))
                .ToArray();
            if (parts.Length < 2) continue;
            if (!char.IsLetter(parts[0][0]) || parts[0].Contains(':')) continue;

            var (country, initialCode) = NormalizeGroupCountry(parts[0], "");
            string city = parts[1];
            string node = parts.Length >= 3 ? string.Join(" - ", parts.Skip(2)) : "";

            metaByCityNode.TryGetValue($"{country}|{city}|{node}", out var exactMeta);
            metaByCountry.TryGetValue(country, out var countryMeta);
            string code = !string.IsNullOrEmpty(initialCode)
                ? initialCode
                : (!string.IsNullOrEmpty(exactMeta?.CountryCode) ? exactMeta!.CountryCode : (countryMeta?.CountryCode ?? ""));
            string continent = exactMeta?.Continent ?? countryMeta?.Continent ?? "";
            bool premium = isPro || (exactMeta?.IsPremium ?? false);
            string id = !string.IsNullOrEmpty(code) ? $"{code}|{city}|{node}" : $"cli|{country}|{city}|{node}";

            list.Add(new VpnLocation(
                Id: id,
                City: city,
                Node: node,
                Country: country,
                CountryCode: code,
                Continent: continent,
                IsPremium: premium,
                ConnectIdentifier: string.IsNullOrEmpty(node) ? city : node,
                ServerType: "standard"));
        }

        return VpnLocation.NormalizeCatalog(list);
    }

    private static async Task<IReadOnlyList<VpnLocation>?> LoadLocationsFromCliAsync(IReadOnlyList<VpnLocation> metadata, CancellationToken ct)
    {
        var cli = FindCliPath();
        if (cli is null) return null;
        try
        {
            var output = await ProcessRunner.RunAsync(cli, ["locations"], 12.0, ct).ConfigureAwait(false);
            if (output.TimedOut || output.ExitCode != 0) return null;
            var parsed = ParseLocationsFromCliText(output.Stdout, metadata);
            return parsed.Count > 0 ? parsed : null;
        }
        catch
        {
            return null;
        }
    }

    public Task PrepareAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;

    public async Task BeginConnectAsync(RouteTarget target, CancellationToken ct = default)
    {
        var route = target.Port.HasValue ? $"{target.Proto}:{target.Port.Value}" : target.Proto;
        var text = await RunCliAsync(["connect", "-n", target.Identifier, route], 25.0, ct).ConfigureAwait(false);
        var lowered = text.ToLowerInvariant();
        if (lowered.Contains("unknown flag") || lowered.Contains("unrecognized") || lowered.Contains("usage:"))
            text = await RunCliAsync(["connect", target.Identifier, route], 25.0, ct).ConfigureAwait(false);

        var failure = FailureMessageIn(text);
        if (failure is not null)
            throw new ProcessRunException(failure);
    }

    public async Task DisconnectAsync(CancellationToken ct = default)
    {
        try { await RunCliAsync(["disconnect"], 20.0, ct).ConfigureAwait(false); } catch { }
    }

    public Task<SweepResult?> ProbeDirectRouteAsync(
        RouteTarget target, SweepOptions options, string probeHost, string probeUrl, CancellationToken ct = default)
        => Task.FromResult<SweepResult?>(null);

    public static string? FailureMessageIn(string text)
    {
        var lowered = (text ?? "").ToLowerInvariant();
        string[] markers = ["unable to connect", "not logged in", "no such", "invalid", "does not exist", "failed to connect", "cannot connect"];
        if (!markers.Any(lowered.Contains)) return null;
        return text!.Replace("\r\n", "\n")
            .Split('\n')
            .Select(l => l.Trim())
            .FirstOrDefault(l => !string.IsNullOrEmpty(l) && l.Length < 200);
    }

    private static string FirstField(Dictionary<string, string> fields, params string[] keys)
    {
        foreach (var k in keys)
        {
            if (fields.TryGetValue(k, out var val) && !string.IsNullOrWhiteSpace(val))
                return val;
        }
        return "";
    }

    private static RouteTransport TransportFor(string proto) => proto.ToLowerInvariant() switch
    {
        "wireguard" or "udp" => RouteTransport.Udp,
        "ikev2" => RouteTransport.Ikev2,
        "tcp" or "stealth" => RouteTransport.Tcp,
        "wstunnel" => RouteTransport.Websocket,
        _ => RouteTransport.Unknown
    };

    private static string PrettyProto(string proto) => proto.ToLowerInvariant() switch
    {
        "wireguard" => "WireGuard",
        "ikev2" => "IKEv2",
        "udp" => "UDP",
        "tcp" => "TCP",
        "stealth" => "Stealth",
        "wstunnel" => "WStunnel",
        "amneziawg" => "AmneziaWG",
        _ => char.ToUpperInvariant(proto[0]) + proto[1..]
    };
}
