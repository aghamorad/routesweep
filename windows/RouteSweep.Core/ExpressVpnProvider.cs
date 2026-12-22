using System.Globalization;

namespace RouteSweep.Core;

public sealed class ExpressVpnProvider : IVpnProvider
{
    public ProviderKind Kind => ProviderKind.ExpressVpn;
    public string DisplayName => "ExpressVPN";
    public bool ManagesSystemTunnel => true;

    public const string DaemonAdvisory =
        "The ExpressVPN background service is not answering. Open the ExpressVPN app, " +
        "or switch on background mode inside ExpressVPN Settings so tunnels can be driven.";

    private static readonly IReadOnlyList<ProtocolOption> BaseProtocols =
    [
        new("lightwayudp", "Lightway UDP",
            "ExpressVPN's own protocol. Fastest of the five, and the one it uses by default.",
            Array.Empty<int>(), Transport: RouteTransport.Udp, Availability: ProtocolAvailability.LiveTunnel),
        new("lightwaytcp", "Lightway TCP",
            "Same protocol carried over TCP — slower, but survives UDP filtering.",
            Array.Empty<int>(), Transport: RouteTransport.Tcp, Availability: ProtocolAvailability.LiveTunnel),
        new("openvpnudp", "OpenVPN UDP",
            "The long-standing standard. Quick, and widely recognised.",
            Array.Empty<int>(), Transport: RouteTransport.Udp, Availability: ProtocolAvailability.LiveTunnel),
        new("openvpntcp", "OpenVPN TCP",
            "Port 443 TCP. The classic fallback when a network only lets HTTPS out.",
            Array.Empty<int>(), Transport: RouteTransport.Tcp, Availability: ProtocolAvailability.LiveTunnel),
        new("wireguard", "WireGuard",
            "Lean and fast, but an obvious fingerprint on the wire.",
            Array.Empty<int>(), Transport: RouteTransport.Udp, Availability: ProtocolAvailability.LiveTunnel)
    ];

    public static string? FindInstallDir() =>
        VpnClientLocator.FindInstallDirectory(["ExpressVPN"], ["ExpressVPN"]);

    public static string? FindCliPath() =>
        VpnClientLocator.FindExecutable(
            FindInstallDir(),
            [@"services\expressvpnctl.exe", "expressvpnctl.exe", @"services\expressvpn.exe", "expressvpn.exe"],
            ["expressvpnctl.exe", "expressvpnctl", "expressvpn.exe"]);

    public static string? FindAppExe() =>
        VpnClientLocator.FindExecutable(
            FindInstallDir(),
            [@"expressvpn-ui\ExpressVPN.exe", "ExpressVPN.exe"],
            ["ExpressVPN.exe"]);

