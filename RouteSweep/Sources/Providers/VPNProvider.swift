import AppKit
import Foundation
import Security

// MARK: - Cryptographic Vendor Code-Trust Verification (Fail-Closed)

struct VendorSigningPolicy: Equatable, Sendable {
    let expectedTeamIDs: [String]
    let expectedBundleIDs: [String]
    let expectedCLINames: [String]
    let allowedRelativeSubdirs: [String]

    static let defaultAllowedSubdirs = [
        "Contents/MacOS",
        "Contents/Helpers",
        "Contents/Resources/bin",
    ]

    /// Verified locally from /Applications/Windscribe.app (v2.25.8) via read-only codesign -dv:
    /// Developer ID Application: Windscribe Limited (GYZJYS7XUG), Identifier=com.windscribe.client, CLI=windscribe-cli.
    static let windscribe = VendorSigningPolicy(
        expectedTeamIDs: ["GYZJYS7XUG"],
        expectedBundleIDs: [
            "com.windscribe.client",
            "com.windscribe.gui.macos",
            "com.aaa.windscribe.gui",
        ],
        expectedCLINames: ["windscribe-cli"],
        allowedRelativeSubdirs: defaultAllowedSubdirs
    )

    /// Verified locally from /Applications/ExpressVPN.app (v14.3.1) via read-only codesign -dv:
    /// Developer ID Application: Expressco Services, LLC (TC292Y5427), Identifier=com.express.vpn, CLI=expressvpnctl.
    static let expressvpn = VendorSigningPolicy(
        expectedTeamIDs: ["TC292Y5427"],
        expectedBundleIDs: [
            "com.express.vpn",
            "com.expressvpn.ExpressVPN",
        ],
        expectedCLINames: ["expressvpnctl", "expressvpn"],
        allowedRelativeSubdirs: defaultAllowedSubdirs
    )
}

enum CodeTrustOutcome: Equatable, Sendable {
    case trusted(signingIdentifier: String?, teamID: String?)
    case rejected(String)
}

/// Injectable solely for isolated synthetic unit/acceptance tests; production always uses
/// `AppleSecurityCodeTrustVerifier` with zero env/defaults bypass.
protocol CodeTrustVerifying: Sendable {
    func verify(cliPath: String, bundlePath: String, policy: VendorSigningPolicy) -> CodeTrustOutcome
}

