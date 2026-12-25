import Foundation

// MARK: - Providers

enum ProviderKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case surfshark
    case windscribe
    case expressvpn

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .surfshark: return "Surfshark"
        case .windscribe: return "Windscribe"
        case .expressvpn: return "ExpressVPN"
        }
    }

    var supportsPorts: Bool {
        switch self {
        case .surfshark: return false
        case .windscribe: return true
        case .expressvpn: return false
        }
    }
}

// MARK: - Transport, availability & verification honesty

enum RouteTransport: String, Codable, Hashable, Sendable {
    case tcp
    case udp
    case tls
    case websocket
    case ikev2
    case unknown

    var label: String {
        switch self {
        case .tcp: return "TCP"
        case .udp: return "UDP"
        case .tls: return "TLS/TCP"
        case .websocket: return "WS/TCP"
        case .ikev2: return "IKEv2/UDP"
        case .unknown: return "Unknown"
        }
    }
}

enum ProtocolAvailability: String, Codable, Hashable, Sendable {
    /// Endpoint port reachability + latency verified directly without touching system VPN.
    case directReachable
    /// Authenticated tunnel verification via provider CLI/daemon (requires explicit consent).
    case liveTunnel
    /// Protocol exists on provider, but cannot be verified without an authenticated tunnel.
    case requiresTunnel
    /// Not supported or unavailable on this client.
    case unavailable

    var isTestable: Bool {
        self == .directReachable || self == .liveTunnel
    }

    var badgeLabel: String {
        switch self {
        case .directReachable: return "Direct check"
        case .liveTunnel: return "Live tunnel"
        case .requiresTunnel: return "Needs tunnel"
        case .unavailable: return "Unavailable"
        }
    }
}

enum VerificationMode: String, Codable, Hashable, Sendable {
    case directReachability
    case authenticatedTunnel

    var label: String {
        switch self {
        case .directReachability: return "Direct reachability"
        case .authenticatedTunnel: return "Tunnel verified"
        }
    }
}

enum RouteOutcome: String, Codable, Hashable, Sendable {
    case succeeded
    case failed
    case skipped
    case canceled
}

enum CatalogSource: String, Codable, Hashable, Sendable {
    case liveCLI
    case installedApp
    case refreshedCache
    case bundledSnapshot
    case unavailable

    var label: String {
        switch self {
        case .liveCLI: return "Live client list"
        case .installedApp: return "Installed app list"
        case .refreshedCache: return "Refreshed catalog"
        case .bundledSnapshot: return "Bundled snapshot"
        case .unavailable: return "Unavailable"
        }
    }
}

enum CLIResolutionState: String, Codable, Equatable, Sendable {
    case verified
    case recoveredAfterMove
    case stale
    case missing
    case incompatible
    case untrustedPathRejected

    var label: String {
        switch self {
        case .verified: return "Verified"
        case .recoveredAfterMove: return "Recovered after app update/move"
        case .stale: return "Stale path"
        case .missing: return "Missing"
        case .incompatible: return "Incompatible CLI output"
        case .untrustedPathRejected: return "Untrusted path rejected"
        }
    }
}

struct ValidatedCLIRecord: Codable, Equatable, Sendable {
    let provider: ProviderKind
    let cliPath: String
    let bundlePath: String
    let bundleID: String
    let appVersion: String?
    let verifiedAt: Date
}

enum CatalogLoadState: Equatable, Sendable {
    case loaded
    case degradedFallback(String)
    case failed(String)

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    var failureReason: String? {
        if case .failed(let reason) = self { return reason }
        return nil
    }
}

struct CatalogMetadata: Equatable, Sendable {
    var source: CatalogSource
    var loadedAt: Date
    var totalServers: Int
    var standardServers: Int
    var staticServers: Int
    var cityCount: Int
    var countryCount: Int
    var note: String?
    var state: CatalogLoadState = .loaded

    static let empty = CatalogMetadata(
        source: .unavailable,
        loadedAt: Date(),
        totalServers: 0,
        standardServers: 0,
        staticServers: 0,
        cityCount: 0,
        countryCount: 0,
        note: "Catalog unavailable",
        state: .failed("Catalog unavailable")
    )

