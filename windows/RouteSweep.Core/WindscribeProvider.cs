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
        var cleaned = CliOutput.StripLogLines(text);
        var fields = CliOutput.KeyValuePairs(cleaned);

        string login = FirstField(fields, "login", "login state", "account", "auth");
        string connect = FirstField(fields, "connection", "connect state", "status", "state");
        if (string.IsNullOrEmpty(connect)) connect = "Disconnected";
        string internet = FirstField(fields, "internet", "internet connectivity", "network");
        string rawIp = FirstField(fields, "ip", "public ip", "vpn ip", "external ip");
        string? ip = CliOutput.ExtractIpv4(rawIp);

        var lowLogin = login.ToLowerInvariant();
        var lowText = cleaned.ToLowerInvariant();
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
            ManagesSystemTunnel: true);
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
        bool available = FindCliPath() is not null;
        var order = new List<string>(ProtocolOrder);

        if (available)
        {
            try
            {
                var help = await RunCliAsync(["ports", "--help"], 8.0, ct).ConfigureAwait(false);
                foreach (var raw in help.Replace("\r\n", "\n").Split('\n'))
                {
                    var line = raw.Trim();
                    if (!line.StartsWith("protocol ", StringComparison.OrdinalIgnoreCase)) continue;
                    var tokens = line["protocol".Length..]
                        .ToLowerInvariant()
                        .Split([',', ' ', '\t', '|', '/'], StringSplitOptions.RemoveEmptyEntries)
                        .Where(t => t.All(char.IsLetterOrDigit));
                    foreach (var tok in tokens)
                    {
                        if (!order.Contains(tok)) order.Add(tok);
                    }
                }
            }
            catch { }
        }

        var list = new List<ProtocolOption>();
        foreach (var proto in order)
        {
            int[] ports = FallbackPorts.TryGetValue(proto, out var fp) ? fp : Array.Empty<int>();
            if (available)
            {
                try
                {
                    var text = await RunCliAsync(["ports", proto], 8.0, ct).ConfigureAwait(false);
                    var live = CliOutput.ParseIntList(text);
                    if (live.Count > 0) ports = live.ToArray();
                }
                catch { }
            }

            list.Add(new ProtocolOption(
                Id: proto,
                Title: PrettyProto(proto),
                Note: ProtocolNotes.TryGetValue(proto, out var note) ? note : "Protocol reported by your installed Windscribe client.",
                Ports: ports));
        }
        return list;
    }

    public async Task<IReadOnlyList<VpnLocation>> LoadLocationsAsync(CancellationToken ct = default)
    {
        if (File.Exists(AppPaths.CachedWindscribeLocations))
        {
            var cached = ParseLocationsJson(await File.ReadAllTextAsync(AppPaths.CachedWindscribeLocations, ct).ConfigureAwait(false));
            if (cached.Count > 0) return cached;
        }

        var embedded = SurfsharkProvider.ReadEmbeddedResource("RouteSweep.Core.locations.json");
        if (!string.IsNullOrEmpty(embedded))
        {
            var locs = ParseLocationsJson(embedded);
            if (locs.Count > 0) return locs;
        }

        var cliLocs = await LoadLocationsFromCliAsync(ct).ConfigureAwait(false);
        return cliLocs ?? Array.Empty<VpnLocation>();
    }

    public async Task<int> RefreshLocationsAsync(CancellationToken ct = default)
    {
        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(25) };
        http.DefaultRequestHeaders.UserAgent.ParseAdd("RouteSweep/0.4.0");
        var json = await http.GetStringAsync("https://api.windscribe.com/WebsiteStatus", ct).ConfigureAwait(false);
        var parsed = ParseLocationsJson(json);
        if (parsed.Count == 0)
            throw new ProcessRunException("The Windscribe endpoint did not return a server list — your network may be redirecting it.");

        Directory.CreateDirectory(AppPaths.SupportDirectory);
        await File.WriteAllTextAsync(AppPaths.CachedWindscribeLocations, json, ct).ConfigureAwait(false);
        return parsed.Count;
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

                string country = entry.TryGetProperty("name", out var nEl) ? (nEl.GetString()?.Trim() ?? "Unknown") : "Unknown";
                string continent = entry.TryGetProperty("continent", out var cEl) ? (cEl.GetString() ?? "") : "";
                string code = entry.TryGetProperty("country_code", out var ccEl) ? (ccEl.GetString() ?? "") : "";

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
                        Id: $"{code}|{city}|{node}",
                        City: city,
                        Node: node,
                        Country: country,
                        CountryCode: code.ToUpperInvariant(),
                        Continent: continent,
                        IsPremium: isPremium));
                }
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

    public static List<VpnLocation> ParseLocationsFromCliText(string rawText)
    {
        var cleaned = CliOutput.StripLogLines(rawText);
        var list = new List<VpnLocation>();
        foreach (var raw in cleaned.Replace("\r\n", "\n").Split('\n'))
        {
            var line = raw.Trim();
            if (string.IsNullOrEmpty(line)) continue;
            var low = line.ToLowerInvariant();
            if (low.StartsWith("best location") || low.StartsWith("error") || low.StartsWith("usage")) continue;

            line = TrailingParensRegex().Replace(line, "").Trim();
            var parts = line.Split(" - ", StringSplitOptions.RemoveEmptyEntries)
                .Select(p => p.Trim())
                .Where(p => !string.IsNullOrEmpty(p))
                .ToArray();
            if (parts.Length < 2) continue;

            string rawCountry = parts[0];
            (string country, string code) = rawCountry switch
            {
                var s when s.StartsWith("US ", StringComparison.Ordinal) || s == "US" => ("United States", "US"),
                var s when s.StartsWith("Canada", StringComparison.Ordinal) => ("Canada", "CA"),
                "UK" or "United Kingdom" => ("United Kingdom", "GB"),
                _ => (rawCountry, "")
            };
            string city = parts[1];
            string node = parts.Length >= 3 ? string.Join(" - ", parts.Skip(2)) : "";

            list.Add(new VpnLocation(
                Id: $"cli|{country}|{city}|{node}",
                City: city,
                Node: node,
                Country: country,
                CountryCode: code,
                Continent: "",
                IsPremium: false));
        }

        return list
            .OrderBy(l => l.Country, StringComparer.OrdinalIgnoreCase)
            .ThenBy(l => l.City, StringComparer.OrdinalIgnoreCase)
            .ThenBy(l => l.Node, StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    private static async Task<IReadOnlyList<VpnLocation>?> LoadLocationsFromCliAsync(CancellationToken ct)
    {
        var cli = FindCliPath();
        if (cli is null) return null;
        try
        {
            var output = await ProcessRunner.RunAsync(cli, ["locations"], 12.0, ct).ConfigureAwait(false);
            if (output.TimedOut) return null;
            var parsed = ParseLocationsFromCliText(output.Stdout);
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
