using System.Reflection;
using System.Text.Json.Serialization;

namespace RouteSweep.Core;

public static class BuildInfo
{
    public const string CurrentVersion = "0.4.2";
    public const string RepoOwner = "aghamorad";
    public const string RepoName = "routesweep";
    public const string RepoUrl = "https://github.com/aghamorad/routesweep";
    public const string ReleasesUrl = "https://github.com/aghamorad/routesweep/releases/latest";

    public static string SourceCommit
    {
        get
        {
            var attrs = typeof(BuildInfo).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>();
            return attrs.FirstOrDefault(a => a.Key == "RouteSweepCommit")?.Value ?? "dev";
        }
    }
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum ProviderKind
{
    Surfshark,
    Windscribe,
    ExpressVpn
}

public static class ProviderKindExtensions
{
    public static string ToApiId(this ProviderKind kind) => kind switch
    {
        ProviderKind.Surfshark => "surfshark",
        ProviderKind.Windscribe => "windscribe",
        ProviderKind.ExpressVpn => "expressvpn",
        _ => "surfshark"
    };

    public static string DisplayName(this ProviderKind kind) => kind switch
    {
        ProviderKind.Surfshark => "Surfshark",
        ProviderKind.Windscribe => "Windscribe",
        ProviderKind.ExpressVpn => "ExpressVPN",
        _ => "Surfshark"
    };

    public static bool SupportsPorts(this ProviderKind kind) => kind == ProviderKind.Windscribe;

    public static ProviderKind ParseId(string? id) => (id ?? "").Trim().ToLowerInvariant() switch
    {
        "windscribe" => ProviderKind.Windscribe,
        "expressvpn" => ProviderKind.ExpressVpn,
        _ => ProviderKind.Surfshark
    };
}

public sealed record VpnLocation(
    string Id,
    string City,
    string Node,
    string Country,
    string CountryCode,
    string Continent,
    bool IsPremium)
{
    public string Label => string.IsNullOrEmpty(Node) ? City : $"{City} — {Node}";
    public string ConnectId => string.IsNullOrEmpty(Node) ? City : Node;
    public string CityConnectId => string.IsNullOrEmpty(City) ? Country : City;
}

public sealed record RouteTarget(
    ProviderKind Provider,
    VpnLocation Location,
    string Identifier,
    string Proto,
    int? Port)
{
    public string Id => $"{Provider.ToApiId()}|{Identifier}|{Proto}{(Port.HasValue ? $":{Port.Value}" : "")}";
    public string RouteLabel => Port.HasValue ? $"{Proto}:{Port.Value}" : Proto;
    public string DisplayLabel =>
        $"{(string.IsNullOrEmpty(Location.City) ? Location.Country : Location.City)}" +
        $"{(string.IsNullOrEmpty(Location.Node) ? "" : $" ({Location.Node})")} · {RouteLabel.ToUpperInvariant()}";
}

public sealed record ProtocolOption(
    string Id,
    string Title,
    string Note,
    IReadOnlyList<int> Ports);

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum RouteVerdict
{
    Excellent,
    Good,
    Usable,
    Poor,
    Failed
}

public sealed class SweepResult
{
    public required RouteTarget Target { get; init; }
    public double? ConnectSeconds { get; set; }
    public double? PingMs { get; set; }
    public double? JitterMs { get; set; }
    public double? PacketLoss { get; set; }
    public double? FetchSeconds { get; set; }
    public bool FetchSucceeded { get; set; }
    public string? ExitIp { get; set; }
    public string? ExitCountry { get; set; }
    public string? FailureReason { get; set; }
    public DateTimeOffset TestedAt { get; set; } = DateTimeOffset.UtcNow;

    public string Id => Target.Id;

    public RouteVerdict Verdict
    {
        get
        {
            if (FailureReason is not null || !FetchSucceeded) return RouteVerdict.Failed;
            if (PingMs is null) return RouteVerdict.Failed;
            double ping = PingMs.Value;
            double loss = PacketLoss ?? 0.0;
            if (loss > 0.5) return RouteVerdict.Failed;
            if (loss > 0.0 && ping > 400.0) return RouteVerdict.Poor;
            if (ping < 80.0 && loss == 0.0) return RouteVerdict.Excellent;
            if (ping < 180.0 && loss == 0.0) return RouteVerdict.Good;
            if (ping < 400.0) return RouteVerdict.Usable;
            return RouteVerdict.Poor;
        }
    }

    public string VerdictTitle => Verdict.ToString();