    var summaryLine: String {
        if case .failed(let reason) = state {
            return "Catalog error: \(reason)"
        }
        guard totalServers > 0 else { return note ?? "Catalog unavailable" }
        var parts: [String] = []
        if staticServers > 0 {
            parts.append("\(standardServers) standard + \(staticServers) static IP")
        } else {
            parts.append("\(totalServers) servers")
        }
        parts.append("\(cityCount) cities")
        parts.append("\(countryCount) countries")
        parts.append(source.label)
        if case .degradedFallback(let detail) = state, !detail.isEmpty {
            parts.append(detail)
        }
        return parts.joined(separator: " · ")
    }
}

struct CatalogLoadResult: Sendable {
    let locations: [VPNLocation]
    let metadata: CatalogMetadata
}

// MARK: - Locations

struct VPNLocation: Identifiable, Hashable, Codable, Sendable {
    /// Unique among the provider's locations.
    let id: String
    /// Clean human-readable city/location name (never empty; falls back to country for country-only regions).
    let city: String
    /// Datacenter nickname, server hostname, or region slug when distinct from city.
    let node: String
    let country: String
    let countryCode: String
    let continent: String
    let isPremium: Bool
    /// Exact identifier handed to the provider CLI or direct endpoint probe.
    let connectIdentifier: String
    /// "standard", "static", "virtual", or "special".
    let serverType: String

    init(
        id: String,
        city: String,
        node: String,
        country: String,
        countryCode: String,
        continent: String,
        isPremium: Bool,
        connectIdentifier: String? = nil,
        serverType: String = "standard"
    ) {
        self.id = id
        self.city = city
        self.node = node
        self.country = country
        self.countryCode = countryCode
        self.continent = continent
        self.isPremium = isPremium
        let fallbackConnect = !node.isEmpty ? node : (!city.isEmpty ? city : id)
        self.connectIdentifier = (connectIdentifier?.isEmpty == false) ? connectIdentifier! : fallbackConnect
        self.serverType = serverType
    }

    enum CodingKeys: String, CodingKey {
        case id, city, node, country, countryCode, continent, isPremium, connectIdentifier, serverType
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let city = try c.decode(String.self, forKey: .city)
        let node = try c.decode(String.self, forKey: .node)
        let country = try c.decode(String.self, forKey: .country)
        let countryCode = try c.decode(String.self, forKey: .countryCode)
        let continent = try c.decode(String.self, forKey: .continent)
        let isPremium = try c.decodeIfPresent(Bool.self, forKey: .isPremium) ?? false
        let connectIdentifier = try c.decodeIfPresent(String.self, forKey: .connectIdentifier)
        let serverType = try c.decodeIfPresent(String.self, forKey: .serverType) ?? "standard"
        self.init(
            id: id, city: city, node: node, country: country,
            countryCode: countryCode, continent: continent, isPremium: isPremium,
            connectIdentifier: connectIdentifier, serverType: serverType
        )
    }

    var isStatic: Bool { serverType == "static" }
    var isStandard: Bool { serverType == "standard" }

    var label: String {
        node.isEmpty ? city : "\(city) — \(node)"
    }

    /// What to pass the provider CLI/probe to target this specific server.
    var connectID: String { connectIdentifier }

    /// What to pass to get any machine in this city (for Windscribe city mode).
    var cityConnectID: String { city.isEmpty ? connectIdentifier : city }

    /// Exact identifier for a given provider + granularity.
    func identifier(for provider: ProviderKind, perDatacenter: Bool) -> String {
        switch provider {
        case .surfshark, .expressvpn:
            return connectIdentifier
        case .windscribe:
            return perDatacenter ? connectIdentifier : cityConnectID
        }
    }

    /// Two-letter code for a flag, when the provider supplies one.
    var flag: String? {
        guard countryCode.count == 2 else { return nil }
        let base: UInt32 = 0x1F1E6
        var scalars = String.UnicodeScalarView()
        for ch in countryCode.uppercased().unicodeScalars {
            guard ch.value >= 65 && ch.value <= 90,
                  let s = UnicodeScalar(base + ch.value - 65) else { return nil }
            scalars.append(s)
        }
        return String(scalars)
    }

    /// Deterministic ordering: Country -> City -> Standard before Static/Virtual -> Node -> ID.
    static func canonicalSort(_ a: VPNLocation, _ b: VPNLocation) -> Bool {
        if a.country != b.country { return a.country < b.country }
        if a.city != b.city { return a.city < b.city }
        let rankA = a.isStandard ? 0 : (a.isStatic ? 1 : 2)
        let rankB = b.isStandard ? 0 : (b.isStatic ? 1 : 2)
        if rankA != rankB { return rankA < rankB }
        if a.node != b.node { return a.node < b.node }
        return a.id < b.id
    }

