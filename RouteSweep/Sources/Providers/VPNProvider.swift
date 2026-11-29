import AppKit
import Foundation

// MARK: - Update-Resilient Client Discovery

/// Locates installed macOS VPN apps, CLIs, versions, and bundled resources
/// dynamically via LaunchServices, `/Applications`, `~/Applications`, bundle
/// traversal, and `PATH` — so app updates that move a CLI binary or rename an
/// app bundle never break RouteSweep.
enum VPNClientLocator {

    static func findApp(bundleIDs: [String], appNames: [String]) -> URL? {
        let fm = FileManager.default

        for bundleID in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
               fm.fileExists(atPath: url.path) {
                return url
            }
        }

        let homeApps = (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
        let roots = ["/Applications", homeApps]
        for root in roots {
            for name in appNames {
                let candidate = (root as NSString).appendingPathComponent("\(name).app")
                if fm.fileExists(atPath: candidate) {
                    return URL(fileURLWithPath: candidate)
                }
            }
        }

        let loweredNames = appNames.map { $0.lowercased() }
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items where item.lowercased().hasSuffix(".app") {
                let stem = item.lowercased()
                if loweredNames.contains(where: { stem.contains($0) }) {
                    return URL(fileURLWithPath: (root as NSString).appendingPathComponent(item))
                }
            }
        }
        return nil
    }

    static func appVersion(at appURL: URL?) -> String? {
        guard let appURL else { return nil }
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plistURL) else { return nil }
        if let short = dict["CFBundleShortVersionString"] as? String, !short.isEmpty {
            return short
        }
        if let build = dict["CFBundleVersion"] as? String, !build.isEmpty {
            return build
        }
        return nil
    }

    static func findCLI(
        in appURL: URL?,
        exactNames: [String],
        fuzzySubstrings: [String] = []
    ) -> String? {
        let fm = FileManager.default

        if let appURL {
            let subdirs = [
                "Contents/MacOS",
                "Contents/Helpers",
                "Contents/Resources",
                "Contents/SharedSupport",
                "Contents/Library/Helpers",
            ]
            for subdir in subdirs {
                let dirURL = appURL.appendingPathComponent(subdir, isDirectory: true)
                for name in exactNames {
                    let candidate = dirURL.appendingPathComponent(name).path
                    if fm.isExecutableFile(atPath: candidate) {
                        return candidate
                    }
                }
            }
            if !fuzzySubstrings.isEmpty {
                for subdir in subdirs {
                    let dirURL = appURL.appendingPathComponent(subdir, isDirectory: true)
                    guard let items = try? fm.contentsOfDirectory(atPath: dirURL.path) else { continue }
                    for item in items {
                        let low = item.lowercased()
                        guard fuzzySubstrings.allSatisfy({ low.contains($0) }) else { continue }
                        let full = dirURL.appendingPathComponent(item).path
                        var isDir: ObjCBool = false
                        if fm.fileExists(atPath: full, isDirectory: &isDir),
                           !isDir.boolValue,
                           fm.isExecutableFile(atPath: full) {
                            return full
                        }
                    }
                }
            }
        }

        for name in exactNames {
            if let found = ProcessRunner.which(name) { return found }
            for binDir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
                let candidate = "\(binDir)/\(name)"
                if fm.isExecutableFile(atPath: candidate) { return candidate }
            }
        }
        return nil
    }

    static func findResourceFile(
        in appURL: URL?,
        preferredRelativePaths: [String],
        matchingFileName: String
    ) -> URL? {
        guard let appURL else { return nil }
        let fm = FileManager.default

        for rel in preferredRelativePaths {
            let candidate = appURL.appendingPathComponent(rel)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        let resourcesURL = appURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        guard let enumerator = fm.enumerator(
            at: resourcesURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let targetLower = matchingFileName.lowercased()
        for case let fileURL as URL in enumerator {
            if fileURL.lastPathComponent.lowercased() == targetLower {
                return fileURL
            }
        }
        return nil
    }
}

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

    static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"\u{001B}\[[0-9;]*[A-Za-z]"#,
            with: "",
            options: .regularExpression
        )
    }

    /// Windscribe writes a JSON log record per line ahead of the real payload.
    /// Drop log-only JSON lines, but preserve a pure single JSON response if a
    /// future CLI outputs JSON natively.
    static func stripLogLines(_ text: String) -> String {
        let clean = stripANSI(text)
        let lines = clean.split(separator: "\n", omittingEmptySubsequences: false)
        let nonJSON = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }
        let joined = nonJSON.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? clean.trimmingCharacters(in: .whitespacesAndNewlines) : joined
    }

    /// Pull `Key: value` pairs out of either prose status blocks or a flat JSON
    /// object, case-insensitively.
    static func keyValuePairs(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        let trimmed = stripANSI(text).trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in dict {
                let key = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty && !value.isEmpty { out[key] = value }
            }
        }

        for raw in trimmed.split(separator: "\n") {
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

    static func extractIPv4(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        guard let range = text.range(
            of: #"\b(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\b"#,
            options: .regularExpression
        ) else { return nil }
        return String(text[range])
    }

    /// `"443, 587, 21"` → `[443, 587, 21]`
    static func parseIntList(_ text: String) -> [Int] {
        text.split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0) }
    }
}