    public double Score
    {
        get
        {
            if (Verdict == RouteVerdict.Failed) return 1_000_000_000.0;
            double connect = ConnectSeconds ?? 30.0;
            double ping = PingMs ?? 900.0;
            double loss = PacketLoss ?? 1.0;
            double fetch = FetchSeconds ?? 9.0;
            return connect * 1.0 + ping * 0.5 + loss * 400.0 + fetch * 30.0;
        }
    }
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum TunnelState
{
    Disconnected,
    Connecting,
    Connected,
    Disconnecting,
    Unknown
}

public static class TunnelStateParser
{
    public static TunnelState Parse(string? raw)
    {
        var s = (raw ?? "").Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(s)) return TunnelState.Unknown;
        if (s.Contains("disconnecting")) return TunnelState.Disconnecting;
        if (s.Contains("disconnect")) return TunnelState.Disconnected;
        if (s.Contains("reconnect") || s.Contains("connecting") || s == "interrupted") return TunnelState.Connecting;
        if (s.Contains("connected")) return TunnelState.Connected;
        return TunnelState.Unknown;
    }
}

public sealed record ProviderStatus(
    string? CliPath,
    bool Installed,
    bool LoggedIn,
    string Detail,
    TunnelState Tunnel = TunnelState.Unknown,
    string? PublicIp = null,
    string? Advisory = null,
    string? AppVersion = null,
    string? AppPath = null,
    bool ManagesSystemTunnel = true)
{
    public bool IsDrivable => Installed && LoggedIn;

    public static ProviderStatus Unavailable(bool managesTunnel = true) => new(
        CliPath: null,
        Installed: false,
        LoggedIn: false,
        Detail: "Client not found",
        ManagesSystemTunnel: managesTunnel);
}

public sealed class SweepOptions
{
    public double ConnectTimeout { get; set; } = 45.0;
    public int PingCount { get; set; } = 4;
    public bool RunFetchProbe { get; set; } = true;
    public double SettleSeconds { get; set; } = 1.0;
    public double CooldownSeconds { get; set; } = 0.75;
    public bool RandomizeOrder { get; set; }
    public bool KeepLog { get; set; }
}

public sealed class BaselineSample
{
    public double? PingMs { get; set; }
    public double? JitterMs { get; set; }
    public double? PacketLoss { get; set; }
    public double? FetchSeconds { get; set; }
    public bool FetchSucceeded { get; set; }
    public DateTimeOffset TestedAt { get; set; } = DateTimeOffset.UtcNow;
}

public sealed class SweepRun
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public DateTimeOffset StartedAt { get; init; } = DateTimeOffset.UtcNow;
    public ProviderKind Provider { get; init; }
    public BaselineSample? Baseline { get; init; }
    public IReadOnlyList<SweepResult> Results { get; init; } = Array.Empty<SweepResult>();

    public SweepResult? Best => Results
        .Where(r => r.Verdict != RouteVerdict.Failed)
        .OrderBy(r => r.Score)
        .FirstOrDefault();
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum SweepPhase
{
    Idle,
    Connecting,
    Measuring,
    Disconnecting,
    Cooling
}

public sealed record SweepSnapshot(
    bool IsRunning,
    string Phase,
    string PlainPhase,
    RouteTarget? CurrentTarget,
    int CompletedCount,
    int TotalCount,
    string Activity,
    BaselineSample? Baseline,
    DateTimeOffset? StartedAt,
    string? ErrorMessage,
    string? LogBanner,
    ProviderKind ActiveProvider,
    IReadOnlyList<SweepResult> Results);

public sealed record UpdateCheckResult(
    bool UpdateAvailable,
    string CurrentVersion,
    string LatestVersion,
    string ReleaseUrl,
    string Summary,
    string? LatestCommit = null,
    string? AssetName = null,
    string? DownloadUrl = null,
    string? ChecksumsUrl = null);

public static class RouteTargetBuilder
{
    public static readonly string[] StarterCountries =
    [
        "Turkey", "United Arab Emirates", "Armenia", "Georgia",
        "Germany", "Netherlands", "France", "Qatar"
    ];

    public static IReadOnlyList<RouteTarget> Build(
        ProviderKind provider,
        IReadOnlyList<VpnLocation> allLocations,
        IReadOnlyList<ProtocolOption> allProtocols,
        IReadOnlyCollection<string> selectedKeys,
        bool perDatacenter,
        IReadOnlyCollection<string> selectedProtocols,
        IReadOnlyCollection<int> selectedPorts)
    {
        if (selectedKeys.Count == 0 || selectedProtocols.Count == 0)
            return Array.Empty<RouteTarget>();

        var protoLookup = allProtocols
            .Where(p => selectedProtocols.Contains(p.Id))
            .ToList();
        if (protoLookup.Count == 0)
            return Array.Empty<RouteTarget>();

        var keySet = new HashSet<string>(selectedKeys, StringComparer.OrdinalIgnoreCase);
        var portSet = new HashSet<int>(selectedPorts);
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var output = new List<RouteTarget>();

        IEnumerable<(VpnLocation Loc, string Identifier)> pins;
        if (perDatacenter)
        {
            pins = allLocations
                .Where(l => keySet.Contains(l.Id))
                .Select(l => (l, l.ConnectId));
        }
        else
        {
            var grouped = allLocations
                .GroupBy(l => $"{l.CountryCode}|{l.City}", StringComparer.OrdinalIgnoreCase)
                .Where(g => keySet.Contains(g.Key))
                .Select(g => g.First());
            pins = grouped.Select(l => (l, provider == ProviderKind.Surfshark ? l.ConnectId : l.CityConnectId));
        }

        foreach (var (loc, identifier) in pins)
        {
            foreach (var proto in protoLookup)
            {
                if (proto.Ports.Count == 0)
                {
                    var target = new RouteTarget(provider, loc, identifier, proto.Id, null);
                    if (seen.Add(target.Id)) output.Add(target);
                }
                else
                {
                    foreach (var port in proto.Ports)
                    {
                        if (!portSet.Contains(port)) continue;
                        var target = new RouteTarget(provider, loc, identifier, proto.Id, port);
                        if (seen.Add(target.Id)) output.Add(target);
                    }
                }
            }
        }

        return output;
    }
}