    /// Deduplicates by `id` (preserving first standard entry) and applies canonical sort.
    static func normalizeCatalog(_ raw: [VPNLocation]) -> [VPNLocation] {
        var byID: [String: VPNLocation] = [:]
        for loc in raw {
            let cleanID = loc.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanID.isEmpty else { continue }
            if let existing = byID[cleanID] {
                if !existing.isStandard && loc.isStandard {
                    byID[cleanID] = loc
                }
            } else {
                byID[cleanID] = loc
            }
        }
        return byID.values.sorted(by: canonicalSort)
    }
}

// MARK: - Routes

struct RouteTarget: Identifiable, Hashable, Codable, Sendable {
    let provider: ProviderKind
    let location: VPNLocation
    /// The exact string handed to the provider CLI or direct endpoint probe.
    let identifier: String
    let proto: String
    /// Nil for providers with no port axis (ExpressVPN, Surfshark).
    let port: Int?

    /// Unique deterministic case ID incorporating provider, location ID, CLI identifier, protocol, and port.
    var id: String {
        let portPart = port.map { ":\($0)" } ?? ""
        return "\(provider.rawValue)|\(location.id)|\(identifier)|\(proto)\(portPart)"
    }

    var routeLabel: String {
        port.map { "\(proto):\($0)" } ?? proto
    }

    var displayLabel: String {
        let place = location.city.isEmpty ? location.country : location.city
        return "\(place)\(location.node.isEmpty ? "" : " (\(location.node))") · \(routeLabel.uppercased())"
    }
}

// MARK: - Protocol descriptions

struct ProtocolOption: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let note: String
    /// Ports the provider itself reports as available for this protocol.
    let ports: [Int]
    let transport: RouteTransport
    let availability: ProtocolAvailability
    /// Fixed port hint for display when `ports` is empty (e.g., 443 for Dausos, 51820 for WireGuard).
    let defaultPort: Int?

    init(
        id: String,
        title: String,
        note: String,
        ports: [Int],
        transport: RouteTransport = .unknown,
        availability: ProtocolAvailability = .liveTunnel,
        defaultPort: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.note = note
        self.ports = ports
        self.transport = transport
        self.availability = availability
        self.defaultPort = defaultPort
    }

    enum CodingKeys: String, CodingKey {
        case id, title, note, ports, transport, availability, defaultPort
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        note = try c.decode(String.self, forKey: .note)
        ports = try c.decode([Int].self, forKey: .ports)
        transport = try c.decodeIfPresent(RouteTransport.self, forKey: .transport) ?? .unknown
        availability = try c.decodeIfPresent(ProtocolAvailability.self, forKey: .availability) ?? .liveTunnel
        defaultPort = try c.decodeIfPresent(Int.self, forKey: .defaultPort)
    }
}

// MARK: - Measurements

enum RouteVerdict: String, Codable, Sendable {
    case excellent
    case good
    case usable
    case poor
    case failed

    var title: String {
        switch self {
        case .excellent: return "Excellent"
        case .good: return "Good"
        case .usable: return "Usable"
        case .poor: return "Poor"
        case .failed: return "Failed"
        }
    }
}

struct SweepResult: Identifiable, Hashable, Codable, Sendable {
    var id: String { target.id }
    let target: RouteTarget
    /// Seconds from issuing connect/TCP handshake to ready.
    var connectSeconds: Double?
    /// Round-trip time to the probe host, milliseconds.
    var pingMs: Double?
    /// Jitter across the ping sample, milliseconds.
    var jitterMs: Double?
    /// Packet loss across the ping sample, 0...1.
    var packetLoss: Double?
    /// Seconds for a real TLS fetch through an authenticated tunnel (nil for direct endpoint checks).
    var fetchSeconds: Double?
    /// Whether an authenticated tunnel fetch actually returned data (false for direct endpoint checks).
    var fetchSucceeded: Bool = false
    /// Whether a direct non-tunnel endpoint check (DNS + TCP port) succeeded.
    var directReachable: Bool = false
    /// Distinguishes direct endpoint reachability from authenticated tunnel verification.
    var verificationMode: VerificationMode = .authenticatedTunnel
    /// Explicit per-case outcome for accounting.
    var outcome: RouteOutcome = .failed
    /// Observed exit IP (authenticated tunnel) or resolved server endpoint IP (direct reachability).
    var exitIP: String?
    var exitCountry: String?
    /// Plain-language reason on failure, skip, or cancel.
    var failureReason: String?
    var testedAt: Date = Date()

