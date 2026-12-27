using System.Reflection;
using System.Text.Json.Serialization;

namespace RouteSweep.Core;

public static class BuildInfo
{
    public const string CurrentVersion = "0.4.5";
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

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum RouteTransport
{
    Tcp,
    Udp,
    Tls,
    Websocket,
    Ikev2,
    Unknown
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum ProtocolAvailability
{
    DirectReachable,
    LiveTunnel,
    RequiresTunnel,
    Unavailable
}

public static class ProtocolAvailabilityExtensions
{
    public static bool IsTestable(this ProtocolAvailability availability) =>
        availability is ProtocolAvailability.DirectReachable or ProtocolAvailability.LiveTunnel;
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum VerificationMode
{
    DirectReachability,
    AuthenticatedTunnel
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum RouteOutcome
{
    Succeeded,
    Failed,
    Skipped,
    Canceled
}

public sealed record VpnLocation(
    string Id,
    string City,
    string Node,
    string Country,
    string CountryCode,
    string Continent,
    bool IsPremium,
    string? ConnectIdentifier = null,
    string ServerType = "standard")
{
    public bool IsStatic => string.Equals(ServerType, "static", StringComparison.OrdinalIgnoreCase);
    public bool IsStandard => string.Equals(ServerType, "standard", StringComparison.OrdinalIgnoreCase);

    public string Label => string.IsNullOrEmpty(Node) ? City : $"{City} — {Node}";

    public string ConnectId => !string.IsNullOrWhiteSpace(ConnectIdentifier)
        ? ConnectIdentifier!
        : (!string.IsNullOrEmpty(Node) ? Node : (!string.IsNullOrEmpty(City) ? City : Id));

    public string CityKey => $"{(string.IsNullOrEmpty(CountryCode) ? Country : CountryCode)}|{City}";

    public string CityConnectId => !string.IsNullOrEmpty(City) ? City : ConnectId;

    public string IdentifierFor(ProviderKind provider, bool perDatacenter) => provider switch
    {
        ProviderKind.Surfshark or ProviderKind.ExpressVpn => ConnectId,
        ProviderKind.Windscribe => perDatacenter ? ConnectId : CityConnectId,
        _ => ConnectId
    };

    public static List<VpnLocation> NormalizeCatalog(IEnumerable<VpnLocation> raw)
    {
        var byId = new Dictionary<string, VpnLocation>(StringComparer.Ordinal);
        foreach (var loc in raw)
        {
            var cleanId = (loc.Id ?? "").Trim();
            if (string.IsNullOrEmpty(cleanId)) continue;
            if (byId.TryGetValue(cleanId, out var existing))
            {
                if (!existing.IsStandard && loc.IsStandard)
                    byId[cleanId] = loc;
            }
            else
            {
                byId[cleanId] = loc;
            }
        }

        return byId.Values
            .OrderBy(l => l.Country, StringComparer.OrdinalIgnoreCase)
            .ThenBy(l => l.City, StringComparer.OrdinalIgnoreCase)
            .ThenBy(l => l.IsStandard ? 0 : (l.IsStatic ? 1 : 2))
            .ThenBy(l => l.Node, StringComparer.OrdinalIgnoreCase)
            .ThenBy(l => l.Id, StringComparer.OrdinalIgnoreCase)
            .ToList();
    }
}

public sealed record RouteTarget(
    ProviderKind Provider,
    VpnLocation Location,
    string Identifier,
    string Proto,
    int? Port)
{
    public string Id => $"{Provider.ToApiId()}|{Location.Id}|{Identifier}|{Proto}{(Port.HasValue ? $":{Port.Value}" : "")}";
    public string RouteLabel => Port.HasValue ? $"{Proto}:{Port.Value}" : Proto;
    public string DisplayLabel =>
        $"{(string.IsNullOrEmpty(Location.City) ? Location.Country : Location.City)}" +
        $"{(string.IsNullOrEmpty(Location.Node) ? "" : $" ({Location.Node})")} · {RouteLabel.ToUpperInvariant()}";
}

public sealed record ProtocolOption(
    string Id,
    string Title,
    string Note,
    IReadOnlyList<int> Ports,
    RouteTransport Transport = RouteTransport.Unknown,
    ProtocolAvailability Availability = ProtocolAvailability.LiveTunnel,
    int? DefaultPort = null);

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
    public bool DirectReachable { get; set; }
    public VerificationMode VerificationMode { get; set; } = VerificationMode.AuthenticatedTunnel;
    public RouteOutcome Outcome { get; set; } = RouteOutcome.Failed;
    public string? ExitIp { get; set; }
    public string? ExitCountry { get; set; }
    public string? FailureReason { get; set; }
    public DateTimeOffset TestedAt { get; set; } = DateTimeOffset.UtcNow;

    public string Id => Target.Id;

    public RouteVerdict Verdict
    {
        get
        {
            if (Outcome is RouteOutcome.Skipped or RouteOutcome.Canceled) return RouteVerdict.Failed;
            if (FailureReason is not null) return RouteVerdict.Failed;
            if (VerificationMode == VerificationMode.AuthenticatedTunnel)
            {
                if (!FetchSucceeded) return RouteVerdict.Failed;
            }
            else
            {
                if (!DirectReachable && !FetchSucceeded) return RouteVerdict.Failed;
                if (ConnectSeconds is null) return RouteVerdict.Failed;
            }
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
            double fetch = FetchSeconds ?? (VerificationMode == VerificationMode.DirectReachability ? (ConnectSeconds ?? 1.0) : 9.0);
            return connect * 1.0 + ping * 0.5 + loss * 400.0 + fetch * 30.0;
        }
    }
}

public sealed record SweepAccounting(
    int Scheduled,
    int Succeeded,
    int Failed,
    int Skipped,
    int Canceled)
{
    public int Completed => Succeeded + Failed + Skipped + Canceled;
    public int Pending => Math.Max(0, Scheduled - Completed);
    public bool IsConsistent => Completed + Pending == Scheduled;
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
        if (s.Contains("not connected") || s.Contains("disconnect")) return TunnelState.Disconnected;
        if (s.Contains("reconnect") || s.Contains("connecting") || s == "interrupted") return TunnelState.Connecting;
        if (s.Contains("connected")) return TunnelState.Connected;
        return TunnelState.Unknown;
    }
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum CliResolutionState
{
    Verified,
    RecoveredAfterMove,
    Stale,
    Missing,
    Incompatible,
    UntrustedPathRejected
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
    bool ManagesSystemTunnel = true,
    CliResolutionState CliState = CliResolutionState.Verified)
{
    public bool IsDrivable => Installed && LoggedIn && CliState is CliResolutionState.Verified or CliResolutionState.RecoveredAfterMove;

    public static ProviderStatus Unavailable(bool managesTunnel = true) => new(
        CliPath: null,
        Installed: false,
        LoggedIn: false,
        Detail: "Client not found",
        ManagesSystemTunnel: managesTunnel,
        CliState: CliResolutionState.Missing);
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
    public string? StopReason { get; init; }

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
    bool IsStopping,
    string Phase,
    string PlainPhase,
    RouteTarget? CurrentTarget,
    int CompletedCount,
    int TotalCount,
    string Activity,
    BaselineSample? Baseline,
    DateTimeOffset? StartedAt,
    string? ErrorMessage,
    string? StopReason,
    string? LogBanner,
    ProviderKind ActiveProvider,
    SweepAccounting Accounting,
    IReadOnlyList<SweepResult> Results,
    long ResultsEpoch,
    int ResultsOffset);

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

        var normalizedLocations = VpnLocation.NormalizeCatalog(allLocations);

        var protoLookup = allProtocols
            .Where(p => selectedProtocols.Contains(p.Id) && p.Availability == (provider == ProviderKind.Surfshark
                ? ProtocolAvailability.DirectReachable : ProtocolAvailability.LiveTunnel))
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
            pins = normalizedLocations
                .Where(l => keySet.Contains(l.Id))
                .Select(l => (l, l.IdentifierFor(provider, perDatacenter: true)));
        }
        else
        {
            var grouped = normalizedLocations
                .GroupBy(l => l.CityKey, StringComparer.OrdinalIgnoreCase)
                .Where(g => keySet.Contains(g.Key))
                .Select(g => g.First());
            pins = grouped.Select(l => (l, l.IdentifierFor(provider, perDatacenter: false)));
        }

        var ambiguous = provider == ProviderKind.Windscribe
            ? normalizedLocations.GroupBy(l => l.IdentifierFor(provider, perDatacenter), StringComparer.OrdinalIgnoreCase)
                .Where(g => g.Select(l => perDatacenter ? l.Id : l.CityKey).Distinct(StringComparer.OrdinalIgnoreCase).Skip(1).Any())
                .Select(g => g.Key).ToHashSet(StringComparer.OrdinalIgnoreCase)
            : new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var (loc, identifier) in pins)
        {
            if (string.IsNullOrWhiteSpace(identifier) || ambiguous.Contains(identifier)) continue;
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

public sealed record LazySweepPlan(
    IReadOnlyList<string> DatacenterIds,
    IReadOnlyList<string> CountryNames,
    IReadOnlyList<string> ProtocolIds,
    IReadOnlyList<int> Ports,
    double EstimatedSeconds);

/// <summary>
/// Automatically plans a broad, smart 10-minute (600s) worldwide sweep
/// that strictly excludes Israel (IL / Tel Aviv / Jerusalem).
/// </summary>
public static class LazySweepPlanner
{
    public const double BudgetSeconds = 600.0;

    private static readonly string[] PriorityCountries =
    [
        "Turkey", "United Arab Emirates", "Armenia", "Georgia", "Qatar", "Cyprus", "Oman",
        "Germany", "Netherlands", "France", "United Kingdom", "Sweden", "Switzerland",
        "Austria", "Italy", "Spain", "Finland", "Norway", "Poland", "Ireland", "Belgium",
        "United States", "Canada", "Singapore", "Japan", "Australia", "South Korea"
    ];

    public static bool IsExcluded(VpnLocation loc)
    {
        var code = (loc.CountryCode ?? "").Trim().ToUpperInvariant();
        var country = (loc.Country ?? "").ToLowerInvariant();
        var city = (loc.City ?? "").ToLowerInvariant();
        return code == "IL"
            || country.Contains("israel")
            || city.Contains("tel aviv")
            || city.Contains("jerusalem");
    }

    public static LazySweepPlan Plan(
        IReadOnlyList<VpnLocation> locations,
        IReadOnlyList<ProtocolOption> protocols,
        bool managesSystemTunnel,
        double budgetSeconds = BudgetSeconds)
    {
        var normalized = VpnLocation.NormalizeCatalog(locations);
        var allowed = normalized.Where(l => !IsExcluded(l)).ToList();
        if (allowed.Count == 0)
            return new LazySweepPlan([], [], [], [], 0);

        var testableProtocols = protocols.Where(p => p.Availability.IsTestable()).ToList();
        var chosenProtocols = new List<ProtocolOption>();
        if (!managesSystemTunnel)
        {
            foreach (var id in new[] { "dausos", "openvpntcp" })
            {
                var found = testableProtocols.FirstOrDefault(p => p.Id.Equals(id, StringComparison.OrdinalIgnoreCase));
                if (found is not null) chosenProtocols.Add(found);
            }
        }
        else
        {
            foreach (var token in new[] { "wireguard", "lightway", "stealth", "tcp", "wstunnel", "udp" })
            {
                var found = testableProtocols.FirstOrDefault(p =>
                    p.Id.Contains(token, StringComparison.OrdinalIgnoreCase) && !chosenProtocols.Contains(p));
                if (found is not null) chosenProtocols.Add(found);
                if (chosenProtocols.Count >= 2) break;
            }
        }
        if (chosenProtocols.Count == 0)
            chosenProtocols.AddRange(testableProtocols.Take(2));

        var allPorts = chosenProtocols.SelectMany(p => p.Ports).Distinct().OrderBy(p => p).ToList();
        var chosenPorts = allPorts.Contains(443)
            ? new List<int> { 443 }
            : (allPorts.Count > 0 ? new List<int> { allPorts[0] } : new List<int>());

        int routesPerLocation = Math.Max(1, chosenProtocols.Sum(p =>
            p.Ports.Count == 0 ? 1 : Math.Max(1, p.Ports.Count(chosenPorts.Contains))));
        double secondsPerRoute = managesSystemTunnel ? 20.0 : 2.5;
        int maxLocations = Math.Max(3, (int)Math.Floor(budgetSeconds / secondsPerRoute) / routesPerLocation);

        var byCountry = new Dictionary<string, VpnLocation>(StringComparer.OrdinalIgnoreCase);
        foreach (var loc in allowed)
        {
            byCountry.TryAdd(loc.Country, loc);
        }

        var ordered = new List<VpnLocation>();
        var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var name in PriorityCountries)
        {
            if (byCountry.TryGetValue(name, out var loc) && used.Add(name))
                ordered.Add(loc);
        }
        foreach (var kv in byCountry.OrderBy(k => k.Key, StringComparer.OrdinalIgnoreCase))
        {
            if (used.Add(kv.Key)) ordered.Add(kv.Value);
        }

        var picked = ordered.Take(maxLocations).ToList();
        double est = Math.Min(budgetSeconds, picked.Count * routesPerLocation * secondsPerRoute);
        return new LazySweepPlan(
            picked.Select(l => l.Id).ToList(),
            picked.Select(l => l.Country).Distinct(StringComparer.OrdinalIgnoreCase).ToList(),
            chosenProtocols.Select(p => p.Id).ToList(),
            chosenPorts,
            est);
    }
}