struct AppleSecurityCodeTrustVerifier: CodeTrustVerifying {
    func verify(cliPath: String, bundlePath: String, policy: VendorSigningPolicy) -> CodeTrustOutcome {
        let teamIDs = policy.expectedTeamIDs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !teamIDs.isEmpty else {
            return .rejected("No verified vendor Team ID policy configured (fail-closed)")
        }

        let teamClauses = teamIDs.map { "certificate leaf[subject.OU] = \"\($0)\"" }.joined(separator: " or ")
        let reqString = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and (\(teamClauses))"

        var requirement: SecRequirement?
        let reqStatus = SecRequirementCreateWithString(reqString as CFString, [], &requirement)
        guard reqStatus == errSecSuccess, let secRequirement = requirement else {
            return .rejected("Failed to compile Security framework requirement (OSStatus \(reqStatus))")
        }

        let strictFlags = SecCSFlags(rawValue: kSecCSStrictValidate)

        // 1. Verify enclosing .app bundle signature + signed CFBundleIdentifier (sealed, not raw Info.plist)
        var bundleCode: SecStaticCode?
        let bCreate = SecStaticCodeCreateWithPath(URL(fileURLWithPath: bundlePath) as CFURL, [], &bundleCode)
        guard bCreate == errSecSuccess, let bStatic = bundleCode else {
            return .rejected("Could not inspect bundle code signature for \(bundlePath) (OSStatus \(bCreate))")
        }
        var bErr: Unmanaged<CFError>?
        let bValid = SecStaticCodeCheckValidityWithErrors(bStatic, strictFlags, secRequirement, &bErr)
        guard bValid == errSecSuccess else {
            let msg = bErr?.takeRetainedValue().localizedDescription ?? "OSStatus \(bValid)"
            return .rejected("Enclosing app bundle failed Developer ID signature validation: \(msg)")
        }
        guard let bInfo = signingInfo(for: bStatic) else {
            return .rejected("Could not read bundle signing information for \(bundlePath)")
        }
        let allowedBundleIDs = Set(policy.expectedBundleIDs.map { $0.lowercased() })
        guard let signedBundleID = bInfo.identifier, allowedBundleIDs.contains(signedBundleID.lowercased()) else {
            return .rejected("Signed bundle identifier '\(bInfo.identifier ?? "none")' does not match expected vendor bundle IDs")
        }
        let allowedTeams = Set(teamIDs)
        guard let bundleTeam = bInfo.teamID, allowedTeams.contains(bundleTeam) else {
            return .rejected("Signed bundle Team ID '\(bInfo.teamID ?? "none")' does not match expected vendor Team ID")
        }

        // 2. Verify CLI executable itself is validly Developer ID signed by the exact same vendor Team ID
        var cliCode: SecStaticCode?
        let cCreate = SecStaticCodeCreateWithPath(URL(fileURLWithPath: cliPath) as CFURL, [], &cliCode)
        guard cCreate == errSecSuccess, let cStatic = cliCode else {
            return .rejected("Could not inspect CLI code signature for \(cliPath) (OSStatus \(cCreate))")
        }
        var cErr: Unmanaged<CFError>?
        let cValid = SecStaticCodeCheckValidityWithErrors(cStatic, strictFlags, secRequirement, &cErr)
        guard cValid == errSecSuccess else {
            let msg = cErr?.takeRetainedValue().localizedDescription ?? "OSStatus \(cValid)"
            return .rejected("CLI executable failed Developer ID signature validation: \(msg)")
        }
        guard let cInfo = signingInfo(for: cStatic),
              let cliTeam = cInfo.teamID,
              allowedTeams.contains(cliTeam) else {
            return .rejected("CLI executable Team ID does not match expected vendor Team ID")
        }

        return .trusted(signingIdentifier: cInfo.identifier ?? signedBundleID, teamID: cliTeam)
    }

    private func signingInfo(for staticCode: SecStaticCode) -> (identifier: String?, teamID: String?)? {
        var infoCF: CFDictionary?
        let status = SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &infoCF
        )
        guard status == errSecSuccess, let dict = infoCF as? [String: Any] else { return nil }
        let ident = dict[kSecCodeInfoIdentifier as String] as? String
        let team = dict[kSecCodeInfoTeamIdentifier as String] as? String
        return (ident, team)
    }
}