    enum CodingKeys: String, CodingKey {
        case target, connectSeconds, pingMs, jitterMs, packetLoss
        case fetchSeconds, fetchSucceeded, directReachable, verificationMode, outcome
        case exitIP, exitCountry, failureReason, testedAt
    }

    init(target: RouteTarget, verificationMode: VerificationMode = .authenticatedTunnel) {
        self.target = target
        self.verificationMode = verificationMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        target = try c.decode(RouteTarget.self, forKey: .target)
        connectSeconds = try c.decodeIfPresent(Double.self, forKey: .connectSeconds)
        pingMs = try c.decodeIfPresent(Double.self, forKey: .pingMs)
        jitterMs = try c.decodeIfPresent(Double.self, forKey: .jitterMs)
        packetLoss = try c.decodeIfPresent(Double.self, forKey: .packetLoss)
        fetchSeconds = try c.decodeIfPresent(Double.self, forKey: .fetchSeconds)
        fetchSucceeded = try c.decodeIfPresent(Bool.self, forKey: .fetchSucceeded) ?? false
        directReachable = try c.decodeIfPresent(Bool.self, forKey: .directReachable) ?? false
        verificationMode = try c.decodeIfPresent(VerificationMode.self, forKey: .verificationMode) ?? .authenticatedTunnel
        exitIP = try c.decodeIfPresent(String.self, forKey: .exitIP)
        exitCountry = try c.decodeIfPresent(String.self, forKey: .exitCountry)
        failureReason = try c.decodeIfPresent(String.self, forKey: .failureReason)
        testedAt = try c.decodeIfPresent(Date.self, forKey: .testedAt) ?? Date()
        outcome = try c.decodeIfPresent(RouteOutcome.self, forKey: .outcome)
            ?? ((failureReason == nil && (fetchSucceeded || directReachable)) ? .succeeded : .failed)
    }

    var verdict: RouteVerdict {
        if outcome == .skipped || outcome == .canceled { return .failed }
        if failureReason != nil { return .failed }
        switch verificationMode {
        case .authenticatedTunnel:
            guard fetchSucceeded else { return .failed }
        case .directReachability:
            guard directReachable || fetchSucceeded else { return .failed }
            guard connectSeconds != nil else { return .failed }
        }
        guard let ping = pingMs else { return .failed }
        let loss = packetLoss ?? 0
        if loss > 0.5 { return .failed }
        if loss > 0 && ping > 400 { return .poor }
        if ping < 80 && loss == 0 { return .excellent }
        if ping < 180 && loss == 0 { return .good }
        if ping < 400 { return .usable }
        return .poor
    }

    /// Lower is better. Failed routes sort to the bottom.
    var score: Double {
        guard verdict != .failed else { return .greatestFiniteMagnitude }
        let connect = connectSeconds ?? 30
        let ping = pingMs ?? 900
        let loss = packetLoss ?? 1
        let fetch = fetchSeconds ?? (verificationMode == .directReachability ? (connectSeconds ?? 1.0) : 9)
        return connect * 1.0 + ping * 0.5 + loss * 400 + fetch * 30
    }

    var connectSort: Double { connectSeconds ?? .greatestFiniteMagnitude }
    var pingSort: Double { pingMs ?? .greatestFiniteMagnitude }
    var lossSort: Double { packetLoss ?? .greatestFiniteMagnitude }
    var fetchSort: Double { fetchSeconds ?? .greatestFiniteMagnitude }
    var locationSort: String {
        "\(target.location.country)|\(target.location.city)|\(target.location.node)"
    }

    var verdictRank: Int {
        switch verdict {
        case .excellent: return 0
        case .good: return 1
        case .usable: return 2
        case .poor: return 3
        case .failed: return 4
        }
    }
}

// MARK: - Accounting & stop reasons

enum SweepStopReason: Equatable, Codable, Sendable {
    case completed
    case userCancelled
    case budgetReached
    case authUnavailable(String)
    case daemonUnavailable(String)
    case disconnectFailed(String)
    case networkUnavailable(String)

