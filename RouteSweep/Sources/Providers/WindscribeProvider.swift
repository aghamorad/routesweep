import Foundation

struct WindscribeProvider: VPNProvider {

    let kind: ProviderKind = .windscribe
    let displayName = "Windscribe"

    /// Fallback ports mirroring `windscribe-cli ports <protocol>` on v2.25.8.
    private static let fallbackPorts: [String: [Int]] = [
        "wireguard": [443, 80, 53, 123, 1194, 65142],
        "ikev2": [500],
        "udp": [443, 80, 53, 123, 1194, 54783],
        "tcp": [443, 587, 21, 22, 80, 123, 143, 3306, 8080, 54783, 1194],
        "stealth": [443, 587, 21, 22, 80, 123, 143, 3306, 8080, 54783, 8443],
        "wstunnel": [443],
    ]

    private static let protocolOrder = ["wireguard", "ikev2", "udp", "tcp", "stealth", "wstunnel"]

    private static let protocolNotes: [String: String] = [
        "wireguard": "Fastest, least overhead — UDP-based tunnel.",
        "ikev2": "Fixed on UDP port 500.",
        "udp": "OpenVPN over UDP. Quick when UDP is not throttled.",
        "tcp": "OpenVPN over TCP. Slower, but carries over restrictive firewalls.",
        "stealth": "Obfuscated TLS/TCP encapsulation built for active filtering.",
        "wstunnel": "Wraps OpenVPN inside a WebSocket on TCP 443.",
    ]

    private static func transport(for proto: String) -> RouteTransport {
        switch proto.lowercased() {
        case "wireguard", "udp", "amneziawg": return .udp
        case "ikev2": return .ikev2
        case "tcp": return .tcp
        case "stealth": return .tls
        case "wstunnel": return .websocket
        default: return .unknown
        }
    }

    private static let bundleIDs = [
        "com.windscribe.client",
        "com.windscribe.gui.macos",
        "com.aaa.windscribe.gui",
    ]

    // MARK: - Locating the client

    static func appURL() -> URL? {
        VPNClientLocator.findApp(bundleIDs: bundleIDs, appNames: ["Windscribe"])
    }

    static func resolveCLI(
        trustedAppRoots: [String] = VPNClientLocator.defaultTrustedAppRoots,
        useWorkspaceLookup: Bool = true,
        defaults: UserDefaults = .standard,
        trustVerifier: any CodeTrustVerifying = AppleSecurityCodeTrustVerifier()
    ) -> VPNClientLocator.CLIResolutionResult {
        VPNClientLocator.resolveValidatedCLI(
            provider: .windscribe,
            policy: .windscribe,
            appNames: ["Windscribe"],
            trustedAppRoots: trustedAppRoots,
            useWorkspaceLookup: useWorkspaceLookup,
            defaults: defaults,
            trustVerifier: trustVerifier
        )
    }

    static func cliPath() -> String? {
        resolveCLI().cliPath
    }

    private func requireCLI() throws -> String {
        let resolved = Self.resolveCLI()
        guard let path = resolved.cliPath else {
            throw ProcessError.launchFailed(
                resolved.detail ?? "windscribe-cli not found. Install or reopen the Windscribe client for macOS."
            )
        }
        return path
    }

    private func run(_ args: [String], timeout: Double = 20) async throws -> String {
        let output = try await ProcessRunner.run(requireCLI(), args, timeout: timeout)
        if output.timedOut {
            throw ProcessError.timedOut(timeout)
        }
        return CLIOutput.stripLogLines(output.stdout + "\n" + output.stderr)
    }

    // MARK: - Status