// MARK: - Update-Resilient Client Discovery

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

    /// Read-only detection of any connected macOS NetworkExtension / system VPN service.
    static func activeSystemVPNServiceName() async -> String? {
        guard let output = try? await ProcessRunner.run("/usr/sbin/scutil", ["--nc", "list"], timeout: 4) else {
            return nil
        }
        for raw in output.stdout.split(separator: "\n") {
            let line = String(raw)
            guard line.lowercased().contains("(connected)") else { continue }
            if let firstQuote = line.firstIndex(of: "\""),
               let lastQuote = line.lastIndex(of: "\""),
               firstQuote < lastQuote {
                return String(line[line.index(after: firstQuote)..<lastQuote])
            }
            return "Active macOS VPN"
        }
        return nil
    }

    // MARK: - Trust-Bounded Persisted CLI Resolution (Fail-Closed)

    struct CLIResolutionResult: Equatable, Sendable {
        let state: CLIResolutionState
        let cliPath: String?
        let bundlePath: String?
        let bundleID: String?
        let appVersion: String?
        let detail: String?
    }

    static var defaultTrustedAppRoots: [String] {
        [
            "/Applications",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications"),
        ]
    }

    static func cliDefaultsKey(for provider: ProviderKind) -> String {
        "routesweep.validatedCLI.\(provider.rawValue)"
    }

    static func loadPersistedCLI(for provider: ProviderKind, defaults: UserDefaults = .standard) -> ValidatedCLIRecord? {
        guard let data = defaults.data(forKey: cliDefaultsKey(for: provider)) else { return nil }
        return try? JSONDecoder().decode(ValidatedCLIRecord.self, from: data)
    }

    static func savePersistedCLI(_ record: ValidatedCLIRecord, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: cliDefaultsKey(for: record.provider))
        }
    }

    static func clearPersistedCLI(for provider: ProviderKind, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: cliDefaultsKey(for: provider))
    }

    /// Validates that `cliPath` resolves to a regular, non-world-writable, allowlisted executable
    /// inside a non-world-writable trusted `.app` bundle, whose sealed code signature and CLI
    /// executable signature both pass Developer ID trust verification (`Security.framework`).
    /// Never executes the binary; fails closed on spoofed plists, unsigned/ad-hoc binaries,
    /// unexpected executables inside an app, world-writable paths, or symlink escapes.
    static func validateOfficialCLIPath(
        _ cliPath: String,
        policy: VendorSigningPolicy,
        trustedAppRoots: [String] = defaultTrustedAppRoots,
        trustVerifier: any CodeTrustVerifying = AppleSecurityCodeTrustVerifier()
    ) -> CLIResolutionResult {
        let fm = FileManager.default
        let resolvedCLI = URL(fileURLWithPath: cliPath).resolvingSymlinksInPath().standardizedFileURL.path
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedCLI, isDirectory: &isDir), !isDir.boolValue else {
            return CLIResolutionResult(state: .missing, cliPath: nil, bundlePath: nil, bundleID: nil, appVersion: nil, detail: "CLI executable no longer exists at \(cliPath)")
        }
        guard fm.isExecutableFile(atPath: resolvedCLI) else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: nil, bundleID: nil, appVersion: nil, detail: "File at \(resolvedCLI) is not executable")
        }
        if isWorldWritable(resolvedCLI) {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: nil, bundleID: nil, appVersion: nil, detail: "Refused world-writable executable at \(resolvedCLI)")
        }
        let parentDir = (resolvedCLI as NSString).deletingLastPathComponent
        if isWorldWritable(parentDir) {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: nil, bundleID: nil, appVersion: nil, detail: "Refused executable inside world-writable directory \(parentDir)")
        }

        // Walk up to enclosing .app bundle
        var cursor = URL(fileURLWithPath: resolvedCLI)
        var foundBundle: URL?
        while cursor.path != "/" && !cursor.path.isEmpty {
            if cursor.pathExtension.lowercased() == "app" {
                foundBundle = cursor
                break
            }
            cursor.deleteLastPathComponent()
        }
        guard let bundleURL = foundBundle else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: nil, bundleID: nil, appVersion: nil, detail: "Refused CLI outside an official .app bundle: \(resolvedCLI)")
        }

        let resolvedBundle = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        if isWorldWritable(resolvedBundle) {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "Refused world-writable .app bundle: \(resolvedBundle)")
        }

        let normalizedRoots = trustedAppRoots.map {
            URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path
        }
        let inTrustedRoot = normalizedRoots.contains { root in
            resolvedBundle == root || resolvedBundle.hasPrefix(root.hasSuffix("/") ? root : root + "/")
        }
        guard inTrustedRoot else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "Refused .app outside trusted Applications folders: \(resolvedBundle)")
        }

        // Strict executable filename + relative bundle subdir allowlist (blocks arbitrary executables inside an .app)
        let bundlePrefix = resolvedBundle.hasSuffix("/") ? resolvedBundle : resolvedBundle + "/"
        guard resolvedCLI.hasPrefix(bundlePrefix) else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "CLI escaped enclosing bundle boundary: \(resolvedCLI)")
        }
        let relativePath = String(resolvedCLI.dropFirst(bundlePrefix.count))
        let execName = (relativePath as NSString).lastPathComponent
        let relParent = (relativePath as NSString).deletingLastPathComponent
        let allowedNames = Set(policy.expectedCLINames)
        guard !allowedNames.isEmpty, allowedNames.contains(execName) else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "Refused unexpected executable '\(execName)' inside \(resolvedBundle)")
        }
        let allowedSubdirs = Set(policy.allowedRelativeSubdirs)
        guard !allowedSubdirs.isEmpty, allowedSubdirs.contains(relParent) else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "Refused executable outside expected bundle directory ('\(relParent)')")
        }

        let plistURL = URL(fileURLWithPath: resolvedBundle).appendingPathComponent("Contents/Info.plist")
        guard let plist = NSDictionary(contentsOf: plistURL),
              let bundleID = plist["CFBundleIdentifier"] as? String,
              !bundleID.isEmpty else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "Missing CFBundleIdentifier in \(resolvedBundle)")
        }

        let allowedSet = Set(policy.expectedBundleIDs.map { $0.lowercased() })
        guard allowedSet.contains(bundleID.lowercased()) else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: bundleID, appVersion: nil, detail: "Bundle ID '\(bundleID)' does not match official provider identity")
        }

        // Cryptographic signature & vendor Team ID check (never bypassed in production)
        switch trustVerifier.verify(cliPath: resolvedCLI, bundlePath: resolvedBundle, policy: policy) {
        case .trusted:
            let version = appVersion(at: URL(fileURLWithPath: resolvedBundle))
            return CLIResolutionResult(
                state: .verified,
                cliPath: resolvedCLI,
                bundlePath: resolvedBundle,
                bundleID: bundleID,
                appVersion: version,
                detail: nil
            )
        case .rejected(let reason):
            return CLIResolutionResult(
                state: .untrustedPathRejected,
                cliPath: nil,
                bundlePath: resolvedBundle,
                bundleID: bundleID,
                appVersion: nil,
                detail: reason
            )
        }
    }

    private static func isWorldWritable(_ path: String) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let posix = attrs[.posixPermissions] as? NSNumber else {
            return true // fail closed if permissions cannot be read
        }
        return (posix.intValue & 0o002) != 0
    }

    /// Revalidates any persisted CLI record and automatically recovers if the vendor app
    /// updated, moved, or changed version inside trusted app roots. Fails closed on untrusted paths.
    static func resolveValidatedCLI(
        provider: ProviderKind,
        policy: VendorSigningPolicy,
        appNames: [String],
        trustedAppRoots: [String] = defaultTrustedAppRoots,
        useWorkspaceLookup: Bool = true,
        defaults: UserDefaults = .standard,
        trustVerifier: any CodeTrustVerifying = AppleSecurityCodeTrustVerifier()
    ) -> CLIResolutionResult {
        let persisted = loadPersistedCLI(for: provider, defaults: defaults)
        var sawUntrustedPersisted = false
        var hadPriorValidRecord = false

        if let rec = persisted {
            hadPriorValidRecord = true
            let check = validateOfficialCLIPath(
                rec.cliPath,
                policy: policy,
                trustedAppRoots: trustedAppRoots,
                trustVerifier: trustVerifier
            )
            if check.state == .verified {
                let versionChanged = rec.appVersion != check.appVersion
                if versionChanged {
                    let updated = ValidatedCLIRecord(
                        provider: provider,
                        cliPath: check.cliPath!,
                        bundlePath: check.bundlePath!,
                        bundleID: check.bundleID!,
                        appVersion: check.appVersion,
                        verifiedAt: Date()
                    )
                    savePersistedCLI(updated, defaults: defaults)
                    return CLIResolutionResult(
                        state: .recoveredAfterMove,
                        cliPath: check.cliPath,
                        bundlePath: check.bundlePath,
                        bundleID: check.bundleID,
                        appVersion: check.appVersion,
                        detail: "Updated \(provider.displayName) CLI verified (\(rec.appVersion ?? "unknown") -> \(check.appVersion ?? "unknown"))"
                    )
                }
                return check
            }
            if check.state == .untrustedPathRejected {
                sawUntrustedPersisted = true
            }
        }

        // Re-discover strictly inside trusted app roots using exact executable names only (no fuzzy matching)
        var candidateApps: [URL] = []
        if useWorkspaceLookup {
            for bid in policy.expectedBundleIDs {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                    candidateApps.append(url)
                }
            }
        }
        let fm = FileManager.default
        let loweredNames = appNames.map { $0.lowercased() }
        for root in trustedAppRoots {
            for name in appNames {
                let exact = URL(fileURLWithPath: root).appendingPathComponent("\(name).app")
                if fm.fileExists(atPath: exact.path) { candidateApps.append(exact) }
            }
            if let entries = try? fm.contentsOfDirectory(atPath: root) {
                for entry in entries where entry.lowercased().hasSuffix(".app") {
                    let low = entry.lowercased()
                    if loweredNames.contains(where: { low.contains($0) }) {
                        candidateApps.append(URL(fileURLWithPath: root).appendingPathComponent(entry))
                    }
                }
            }
        }

        var seenApps = Set<String>()
        for appURL in candidateApps {
            let resolvedApp = appURL.resolvingSymlinksInPath().standardizedFileURL
            guard seenApps.insert(resolvedApp.path).inserted else { continue }
            guard let candidateCLI = findCLIInBundleOnly(
                in: resolvedApp,
                exactNames: policy.expectedCLINames,
                allowedSubdirs: policy.allowedRelativeSubdirs
            ) else {
                continue
            }
            let validated = validateOfficialCLIPath(
                candidateCLI,
                policy: policy,
                trustedAppRoots: trustedAppRoots,
                trustVerifier: trustVerifier
            )
            if validated.state == .verified, let cliPath = validated.cliPath, let bPath = validated.bundlePath, let bID = validated.bundleID {
                let record = ValidatedCLIRecord(
                    provider: provider,
                    cliPath: cliPath,
                    bundlePath: bPath,
                    bundleID: bID,
                    appVersion: validated.appVersion,
                    verifiedAt: Date()
                )
                savePersistedCLI(record, defaults: defaults)
                return CLIResolutionResult(
                    state: hadPriorValidRecord ? .recoveredAfterMove : .verified,
                    cliPath: cliPath,
                    bundlePath: bPath,
                    bundleID: bID,
                    appVersion: validated.appVersion,
                    detail: hadPriorValidRecord ? "Recovered \(provider.displayName) CLI at \(cliPath)" : nil
                )
            }
        }

        if sawUntrustedPersisted {
            return CLIResolutionResult(
                state: .untrustedPathRejected,
                cliPath: nil,
                bundlePath: nil,
                bundleID: nil,
                appVersion: nil,
                detail: "Saved CLI path failed trust validation and no official \(provider.displayName) app was found."
            )
        }
        return CLIResolutionResult(
            state: hadPriorValidRecord ? .stale : .missing,
            cliPath: nil,
            bundlePath: nil,
            bundleID: nil,
            appVersion: nil,
            detail: hadPriorValidRecord
                ? "Previously verified \(provider.displayName) CLI is missing; reopen or reinstall \(provider.displayName)."
                : "\(provider.displayName) CLI not found."
        )
    }

    private static func findCLIInBundleOnly(
        in appURL: URL,
        exactNames: [String],
        allowedSubdirs: [String]
    ) -> String? {
        let fm = FileManager.default
        for subdir in allowedSubdirs {
            let dirURL = appURL.appendingPathComponent(subdir, isDirectory: true)
            for name in exactNames {
                let candidate = dirURL.appendingPathComponent(name).path
                if fm.isExecutableFile(atPath: candidate) { return candidate }
            }
        }
        return nil
    }
}