    var title: String {
        switch self {
        case .completed: return "Completed"
        case .userCancelled: return "Stopped by user"
        case .budgetReached: return "10-minute budget reached"
        case .authUnavailable: return "Sign-in required"
        case .daemonUnavailable: return "VPN client unavailable"
        case .disconnectFailed: return "Could not confirm disconnection"
        case .networkUnavailable: return "Network unavailable"
        }
    }

    var detail: String {
        switch self {
        case .completed:
            return "All scheduled routes finished."
        case .userCancelled:
            return "Stopped at your request — partial results were kept."
        case .budgetReached:
            return "Reached the 10-minute Lazy Mode limit — showing the best routes found so far."
        case .authUnavailable(let msg),
             .daemonUnavailable(let msg),
             .disconnectFailed(let msg),
             .networkUnavailable(let msg):
            return msg
        }
    }
}

struct SweepAccounting: Equatable, Sendable {
    var scheduled: Int = 0
    var succeeded: Int = 0
    var failed: Int = 0
    var skipped: Int = 0
    var canceled: Int = 0

    var tested: Int { succeeded + failed }
    var processed: Int { succeeded + failed + skipped + canceled }
    var pending: Int { max(0, scheduled - processed) }
    var isBalanced: Bool { processed + pending == scheduled }

    static let empty = SweepAccounting()
}

// MARK: - Provider runtime status

enum TunnelState: String, Sendable {
    case disconnected
    case connecting
    case connected
    case disconnecting
    case unknown

    var isSettled: Bool { self == .connected || self == .disconnected }

    static func parse(_ raw: String) -> TunnelState {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.isEmpty { return .unknown }
        if s.contains("disconnecting") { return .disconnecting }
        if s.contains("not connected") || s.contains("disconnect") { return .disconnected }
        if s.contains("reconnect") || s.contains("connecting") || s == "interrupted" {
            return .connecting
        }
        if s.contains("connected") { return .connected }
        return .unknown
    }
}

struct ProviderStatus: Sendable {
    var cliPath: String?
    var installed: Bool
    var loggedIn: Bool
    var detail: String
    var tunnel: TunnelState = .unknown
    var publicIP: String?
    var advisory: String?
    var appVersion: String? = nil
    var appPath: String? = nil
    var cliState: CLIResolutionState = .missing

    var isDrivable: Bool { installed && loggedIn && cliState != .incompatible && cliState != .untrustedPathRejected }

    /// Whether the provider's desktop app or CLI binary is actually installed on this Mac.
    var isClientInstalled: Bool { appPath != nil || (installed && cliPath != nil && !cliPath!.hasSuffix("clusters.json")) }

    static let unavailable = ProviderStatus(
        cliPath: nil, installed: false, loggedIn: false,
        detail: "Client not found", cliState: .missing
    )
}

struct PersistedProviderSelection: Codable, Equatable, Sendable {
    let provider: ProviderKind
    let granularityRaw: String
    let selectedKeys: [String]
    let selectedProtocols: [String]
    let selectedPorts: [Int]
    let simpleCountries: [String]
}

// MARK: - Sweep configuration

struct SweepOptions: Codable, Sendable {
    var connectTimeout: Double = 45
    var pingCount: Int = 4
    var runFetchProbe: Bool = true
    var settleSeconds: Double = 1.0
    var cooldownSeconds: Double = 0.75
    var randomizeOrder: Bool = false
}

enum SweepPhase: Equatable, Sendable {
    case idle
    case connecting
    case measuring
    case disconnecting
    case cooling

    var title: String {
        switch self {
        case .idle: return "Idle"
        case .connecting: return "Connecting"
        case .measuring: return "Measuring"
        case .disconnecting: return "Disconnecting"
        case .cooling: return "Cooldown"
        }
    }
}

// MARK: - Canonical Route Plan Builder (shared invariant across Simple, Advanced, Lazy)

struct RoutePlanSummary: Equatable, Sendable {
    let targets: [RouteTarget]
    let locationCount: Int
    let testableProtocolCount: Int
    let activePortCount: Int
    let skippedProtocolIDs: [String]
    var ambiguousLocationCount: Int = 0
}

