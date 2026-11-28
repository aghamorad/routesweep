import Foundation

/// One VPN client, driven through its own CLI.
///
/// The sweep engine knows nothing about Windscribe or ExpressVPN beyond this
/// interface, so a third provider is a new conforming type plus one line in
/// `ProviderRegistry.all` — nothing in the engine or the UI changes.
protocol VPNProvider: Sendable {

    var kind: ProviderKind { get }
    var displayName: String { get }

    /// True for providers driven by connecting/disconnecting the OS VPN tunnel
    /// (Windscribe, ExpressVPN). False for providers that test server clusters
    /// directly without disconnecting the user's active VPN (Surfshark).
    var managesSystemTunnel: Bool { get }

    /// Is the client present, is the account signed in, what is the tunnel doing.
    func probeStatus() async -> ProviderStatus

    /// The server list this provider can be swept against.
    func loadLocations() async -> [VPNLocation]

    /// Protocols the client will actually accept, with whatever ports it
    /// reports for them. Empty `ports` means the provider has no port axis.
    func protocolOptions() async -> [ProtocolOption]

    /// Anything that must be set before a connect lands — ExpressVPN has to
    /// have its protocol chosen, Windscribe takes it inline.
    func prepare(_ target: RouteTarget) async throws

    /// Issue the connect. Must return promptly rather than block until the
    /// tunnel is up, so the engine can time the transition itself.
    func beginConnect(_ target: RouteTarget) async throws

    func disconnect() async
    func tunnelState() async -> TunnelState

    /// Direct non-destructive route probe used when `managesSystemTunnel == false`.
    func probeDirectRoute(
        _ target: RouteTarget,
        options: SweepOptions,
        probeHost: String,
        probeURL: String
    ) async -> SweepResult?

    /// The address the world sees. Differs from the ISP address when the
    /// tunnel is really carrying traffic.
    func publicIP() async -> String?
}

extension VPNProvider {
    var managesSystemTunnel: Bool { true }
    func prepare(_ target: RouteTarget) async throws {}
    func publicIP() async -> String? { nil }
    func probeDirectRoute(
        _ target: RouteTarget,
        options: SweepOptions,
        probeHost: String,
        probeURL: String
    ) async -> SweepResult? { nil }
}

enum ProviderRegistry {
    static let all: [any VPNProvider] = [
        SurfsharkProvider(),
        WindscribeProvider(),
        ExpressVPNProvider(),
    ]

    static func provider(for kind: ProviderKind) -> any VPNProvider {
        all.first { $0.kind == kind } ?? SurfsharkProvider()
    }
}

// MARK: - Shared CLI output handling

enum CLIOutput {

    /// Windscribe writes a JSON log record per line ahead of the real payload.
    /// The payload is *also* embedded inside those records, escaped, so the
    /// cleanest way to read it is to drop the records and keep what is left.
    static func stripLogLines(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Pull `Key: value` pairs out of a status block, case-insensitively.
    static func keyValuePairs(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[line.startIndex..<colon]
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            let value = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            if !key.isEmpty && !value.isEmpty { out[key] = value }
        }
        return out
    }

    /// `"443, 587, 21"` → `[443, 587, 21]`
    static func parseIntList(_ text: String) -> [Int] {
        text.split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0) }
    }
}