    func probeStatus() async -> ProviderStatus {
        let resolved = Self.resolveCLI()
        let bundle = resolved.bundlePath.map { URL(fileURLWithPath: $0) } ?? Self.appURL()
        let version = resolved.appVersion ?? VPNClientLocator.appVersion(at: bundle)
        guard let path = resolved.cliPath else {
            if let bundle {
                return ProviderStatus(
                    cliPath: nil, installed: true, loggedIn: false,
                    detail: resolved.detail ?? "Windscribe app detected, but windscribe-cli was not found inside it.",
                    advisory: resolved.state == .untrustedPathRejected
                        ? "Saved Windscribe CLI path failed trust validation. Reinstall Windscribe into /Applications."
                        : "Open Windscribe once or reinstall if a recent update moved windscribe-cli.",
                    appVersion: version, appPath: bundle.path,
                    cliState: resolved.state
                )
            }
            return ProviderStatus(
                cliPath: nil, installed: false, loggedIn: false,
                detail: resolved.detail ?? "Client not found",
                advisory: resolved.state == .untrustedPathRejected ? resolved.detail : nil,
                cliState: resolved.state
            )
        }

        let text: String
        do {
            text = try await run(["status"], timeout: 15)
        } catch {
            return ProviderStatus(
                cliPath: path, installed: true, loggedIn: false,
                detail: "Installed, but the Windscribe app is not responding.",
                advisory: "Open the Windscribe app and sign in, then press Refresh.",
                appVersion: version, appPath: bundle?.path,
                cliState: resolved.state
            )
        }

        return Self.parseStatusText(text, cliPath: path, appVersion: version, appPath: bundle?.path, cliState: resolved.state)
    }

    static func parseStatusText(
        _ rawText: String,
        cliPath: String?,
        appVersion: String? = nil,
        appPath: String? = nil,
        cliState: CLIResolutionState = .verified
    ) -> ProviderStatus {
        let text = CLIOutput.stripLogLines(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return ProviderStatus(
                cliPath: cliPath, installed: true, loggedIn: false,
                detail: "Windscribe CLI returned empty status output.",
                advisory: "Open Windscribe and verify it is updated and signed in.",
                appVersion: appVersion, appPath: appPath,
                cliState: .incompatible
            )
        }

        let fields = CLIOutput.keyValuePairs(text)
        let login = fields["login"] ?? fields["login state"] ?? fields["account"] ?? fields["auth"] ?? ""
        let connect = fields["connection"] ?? fields["connect state"] ?? fields["status"] ?? fields["state"] ?? ""
        let internet = fields["internet"] ?? fields["internet connectivity"] ?? fields["network"] ?? ""
        let rawIP = fields["ip"] ?? fields["public ip"] ?? fields["vpn ip"] ?? fields["external ip"]
        let ip = CLIOutput.extractIPv4(rawIP)

        let loweredText = text.lowercased()
        let recognizedSchema = !login.isEmpty || !connect.isEmpty
            || loweredText.contains("logged in") || loweredText.contains("not logged in")
            || loweredText.contains("connected") || loweredText.contains("disconnected")
        guard recognizedSchema else {
            return ProviderStatus(
                cliPath: cliPath, installed: true, loggedIn: false,
                detail: "Unrecognized Windscribe CLI output (client update may have changed output format).",
                advisory: "Windscribe CLI returned an unexpected format. Press Refresh or update RouteSweep.",
                appVersion: appVersion, appPath: appPath,
                cliState: .incompatible
            )
        }

        let effectiveConnect = connect.isEmpty ? "Disconnected" : connect
        let loweredLogin = login.lowercased()
        let isLoggingIn = loweredLogin.contains("logging in")
        let isLoggedIn = !isLoggingIn && (
            loweredLogin.contains("logged in")
            || loweredLogin.contains("signed in")
            || loweredLogin == "true"
            || (loweredText.contains("logged in") && !loweredText.contains("not logged in"))
        )

        var detailParts: [String] = [isLoggingIn ? "Signing in" : effectiveConnect]
        if !internet.isEmpty && internet.lowercased() != "available" {
            detailParts.append("Internet: \(internet)")
        }

        let advisory: String? = isLoggedIn
            ? nil
            : (isLoggingIn
               ? "Windscribe is still signing in. Finish signing in inside the Windscribe app, then refresh."
               : "Sign in inside the Windscribe app to sweep live Windscribe tunnels.")

        return ProviderStatus(
            cliPath: cliPath,
            installed: true,
            loggedIn: isLoggedIn,
            detail: detailParts.joined(separator: " · "),
            tunnel: TunnelState.parse(effectiveConnect),
            publicIP: ip,
            advisory: advisory,
            appVersion: appVersion,
            appPath: appPath,
            cliState: cliState
        )
    }