enum RoutePlanBuilder {
    static func build(
        provider: ProviderKind,
        managesSystemTunnel: Bool,
        locations: [VPNLocation],
        protocols: [ProtocolOption],
        selectedKeys: Set<String>,
        perDatacenter: Bool,
        selectedProtocols: Set<String>,
        selectedPorts: Set<Int>
    ) -> RoutePlanSummary {
        guard !selectedKeys.isEmpty, !selectedProtocols.isEmpty else {
            return RoutePlanSummary(targets: [], locationCount: 0, testableProtocolCount: 0, activePortCount: 0, skippedProtocolIDs: [])
        }

        let orderedLocations = VPNLocation.normalizeCatalog(locations)
        let pins: [(VPNLocation, String)]
        if perDatacenter {
            pins = orderedLocations
                .filter { selectedKeys.contains($0.id) }
                .map { ($0, $0.identifier(for: provider, perDatacenter: true)) }
        } else {
            var byCity: [String: VPNLocation] = [:]
            var order: [String] = []
            for loc in orderedLocations {
                let key = RouteSelectionPolicy.cityKey(loc)
                if byCity[key] == nil {
                    byCity[key] = loc
                    order.append(key)
                }
            }
            pins = order
                .filter { selectedKeys.contains($0) }
                .compactMap { byCity[$0] }
                .map { ($0, $0.identifier(for: provider, perDatacenter: false)) }
        }

        guard !pins.isEmpty else {
            return RoutePlanSummary(targets: [], locationCount: 0, testableProtocolCount: 0, activePortCount: 0, skippedProtocolIDs: [])
        }

        // The vendor CLI takes only the city or node string. A unique UI row ID
        // does not distinguish identical CLI commands for different places.
        let ambiguous: Set<String>
        if provider == .windscribe {
            var identities: [String: Set<String>] = [:]
            for loc in orderedLocations {
                let key = loc.identifier(for: provider, perDatacenter: perDatacenter).lowercased()
                identities[key, default: []].insert(perDatacenter ? loc.id : RouteSelectionPolicy.cityKey(loc))
            }
            ambiguous = Set(identities.compactMap { $0.value.count > 1 ? $0.key : nil })
        } else {
            ambiguous = []
        }
        let usablePins = pins.filter { !$0.1.isEmpty && !ambiguous.contains($0.1.lowercased()) }
        var testableProtos: [ProtocolOption] = []
        var skippedProtos: [String] = []
        for proto in protocols where selectedProtocols.contains(proto.id) {
            let allowed: Bool = managesSystemTunnel
                ? (proto.availability == .liveTunnel)
                : (proto.availability == .directReachable)
            if allowed {
                testableProtos.append(proto)
            } else {
                skippedProtos.append(proto.id)
            }
        }

        var out: [RouteTarget] = []
        var seen = Set<String>()
        var usedPorts = Set<Int>()
        var usedProtos = Set<String>()

        for (location, identifier) in usablePins {
            guard !identifier.isEmpty else { continue }
            for proto in testableProtos {
                if proto.ports.isEmpty {
                    let target = RouteTarget(
                        provider: provider, location: location,
                        identifier: identifier, proto: proto.id, port: nil
                    )
                    if seen.insert(target.id).inserted {
                        out.append(target)
                        usedProtos.insert(proto.id)
                    }
                } else {
                    for port in proto.ports where selectedPorts.contains(port) {
                        let target = RouteTarget(
                            provider: provider, location: location,
                            identifier: identifier, proto: proto.id, port: port
                        )
                        if seen.insert(target.id).inserted {
                            out.append(target)
                            usedPorts.insert(port)
                            usedProtos.insert(proto.id)
                        }
                    }
                }
            }
        }

        return RoutePlanSummary(
            targets: out,
            locationCount: usablePins.count,
            testableProtocolCount: usedProtos.count,
            activePortCount: usedPorts.count,
            skippedProtocolIDs: skippedProtos,
            ambiguousLocationCount: pins.filter { ambiguous.contains($0.1.lowercased()) }.count
        )
    }
}

// MARK: - 10-Minute Lazy Mode Planner

struct LazySweepPlan: Sendable {
    let datacenterIDs: Set<String>
    let cityKeys: Set<String>
    let countryNames: Set<String>
    let protocolIDs: Set<String>
    let ports: Set<Int>
    let estimatedSeconds: Double
}

enum LazySweepPlanner {
    static let budgetSeconds: Double = 600