/// One VPN client, driven through its own CLI or direct endpoint probe.
protocol VPNProvider: Sendable {

    var kind: ProviderKind { get }
    var displayName: String { get }

    /// True for providers driven by connecting/disconnecting the OS VPN tunnel
    /// (Windscribe, ExpressVPN). False for direct non-destructive probes (Surfshark).
    var managesSystemTunnel: Bool { get }

    func probeStatus() async -> ProviderStatus
    func loadLocations() async -> [VPNLocation]
    func loadCatalog() async -> CatalogLoadResult
    func protocolOptions() async -> [ProtocolOption]
    func prepare(_ target: RouteTarget) async throws
    func beginConnect(_ target: RouteTarget) async throws
    func disconnect() async
    func tunnelState() async -> TunnelState

    func probeDirectRoute(
        _ target: RouteTarget,
        options: SweepOptions,
        probeHost: String,
        probeURL: String
    ) async -> SweepResult?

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

    func loadCatalog() async -> CatalogLoadResult {
        let locs = VPNLocation.normalizeCatalog(await loadLocations())
        return CatalogLoadResult(
            locations: locs,
            metadata: Self.buildMetadata(for: locs, source: locs.isEmpty ? .unavailable : .bundledSnapshot, note: nil)
        )
    }

    static func buildMetadata(
        for locations: [VPNLocation],
        source: CatalogSource,
        note: String? = nil,
        degradedReason: String? = nil
    ) -> CatalogMetadata {
        let standard = locations.filter(\.isStandard).count
        let staticCount = locations.filter(\.isStatic).count
        let cities = Set(locations.map { "\($0.countryCode)|\($0.city)" }).count
        let countries = Set(locations.map(\.country)).count
        let effectiveSource: CatalogSource = locations.isEmpty ? .unavailable : source
        let loadState: CatalogLoadState
        if locations.isEmpty {
            loadState = .failed(note ?? "Server catalog returned no servers.")
        } else if let degradedReason, !degradedReason.isEmpty {
            loadState = .degradedFallback(degradedReason)
        } else if source == .bundledSnapshot {
            loadState = .degradedFallback(note ?? "Bundled snapshot")
        } else {
            loadState = .loaded
        }
        return CatalogMetadata(
            source: effectiveSource,
            loadedAt: Date(),
            totalServers: locations.count,
            standardServers: standard,
            staticServers: staticCount,
            cityCount: cities,
            countryCount: countries,
            note: note,
            state: loadState
        )
    }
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