    func tunnelState() async -> TunnelState {
        guard let text = try? await run(["status"], timeout: 15) else { return .unknown }
        let fields = CLIOutput.keyValuePairs(text)
        let connect = fields["connection"] ?? fields["connect state"] ?? fields["status"] ?? fields["state"] ?? ""
        return TunnelState.parse(connect)
    }

    func publicIP() async -> String? {
        guard let text = try? await run(["status"], timeout: 15) else { return nil }
        let fields = CLIOutput.keyValuePairs(text)
        let rawIP = fields["ip"] ?? fields["public ip"] ?? fields["vpn ip"] ?? fields["external ip"]
        return CLIOutput.extractIPv4(rawIP)
    }

    // MARK: - Protocols

    func protocolOptions() async -> [ProtocolOption] {
        let available = Self.cliPath() != nil
        let help = available ? try? await run(["ports", "--help"], timeout: 8) : nil
        return await Self.discoverProtocols(available: available, help: help) { proto in
            guard let cli = Self.cliPath(),
                  let out = try? await ProcessRunner.run(cli, ["ports", proto], timeout: 10),
                  !out.timedOut, !out.cancelled, out.exitCode == 0 else { return nil }
            return out.stdout
        }
    }

    /// The signed client is a transport; each protocol still needs its own evidence.
    static func discoverProtocols(available: Bool, help: String?,
                                  readPorts: (String) async -> String?) async -> [ProtocolOption] {
        var order = Self.protocolOrder
        if let help {
            for raw in help.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces).lowercased()
                guard line.hasPrefix("protocol ") else { continue }
                let tail = String(line.dropFirst("protocol ".count)).trimmingCharacters(in: .whitespaces)
                let tokens = tail.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                // A prose sentence in help output is not a list of protocol names.
                guard !tokens.isEmpty, tokens.allSatisfy({ token in
                    (1...40).contains(token.count) && token.utf8.allSatisfy { byte in
                        (97...122).contains(byte) || (48...57).contains(byte) || byte == 45 || byte == 95
                    } && token.first?.isLetter == true
                }) else { continue }
                for token in tokens where order.count < 32 && !order.contains(token) {
                    order.append(token)
                }
            }
        }

        var options: [ProtocolOption] = []
        for proto in order {
            guard !Task.isCancelled else { break }
            let raw = available ? await readPorts(proto) : nil
            let live = raw.map(CLIOutput.parsePortList) ?? []
            let verified = !live.isEmpty
            guard verified || Self.protocolOrder.contains(proto) else { continue }
            // Reference ports describe known modes only; never use them as live success evidence.
            let ports = verified ? live : (Self.fallbackPorts[proto] ?? [])
            options.append(ProtocolOption(
                id: proto,
                title: Self.prettyName(proto),
                note: verified
                    ? (Self.protocolNotes[proto] ?? "Reported by your installed Windscribe client.")
                    : "Ports not confirmed by the installed client. This protocol will not be tested.",
                ports: ports,
                transport: Self.transport(for: proto),
                availability: verified ? .liveTunnel : .unavailable,
                defaultPort: verified ? ports.first : nil
            ))
        }
        return options
    }

    private static func prettyName(_ proto: String) -> String {
        switch proto {
        case "wireguard": return "WireGuard"
        case "ikev2": return "IKEv2"
        case "udp": return "UDP"
        case "tcp": return "TCP"
        case "stealth": return "Stealth"
        case "wstunnel": return "WStunnel"
        case "amneziawg": return "AmneziaWG"
        default: return proto.capitalized
        }
    }

    // MARK: - Locations

    func loadLocations() async -> [VPNLocation] {
        await loadCatalog().locations
    }

    /// Priority:
    /// 1. Live `windscribe-cli locations` (exact POPs active on the installed client), enriched with
    ///    ISO country codes, continents, and premium flags from cached/bundled `locations.json`.
    /// 2. User-refreshed `WebsiteStatus` JSON cache.
    /// 3. Bundled `locations.json` snapshot fallback.
    func loadCatalog() async -> CatalogLoadResult {
        let metadataSource: [VPNLocation] = {
            if FileManager.default.fileExists(atPath: AppPaths.cachedLocations.path) {
                let cached = Self.parseLocations(at: AppPaths.cachedLocations)
                if !cached.isEmpty { return cached }
            }
            if let file = AppPaths.bundledLocations {
                return Self.parseLocations(at: file)
            }
            return []
        }()

        if let cliLocs = await Self.loadLocationsFromCLI(enrichment: metadataSource), !cliLocs.isEmpty {
            return CatalogLoadResult(locations: cliLocs, metadata: Self.buildMetadata(for: cliLocs, source: .liveCLI))
        }
        let cliAvailable = Self.cliPath() != nil
        let cacheDegraded: String? = cliAvailable
            ? "Live CLI list unavailable — using cached list"
            : "Windscribe CLI unavailable — using cached list"
        if FileManager.default.fileExists(atPath: AppPaths.cachedLocations.path) {
            let locs = Self.parseLocations(at: AppPaths.cachedLocations)
            if !locs.isEmpty {
                return CatalogLoadResult(
                    locations: locs,
                    metadata: Self.buildMetadata(for: locs, source: .refreshedCache, note: cacheDegraded, degradedReason: cacheDegraded)
                )
            }
        }
        if let file = AppPaths.bundledLocations {
            let locs = Self.parseLocations(at: file)
            if !locs.isEmpty {
                return CatalogLoadResult(
                    locations: locs,
                    metadata: Self.buildMetadata(
                        for: locs,
                        source: .bundledSnapshot,
                        note: cliAvailable ? "Live CLI list unavailable — using bundled snapshot" : "Bundled snapshot (Windscribe CLI not found)"
                    )
                )
            }
        }
        return CatalogLoadResult(locations: [], metadata: .empty)
    }

    static func normalizeCountry(_ rawCountry: String, existingCode: String = "") -> (name: String, code: String) {
        let trimmed = rawCountry.trimmingCharacters(in: .whitespacesAndNewlines)
        let upperCode = existingCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if trimmed == "US" || trimmed.hasPrefix("US ") {
            return ("United States", "US")
        }
        if trimmed == "Canada" || trimmed.hasPrefix("Canada ") {
            return ("Canada", "CA")
        }
        if trimmed == "UK" || trimmed == "United Kingdom" {
            return ("United Kingdom", "GB")
        }
        if trimmed == "Czechia" || trimmed == "Czech Republic" {
            return ("Czech Republic", upperCode.isEmpty ? "CZ" : upperCode)
        }
        if trimmed == "Türkiye" || trimmed == "Turkey" {
            return ("Turkey", "TR")
        }
        if trimmed == "Fake Antarctica" {
            return ("Fake Antarctica", "")
        }
        if !upperCode.isEmpty {
            return (trimmed, upperCode)
        }
        return (trimmed, Self.isoCode(forCountryName: trimmed) ?? "")
    }

    private static let countryNameToISO: [String: String] = {
        var map: [String: String] = [
            "united states": "US",
            "usa": "US",
            "united kingdom": "GB",
            "uk": "GB",
            "turkey": "TR",
            "türkiye": "TR",
            "czech republic": "CZ",
            "czechia": "CZ",
            "south korea": "KR",
            "bosnia": "BA",
            "bosnia and herzegovina": "BA",
            "north macedonia": "MK",
            "macedonia": "MK",
            "moldova": "MD",
            "russia": "RU",
            "vietnam": "VN",
            "taiwan": "TW",
            "hong kong": "HK",
            "united arab emirates": "AE",
            "uae": "AE",
            "south africa": "ZA",
            "new zealand": "NZ",
        ]
        let en = Locale(identifier: "en_US")
        for region in Locale.Region.isoRegions {
            let code = region.identifier
            guard code.count == 2, let name = en.localizedString(forRegionCode: code) else { continue }
            map[name.lowercased()] = code
        }
        return map
    }()

    static func isoCode(forCountryName name: String) -> String? {
        countryNameToISO[name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    static func loadLocationsFromCLI(enrichment: [VPNLocation] = []) async -> [VPNLocation]? {
        guard let cli = cliPath(),
              let output = try? await ProcessRunner.run(cli, ["locations"], timeout: 12),
              !output.timedOut, !output.cancelled, output.exitCode == 0 else {
            return nil
        }
        let parsed = parseLocationsFromCLIText(output.stdout, enrichment: enrichment)
        return parsed.isEmpty ? nil : parsed
    }

    static func parseLocationsFromCLIText(_ rawText: String, enrichment: [VPNLocation] = []) -> [VPNLocation] {
        var metaByCountry: [String: (code: String, continent: String)] = [:]
        var metaByNode: [String: VPNLocation] = [:]
        for loc in enrichment {
            if metaByCountry[loc.country] == nil {
                metaByCountry[loc.country] = (loc.countryCode, loc.continent)
            }
            let key = "\(loc.country.lowercased())|\(loc.city.lowercased())|\(loc.node.lowercased())"
            metaByNode[key] = loc
        }

        let cleaned = CLIOutput.stripLogLines(rawText)
        var rawList: [VPNLocation] = []
        for raw in cleaned.split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let low = line.lowercased()
            let rejectedPrefixes = [
                "best location", "error", "usage", "warning", "failed",
                "unable", "cannot", "not logged in", "please ", "daemon", "invalid",
            ]
            if rejectedPrefixes.contains(where: { low.hasPrefix($0) }) {
                continue
            }
            if let paren = line.range(of: #"\s*\([^)]*\)\s*$"#, options: .regularExpression) {
                line = String(line[..<paren.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            let parts = line.components(separatedBy: " - ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard parts.count >= 2 else { continue }
            // Reject timestamped log/error lines such as "2026-12-22 - connection failed"
            guard let firstScalar = parts[0].unicodeScalars.first, CharacterSet.letters.contains(firstScalar),
                  !parts[0].contains(":") else {
                continue
            }

            let norm = normalizeCountry(parts[0])
            let city = parts[1]
            let node = parts.count >= 3 ? parts.dropFirst(2).joined(separator: " - ") : ""
            let enriched = metaByNode["\(norm.name.lowercased())|\(city.lowercased())|\(node.lowercased())"]
            let countryMeta = metaByCountry[norm.name]
            let code = !norm.code.isEmpty ? norm.code : (enriched?.countryCode ?? countryMeta?.code ?? "")
            let continent = enriched?.continent ?? countryMeta?.continent ?? ""
            let isPremium = low.hasSuffix("(pro)") || (enriched?.isPremium ?? false)
            let serverType = norm.name == "Fake Antarctica" ? "virtual" : "standard"
            let id = "\(code.isEmpty ? norm.name : code)|\(city)|\(node)"

            rawList.append(VPNLocation(
                id: id,
                city: city,
                node: node,
                country: norm.name,
                countryCode: code,
                continent: continent,
                isPremium: isPremium,
                connectIdentifier: node.isEmpty ? city : node,
                serverType: serverType
            ))
        }
        return VPNLocation.normalizeCatalog(rawList)
    }

    static func parseLocations(at url: URL) -> [VPNLocation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return parseLocations(data: data)
    }

    static func parseLocations(data: Data) -> [VPNLocation] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataBlock = root["data"] as? [String: Any],
              let locations = dataBlock["locations"] as? [String: Any]
        else { return [] }

        var rawList: [VPNLocation] = []
        for (_, entry) in locations {
            guard let entry = entry as? [String: Any] else { continue }
            let rawCountry = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown"
            let continent = (entry["continent"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawCode = (entry["country_code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let norm = normalizeCountry(rawCountry, existingCode: rawCode)

            for pop in (entry["pops"] as? [[String: Any]]) ?? [] {
                if let status = pop["status"] as? Int, status != 1 { continue }
                let raw = (pop["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !raw.isEmpty else { continue }

                let city: String
                let node: String
                if let sep = raw.range(of: " - ") {
                    city = String(raw[raw.startIndex..<sep.lowerBound]).trimmingCharacters(in: .whitespaces)
                    node = String(raw[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
                } else {
                    city = raw
                    node = ""
                }

                let serverType = norm.name == "Fake Antarctica" ? "virtual" : "standard"
                let id = "\(norm.code.isEmpty ? norm.name : norm.code)|\(city)|\(node)"
                rawList.append(VPNLocation(
                    id: id,
                    city: city,
                    node: node,
                    country: norm.name,
                    countryCode: norm.code,
                    continent: continent,
                    isPremium: (pop["is_premium"] as? Int ?? 0) == 1,
                    connectIdentifier: node.isEmpty ? city : node,
                    serverType: serverType
                ))
            }
        }

        return VPNLocation.normalizeCatalog(rawList)
    }

    static func refreshLocations() async throws -> Int {
        guard let curl = ProcessRunner.which("/usr/bin/curl") ?? ProcessRunner.which("curl") else {
            throw ProcessError.launchFailed("curl is unavailable.")
        }
        let output = try await ProcessRunner.run(
            curl,
            ["-sS", "--max-time", "30", "--compressed",
             "-A", "RouteSweep/1.0", "https://api.windscribe.com/WebsiteStatus"],
            timeout: 36
        )
        guard !output.timedOut else { throw ProcessError.timedOut(30) }

        guard let data = output.stdout.data(using: .utf8) else {
            throw ProcessError.launchFailed("Empty response from Windscribe.")
        }
        let parsed = parseLocations(data: data)
        guard !parsed.isEmpty else {
            throw ProcessError.launchFailed(
                "The endpoint did not return a server list — the network may be redirecting it."
            )
        }

        try data.write(to: AppPaths.cachedLocations, options: .atomic)
        return parsed.count
    }

    // MARK: - Connecting

    func beginConnect(_ target: RouteTarget) async throws {
        let route = target.port.map { "\(target.proto):\($0)" } ?? target.proto
        var text = try await run(["connect", "-n", target.identifier, route], timeout: 25)
        let lowered = text.lowercased()
        if lowered.contains("unknown flag") || lowered.contains("unrecognized") || lowered.contains("usage:") {
            text = try await run(["connect", target.identifier, route], timeout: 25)
        }
        if let failure = Self.failureMessage(in: text) {
            throw ProcessError.launchFailed(failure)
        }
    }

    func disconnect() async {
        _ = try? await run(["disconnect"], timeout: 25)
    }

    static func failureMessage(in text: String) -> String? {
        let lowered = text.lowercased()
        let markers = [
            "unable to connect", "not logged in", "no such", "invalid",
            "does not exist", "failed to connect", "cannot connect",
        ]
        guard markers.contains(where: lowered.contains) else { return nil }
        return text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && $0.count < 200 }
    }
}