    private static async Task<string> RunCliAsync(string[] args, double timeoutSeconds = 25.0, CancellationToken ct = default)
    {
        var cli = FindCliPath() ?? throw new ProcessRunException(
            "expressvpnctl.exe not found. Install or open the ExpressVPN app for Windows first.");
        var output = await ProcessRunner.RunAsync(cli, args, timeoutSeconds, ct).ConfigureAwait(false);
        if (output.TimedOut)
            throw new ProcessRunException($"ExpressVPN CLI timed out after {(int)timeoutSeconds}s.");

        var text = CliOutput.StripAnsi(output.Stdout + "\n" + output.Stderr).Trim();
        if (output.ExitCode != 0)
        {
            var first = text.Replace("\r\n", "\n").Split('\n').FirstOrDefault(l => !string.IsNullOrWhiteSpace(l))?.Trim() ?? "";
            throw new ProcessRunException(string.IsNullOrEmpty(first) ? "ExpressVPN could not complete the command." : first);
        }

        var lowered = text.ToLowerInvariant();
        if (lowered.Contains("gui client must be running") ||
            lowered.Contains("daemon is inactive") ||
            lowered.Contains("not running"))
        {
            throw new ProcessRunException(DaemonAdvisory);
        }

        return text;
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
                    Detail: "ExpressVPN app found, but expressvpnctl.exe was not found.",
                    Advisory: "Open ExpressVPN once or update to the latest Windows release.",
                    AppVersion: version,
                    AppPath: appExe,
                    ManagesSystemTunnel: true);
            }
            return ProviderStatus.Unavailable(managesTunnel: true);
        }

        string statusText;
        try
        {
            statusText = await RunCliAsync(["status"], 12.0, ct).ConfigureAwait(false);
        }
        catch
        {
            return new ProviderStatus(
                CliPath: cli,
                Installed: true,
                LoggedIn: false,
                Detail: "Installed, but the background service is not answering.",
                Advisory: DaemonAdvisory,
                AppVersion: version,
                AppPath: appExe,
                ManagesSystemTunnel: true);
        }

        string? protoFallback = null;
        string? vpnIpRaw = null;
        try { protoFallback = await RunCliAsync(["get", "protocol"], 8.0, ct).ConfigureAwait(false); } catch { }
        try { vpnIpRaw = await RunCliAsync(["get", "vpnip"], 8.0, ct).ConfigureAwait(false); } catch { }

        return ParseStatusText(statusText, cli, protoFallback, vpnIpRaw, version, appExe);
    }

    public static ProviderStatus ParseStatusText(
        string statusText,
        string? cliPath,
        string? protoFallback = null,
        string? vpnIpRaw = null,
        string? appVersion = null,
        string? appPath = null)
    {
        var lines = statusText.Replace("\r\n", "\n")
            .Split('\n')
            .Select(l => l.Trim())
            .Where(l => !string.IsNullOrEmpty(l))
            .ToArray();
        var firstLine = lines.FirstOrDefault() ?? "";
        var fields = CliOutput.KeyValuePairs(statusText);

        var low = statusText.ToLowerInvariant();
        bool notActivated = low.Contains("not activated") || low.Contains("not logged in") || low.Contains("sign in");

        var tunnel = TunnelStateParser.Parse(firstLine);
        bool hasKnownField = fields.ContainsKey("location") || fields.ContainsKey("region")
            || fields.ContainsKey("protocol in use") || fields.ContainsKey("protocol");
        if (string.IsNullOrEmpty(firstLine) || (tunnel == TunnelState.Unknown && !hasKnownField && !notActivated))
        {
            return new ProviderStatus(
                CliPath: cliPath,
                Installed: true,
                LoggedIn: false,
                Detail: "Incompatible ExpressVPN CLI status output",
                Tunnel: TunnelState.Unknown,
                PublicIp: null,
                Advisory: "ExpressVPN CLI returned empty or unrecognized status output. Check for an ExpressVPN update.",
                AppVersion: appVersion,
                AppPath: appPath,
                ManagesSystemTunnel: true,
                CliState: CliResolutionState.Incompatible);
        }

        string? location = fields.TryGetValue("location", out var l1) ? l1
            : fields.TryGetValue("region", out var l2) ? l2
            : null;
        if (location is null && firstLine.StartsWith("connected to ", StringComparison.OrdinalIgnoreCase))
        {
            var slug = firstLine["connected to ".Length..].Trim();
            if (!string.IsNullOrEmpty(slug)) location = slug;
        }

        string stateLabel = tunnel switch
        {
            TunnelState.Connected => "Connected",
            TunnelState.Disconnected => "Disconnected",
            TunnelState.Connecting => "Connecting",
            TunnelState.Disconnecting => "Disconnecting",
            _ => firstLine
        };

        string? proto = fields.TryGetValue("protocol in use", out var p1) ? p1
            : fields.TryGetValue("protocol", out var p2) ? p2
            : protoFallback;

        var detailParts = new List<string> { stateLabel };
        if (!string.IsNullOrWhiteSpace(location)) detailParts.Add(location);
        if (!string.IsNullOrWhiteSpace(proto)) detailParts.Add(proto.Trim().ToLowerInvariant());

        return new ProviderStatus(
            CliPath: cliPath,
            Installed: true,
            LoggedIn: !notActivated,
            Detail: string.Join(" · ", detailParts),
            Tunnel: tunnel,
            PublicIp: CliOutput.ExtractIpv4(vpnIpRaw),
            Advisory: notActivated ? "Sign in inside the ExpressVPN app, then press Refresh." : null,
            AppVersion: appVersion,
            AppPath: appPath,
            ManagesSystemTunnel: true);
    }

    public async Task<TunnelState> TunnelStateAsync(CancellationToken ct = default)
    {
        try
        {
            var text = await RunCliAsync(["get", "connectionstate"], 10.0, ct).ConfigureAwait(false);
            return TunnelStateParser.Parse(text);
        }
        catch { }

        try
        {
            var text = await RunCliAsync(["status"], 10.0, ct).ConfigureAwait(false);
            var first = text.Replace("\r\n", "\n").Split('\n').FirstOrDefault() ?? "";
            return TunnelStateParser.Parse(first);
        }
        catch
        {
            return TunnelState.Unknown;
        }
    }

    public async Task<IReadOnlyList<ProtocolOption>> ProtocolOptionsAsync(CancellationToken ct = default)
    {
        bool available = FindCliPath() is not null;
        var availability = available ? ProtocolAvailability.LiveTunnel : ProtocolAvailability.Unavailable;
        var list = BaseProtocols
            .Select(p => p with { Availability = availability })
            .ToList();
        if (!available) return list;
        try
        {
            var help = await RunCliAsync(["--help"], 8.0, ct).ConfigureAwait(false);
            bool captureNext = false;
            foreach (var raw in help.Replace("\r\n", "\n").Split('\n'))
            {
                var line = raw.Trim().ToLowerInvariant();
                if (line.StartsWith("- protocol ", StringComparison.Ordinal))
                {
                    captureNext = true;
                    continue;
                }
                if (captureNext)
                {
                    captureNext = false;
                    if (line.StartsWith("values:", StringComparison.Ordinal))
                    {
                        var vals = line["values:".Length..]
                            .Split([',', ' ', '\t'], StringSplitOptions.RemoveEmptyEntries)
                            .Where(v => v != "auto" && v.All(char.IsLetterOrDigit));
                        foreach (var v in vals)
                        {
                            if (list.Any(x => x.Id == v)) continue;
                            list.Add(new ProtocolOption(
                                v,
                                v == "amneziawg" ? "AmneziaWG" : char.ToUpperInvariant(v[0]) + v[1..],
                                "Protocol reported by your installed ExpressVPN client.",
                                Array.Empty<int>(),
                                Transport: v.Contains("tcp") ? RouteTransport.Tcp : RouteTransport.Udp,
                                Availability: ProtocolAvailability.LiveTunnel));
                        }
                    }
                }
            }
        }
        catch { }
        return list;
    }

    public async Task<IReadOnlyList<VpnLocation>> LoadLocationsAsync(CancellationToken ct = default)
    {
        string rawText = "";
        try
        {
            var live = await RunCliAsync(["get", "regions"], 18.0, ct).ConfigureAwait(false);
            if (!string.IsNullOrWhiteSpace(live))
            {
                Directory.CreateDirectory(AppPaths.SupportDirectory);
                await File.WriteAllTextAsync(AppPaths.CachedExpressRegions, live, ct).ConfigureAwait(false);
                rawText = live;
            }
        }
        catch { }

        if (string.IsNullOrWhiteSpace(rawText) && File.Exists(AppPaths.CachedExpressRegions))
            rawText = await File.ReadAllTextAsync(AppPaths.CachedExpressRegions, ct).ConfigureAwait(false);

        return ParseRegionsText(rawText);
    }

    public async Task<int> RefreshLocationsAsync(CancellationToken ct = default)
        => (await LoadLocationsAsync(ct).ConfigureAwait(false)).Count;

    public static List<VpnLocation> ParseRegionsText(string rawText)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var list = new List<VpnLocation>();

        foreach (var raw in (rawText ?? "").Replace("\r\n", "\n").Split('\n'))
        {
            var trimmed = raw.Trim();
            if (string.IsNullOrEmpty(trimmed)) continue;
            var tokens = trimmed.Split([' ', '\t'], StringSplitOptions.RemoveEmptyEntries);
            if (tokens.Length != 1) continue;
            var slug = tokens[0];
            if (string.IsNullOrEmpty(slug)
                || slug.Equals("smart", StringComparison.OrdinalIgnoreCase)
                || slug.Contains(':')
                || !char.IsAsciiLetter(slug[0])
                || !slug.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '.' or '(' or ')'))
            {
                continue;
            }
            if (!seen.Add(slug)) continue;
            list.Add(DescribeRegion(slug));
        }

        return VpnLocation.NormalizeCatalog(list);
    }

    private sealed record CountryMatch(string Slug, string Name, string Code);

    private static readonly CountryMatch[] CountryIndex = BuildCountryIndex();

    private static CountryMatch[] BuildCountryIndex()
    {
        var list = new List<CountryMatch>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        void Add(string slug, string name, string code)
        {
            if (seen.Add(slug))
                list.Add(new CountryMatch(slug, name, code));
        }

        // ExpressVPN-specific aliases & multi-word names first.
        Add("usa", "United States", "US");
        Add("united-states", "United States", "US");
        Add("uk", "United Kingdom", "GB");
        Add("united-kingdom", "United Kingdom", "GB");
        Add("united-arab-emirates", "United Arab Emirates", "AE");
        Add("turkey", "Turkey", "TR");
        Add("turkiye", "Turkey", "TR");
        Add("south-korea", "South Korea", "KR");
        Add("south-africa", "South Africa", "ZA");
        Add("new-zealand", "New Zealand", "NZ");
        Add("isle-of-man", "Isle of Man", "IM");
        Add("hong-kong", "Hong Kong", "HK");
        Add("macau", "Macau", "MO");
        Add("macao", "Macau", "MO");
        Add("china", "China", "CN");
        Add("myanmar", "Myanmar", "MM");
        Add("costa-rica", "Costa Rica", "CR");
        Add("czech-republic", "Czech Republic", "CZ");
        Add("czechia", "Czech Republic", "CZ");
        Add("bosnia-and-herzegovina", "Bosnia and Herzegovina", "BA");
        Add("north-macedonia", "North Macedonia", "MK");
        Add("sri-lanka", "Sri Lanka", "LK");
        Add("trinidad-and-tobago", "Trinidad and Tobago", "TT");
        Add("saint-lucia", "Saint Lucia", "LC");
        Add("st-lucia", "Saint Lucia", "LC");
        Add("dominican-republic", "Dominican Republic", "DO");
        Add("saudi-arabia", "Saudi Arabia", "SA");

        foreach (var culture in CultureInfo.GetCultures(CultureTypes.SpecificCultures))
        {
            try
            {
                var ri = new RegionInfo(culture.Name);
                if (ri.TwoLetterISORegionName.Length != 2) continue;
                var slug = Slugify(ri.EnglishName);
                if (!string.IsNullOrEmpty(slug))
                    Add(slug, ri.EnglishName, ri.TwoLetterISORegionName.ToUpperInvariant());
            }
            catch { }
        }

        // Longest slug first so "south-korea" beats "south" or "isle-of-man" beats "isle".
        return list.OrderByDescending(c => c.Slug.Length).ToArray();
    }

    public static VpnLocation DescribeRegion(string region)
    {
        var original = region.Trim();
        var slug = original.ToLowerInvariant();

        if (slug.StartsWith("gaming-", StringComparison.Ordinal))
        {
            var label = PrettyPlace(slug);
            return new VpnLocation(
                Id: original,
                City: label,
                Node: original,
                Country: "Special Regions",
                CountryCode: "",
                Continent: "",
                IsPremium: false,
                ConnectIdentifier: original,
                ServerType: "standard");
        }

        string suffix = "";
        int lastDash = slug.LastIndexOf('-');
        if (lastDash > 0 && lastDash < slug.Length - 1)
        {
            var tail = slug[(lastDash + 1)..];
            if (tail.All(char.IsDigit))
            {
                suffix = tail;
                slug = slug[..lastDash];
            }
        }

        foreach (var candidate in CountryIndex)
        {
            if (slug == candidate.Slug || slug.StartsWith(candidate.Slug + "-", StringComparison.Ordinal))
            {
                var rest = slug.Length == candidate.Slug.Length ? "" : slug[(candidate.Slug.Length + 1)..];
                var cityBase = PrettyPlace(rest);
                string finalCity = string.IsNullOrEmpty(cityBase)
                    ? candidate.Name
                    : (string.IsNullOrEmpty(suffix) ? cityBase : $"{cityBase} #{suffix}");
                string finalNode = string.IsNullOrEmpty(suffix)
                    ? (string.IsNullOrEmpty(cityBase) ? "" : original)
                    : $"#{suffix} ({original})";

                return new VpnLocation(
                    Id: original,
                    City: finalCity,
                    Node: finalNode,
                    Country: candidate.Name,
                    CountryCode: candidate.Code,
                    Continent: "",
                    IsPremium: false,
                    ConnectIdentifier: original,
                    ServerType: "standard");
            }
        }

        var parts = slug.Split('-', StringSplitOptions.RemoveEmptyEntries);
        string fallbackCountry = PrettyPlace(parts.FirstOrDefault() ?? slug);
        string fallbackCity = PrettyPlace(string.Join(' ', parts.Skip(1)));
        if (string.IsNullOrEmpty(fallbackCity)) fallbackCity = fallbackCountry;
        return new VpnLocation(original, fallbackCity, original, fallbackCountry, "", "", false, original, "standard");
    }

    private static string Slugify(string name) =>
        name.ToLowerInvariant()
            .Replace(" ", "-")
            .Replace("'", "")
            .Replace(".", "")
            .Replace("(", "")
            .Replace(")", "")
            .Replace(",", "");

    private static string PrettyPlace(string raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return "";
        var words = raw.Replace('-', ' ').Split(' ', StringSplitOptions.RemoveEmptyEntries);
        return string.Join(' ', words.Select(w => char.ToUpperInvariant(w[0]) + w[1..]));
    }

    public async Task PrepareAsync(RouteTarget target, CancellationToken ct = default)
        => await RunCliAsync(["set", "protocol", target.Proto], 20.0, ct).ConfigureAwait(false);

    public async Task BeginConnectAsync(RouteTarget target, CancellationToken ct = default)
    {
        var text = await RunCliAsync(["connect", target.Identifier], 30.0, ct).ConfigureAwait(false);
        var low = text.ToLowerInvariant();
        if (low.Contains("error") || low.Contains("failed"))
        {
            var first = text.Replace("\r\n", "\n").Split('\n').FirstOrDefault(l => !string.IsNullOrWhiteSpace(l))?.Trim();
            throw new ProcessRunException(string.IsNullOrEmpty(first) ? "Connect was refused." : first);
        }
    }

    public async Task DisconnectAsync(CancellationToken ct = default)
    {
        try { await RunCliAsync(["disconnect"], 20.0, ct).ConfigureAwait(false); } catch { }
    }

    public Task<SweepResult?> ProbeDirectRouteAsync(
        RouteTarget target, SweepOptions options, string probeHost, string probeUrl, CancellationToken ct = default)
        => Task.FromResult<SweepResult?>(null);
}