    static func stripLogLines(_ text: String) -> String {
        let clean = stripANSI(text)
        let lines = clean.split(separator: "\n", omittingEmptySubsequences: false)
        let nonJSON = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }
        let joined = nonJSON.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? clean.trimmingCharacters(in: .whitespacesAndNewlines) : joined
    }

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

    static func parseIntList(_ text: String) -> [Int] {
        text.split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0) }
    }

    /// Parses strictly comma/whitespace-separated valid TCP/UDP port numbers (1...65535),
    /// rejecting error/usage prose lines so CLI errors with numbers (e.g. "Error 404") never become ports.
    static func parsePortList(_ text: String) -> [Int] {
        let clean = stripLogLines(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let low = clean.lowercased()
        let errorMarkers = ["error", "usage:", "unknown", "invalid", "not found", "failed", "warning"]
        if errorMarkers.contains(where: low.contains) { return [] }

        var ports: [Int] = []
        var seen = Set<Int>()
        for token in clean.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            let s = String(token)
            guard s.allSatisfy(\.isNumber), let n = Int(s), (1...65535).contains(n) else {
                return []
            }
            if seen.insert(n).inserted {
                ports.append(n)
            }
        }
        return ports
    }

    static func isAuthUnavailableError(_ text: String) -> Bool {
        let low = text.lowercased()
        return low.contains("not logged in")
            || low.contains("signed out")
            || low.contains("please login")
            || low.contains("please sign in")
            || low.contains("not activated")
            || low.contains("authentication required")
            || low.contains("account expired")
    }

    static func isDaemonUnavailableError(_ text: String) -> Bool {
        let low = text.lowercased()
        return low.contains("gui client must be running")
            || low.contains("daemon is inactive")
            || low.contains("background service is not running")
            || low.contains("not found. install")
            || low.contains("no such file or directory")
            || low.contains("service is not running")
            || low.contains("app is not running")
    }
}
