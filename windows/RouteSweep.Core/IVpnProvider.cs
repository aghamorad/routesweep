namespace RouteSweep.Core;

public interface IVpnProvider
{
    ProviderKind Kind { get; }
    string DisplayName { get; }

    /// <summary>
    /// True for providers driven by connecting/disconnecting the OS VPN tunnel
    /// (Windscribe, ExpressVPN). False for direct non-destructive cluster probes (Surfshark).
    /// </summary>
    bool ManagesSystemTunnel { get; }

    Task<ProviderStatus> ProbeStatusAsync(CancellationToken ct = default);
    Task<IReadOnlyList<VpnLocation>> LoadLocationsAsync(CancellationToken ct = default);
    Task<IReadOnlyList<ProtocolOption>> ProtocolOptionsAsync(CancellationToken ct = default);
    Task<int> RefreshLocationsAsync(CancellationToken ct = default);

    Task PrepareAsync(RouteTarget target, CancellationToken ct = default);
    Task BeginConnectAsync(RouteTarget target, CancellationToken ct = default);
    Task DisconnectAsync(CancellationToken ct = default);
    Task<TunnelState> TunnelStateAsync(CancellationToken ct = default);

    Task<SweepResult?> ProbeDirectRouteAsync(
        RouteTarget target,
        SweepOptions options,
        string probeHost,
        string probeUrl,
        CancellationToken ct = default);
}

public static class ProviderRegistry
{
    public static readonly IReadOnlyList<IVpnProvider> All =
    [
        new SurfsharkProvider(),
        new WindscribeProvider(),
        new ExpressVpnProvider()
    ];

    public static IVpnProvider Get(ProviderKind kind)
        => All.FirstOrDefault(p => p.Kind == kind) ?? All[0];
}