    static func isExcluded(_ location: VPNLocation) -> Bool {
        let code = location.countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let country = location.country.lowercased()
        let city = location.city.lowercased()
        return code == "IL"
            || country.contains("israel")
            || city.contains("tel aviv")
            || city.contains("jerusalem")
    }

    private static let priorityCountries: [String] = [
        "Turkey", "United Arab Emirates", "Armenia", "Georgia", "Qatar", "Cyprus", "Oman",
        "Germany", "Netherlands", "France", "United Kingdom", "Sweden", "Switzerland",
        "Austria", "Italy", "Spain", "Finland", "Norway", "Poland", "Ireland", "Belgium",
        "United States", "Canada", "Singapore", "Japan", "Australia", "South Korea"
    ]

    static func plan(
        locations: [VPNLocation],
        protocols: [ProtocolOption],
        managesSystemTunnel: Bool,
        budgetSeconds: Double = LazySweepPlanner.budgetSeconds
    ) -> LazySweepPlan {
        let normalized = VPNLocation.normalizeCatalog(locations)
        let allowed = normalized.filter { !isExcluded($0) }
        guard !allowed.isEmpty else {
            return LazySweepPlan(datacenterIDs: [], cityKeys: [], countryNames: [], protocolIDs: [], ports: [], estimatedSeconds: 0)
        }

        let eligibleProtocols = protocols.filter { opt in
            managesSystemTunnel ? (opt.availability == .liveTunnel) : (opt.availability == .directReachable)
        }
        let pool = eligibleProtocols.isEmpty ? protocols.filter { $0.availability.isTestable } : eligibleProtocols

        let chosenProtocols: [ProtocolOption]
        if !managesSystemTunnel {
            let preferred = ["dausos", "openvpntcp"]
            let matched = preferred.compactMap { id in pool.first { $0.id.lowercased() == id } }
            chosenProtocols = matched.isEmpty ? Array(pool.prefix(2)) : matched
        } else {
            let preferredOrder = ["wireguard", "lightway", "stealth", "tcp", "wstunnel", "udp"]
            var picked: [ProtocolOption] = []
            for token in preferredOrder {
                if let found = pool.first(where: { $0.id.lowercased().contains(token) && !picked.contains($0) }) {
                    picked.append(found)
                }
                if picked.count >= 2 { break }
            }
            chosenProtocols = picked.isEmpty ? Array(pool.prefix(2)) : picked
        }

        let protoIDs = Set(chosenProtocols.map(\.id))
        let allOfferedPorts = Set(chosenProtocols.flatMap(\.ports))
        let chosenPorts: Set<Int>
        if allOfferedPorts.contains(443) {
            chosenPorts = [443]
        } else if let firstPort = allOfferedPorts.sorted().first {
            chosenPorts = [firstPort]
        } else {
            chosenPorts = []
        }

        let routesPerLocation = max(1, chosenProtocols.reduce(0) { sum, opt in
            if opt.ports.isEmpty { return sum + 1 }
            return sum + opt.ports.filter { chosenPorts.contains($0) }.count
        })

        let secondsPerRoute: Double = managesSystemTunnel ? 20.0 : 2.5
        let maxLocations = max(3, Int((budgetSeconds / secondsPerRoute).rounded(.down)) / routesPerLocation)

        // One standard representative server per country, priority hubs first.
        var byCountry: [String: VPNLocation] = [:]
        for loc in allowed {
            if byCountry[loc.country] == nil {
                byCountry[loc.country] = loc
            }
        }

        var ordered: [VPNLocation] = []
        var used = Set<String>()
        for name in priorityCountries {
            if let loc = byCountry[name], used.insert(name).inserted {
                ordered.append(loc)
            }
        }
        for name in byCountry.keys.sorted() where used.insert(name).inserted {
            if let loc = byCountry[name] {
                ordered.append(loc)
            }
        }

        let selected = Array(ordered.prefix(maxLocations))
        let totalRoutes = selected.count * routesPerLocation
        return LazySweepPlan(
            datacenterIDs: Set(selected.map(\.id)),
            cityKeys: Set(selected.map(RouteSelectionPolicy.cityKey)),
            countryNames: Set(selected.map(\.country)),
            protocolIDs: protoIDs,
            ports: chosenPorts,
            estimatedSeconds: min(budgetSeconds, Double(totalRoutes) * secondsPerRoute)
        )
    }
}
