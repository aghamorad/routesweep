import Foundation

struct ExpressVPNProvider: VPNProvider {

    let kind: ProviderKind = .expressvpn
    let displayName = "ExpressVPN"

    /// `auto` is deliberately absent because it picks a protocol dynamically per network.
    private static let protocolSpecs: [(
        id: String,
        title: String,
        note: String,
        transport: RouteTransport
    )] = [
        ("lightwayudp", "Lightway UDP",
         "ExpressVPN's own protocol over UDP. Fastest default when UDP is open.", .udp),
        ("lightwaytcp", "Lightway TCP",
         "Lightway carried over TCP — slower, but survives UDP filtering.", .tcp),
        ("openvpnudp", "OpenVPN UDP",
         "OpenVPN over UDP. Widely supported.", .udp),
        ("openvpntcp", "OpenVPN TCP",
         "OpenVPN over TCP 443. Fallback when a network only lets HTTPS out.", .tcp),
        ("wireguard", "WireGuard",
         "Lean UDP-based tunnel.", .udp),
    ]

    private static let bundleIDs = [
        "com.express.vpn",
        "com.expressvpn.ExpressVPN",
    ]

    // MARK: - Locating the client

    static func appURL() -> URL? {
        VPNClientLocator.findApp(bundleIDs: bundleIDs, appNames: ["ExpressVPN"])
    }

    static func resolveCLI(
        trustedAppRoots: [String] = VPNClientLocator.defaultTrustedAppRoots,
        useWorkspaceLookup: Bool = true,
        defaults: UserDefaults = .standard,
        trustVerifier: any CodeTrustVerifying = AppleSecurityCodeTrustVerifier()
    ) -> VPNClientLocator.CLIResolutionResult {
        VPNClientLocator.resolveValidatedCLI(
            provider: .expressvpn,
            policy: .expressvpn,
            appNames: ["ExpressVPN"],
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
                resolved.detail ?? "expressvpnctl not found. Install or reopen the ExpressVPN client for macOS."
            )
        }
        return path
    }

    private func run(_ args: [String], timeout: Double = 30) async throws -> String {
        let output = try await ProcessRunner.run(requireCLI(), args, timeout: timeout)
        if output.timedOut {
            throw ProcessError.timedOut(timeout)
        }
        let text = CLIOutput.stripANSI(output.stdout + "\n" + output.stderr)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard output.exitCode == 0 else {
            let first = text.split(separator: "\n").first.map(String.init) ?? ""
            throw ProcessError.launchFailed(first.isEmpty ? "ExpressVPN could not complete the command." : first)
        }
        let lowered = text.lowercased()
        if lowered.contains("gui client must be running")
            || lowered.contains("daemon is inactive")
            || lowered.contains("not running") {
            throw ProcessError.launchFailed(Self.daemonAdvisory)
        }
        return text
    }

    static let daemonAdvisory =
        "The ExpressVPN background service is not running. Open the ExpressVPN app, "
        + "or switch on background mode so the tunnel can be driven while the app is closed."

    // MARK: - Status

    func probeStatus() async -> ProviderStatus {
        let resolved = Self.resolveCLI()
        let bundle = resolved.bundlePath.map { URL(fileURLWithPath: $0) } ?? Self.appURL()
        let version = resolved.appVersion ?? VPNClientLocator.appVersion(at: bundle)
        guard let path = resolved.cliPath else {
            if let bundle {
                return ProviderStatus(
                    cliPath: nil, installed: true, loggedIn: false,
                    detail: resolved.detail ?? "ExpressVPN app detected, but expressvpnctl was not found.",
                    advisory: resolved.state == .untrustedPathRejected
                        ? "Saved ExpressVPN CLI path failed trust validation. Reinstall ExpressVPN into /Applications."
                        : "Open ExpressVPN once or update to the latest macOS release.",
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
                detail: "Installed, but the background service is not answering.",
                advisory: Self.daemonAdvisory,
                appVersion: version, appPath: bundle?.path,
                cliState: resolved.state
            )
        }

        let protoFallback = try? await run(["get", "protocol"], timeout: 10)
        let vpnIPRaw = try? await run(["get", "vpnip"], timeout: 8)
        return Self.parseStatusText(
            text,
            cliPath: path,
            protoFallback: protoFallback,
            vpnIPRaw: vpnIPRaw,
            appVersion: version,
            appPath: bundle?.path,
            cliState: resolved.state
        )
    }

    static func parseStatusText(
        _ rawText: String,
        cliPath: String?,
        protoFallback: String? = nil,
        vpnIPRaw: String? = nil,
        appVersion: String? = nil,
        appPath: String? = nil,
        cliState: CLIResolutionState = .verified
    ) -> ProviderStatus {
        let text = CLIOutput.stripANSI(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return ProviderStatus(
                cliPath: cliPath, installed: true, loggedIn: false,
                detail: "ExpressVPN CLI returned empty status output.",
                advisory: "Open ExpressVPN and verify its background service is active.",
                appVersion: appVersion, appPath: appPath,
                cliState: .incompatible
            )
        }

        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let firstLine = lines.first { !$0.isEmpty } ?? ""
        let fields = CLIOutput.keyValuePairs(text)

        var location = fields["location"] ?? fields["region"]
        if location == nil, firstLine.lowercased().hasPrefix("connected to ") {
            let slug = String(firstLine.dropFirst("connected to ".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !slug.isEmpty { location = slug }
        }

        let lowered = text.lowercased()
        let notActivated = lowered.contains("not activated") || lowered.contains("not logged in") || lowered.contains("sign in")
        let isNotConnected = firstLine.lowercased().contains("not connected")
        let tunnel: TunnelState = isNotConnected ? .disconnected : TunnelState.parse(firstLine)

        guard tunnel != .unknown || !fields.isEmpty || notActivated else {
            return ProviderStatus(
                cliPath: cliPath, installed: true, loggedIn: false,
                detail: "Unrecognized ExpressVPN CLI output (client update may have changed output format).",
                advisory: "ExpressVPN CLI returned an unexpected format. Press Refresh or update RouteSweep.",
                appVersion: appVersion, appPath: appPath,
                cliState: .incompatible
            )
        }

        let stateLabel: String
        switch tunnel {
        case .connected: stateLabel = "Connected"
        case .disconnected: stateLabel = "Disconnected"
        case .connecting: stateLabel = "Connecting"
        case .disconnecting: stateLabel = "Disconnecting"
        case .unknown: stateLabel = firstLine
        }

        let statusProto = fields["protocol in use"] ?? fields["protocol"]
        let rawProto = (statusProto?.isEmpty == false ? statusProto : protoFallback) ?? ""
        let vpnIP = CLIOutput.extractIPv4(vpnIPRaw)

        return ProviderStatus(
            cliPath: cliPath,
            installed: true,
            loggedIn: !notActivated,
            detail: [stateLabel, location, rawProto.isEmpty ? nil : rawProto.lowercased()]
                .compactMap { $0 }
                .joined(separator: " · "),
            tunnel: tunnel,
            publicIP: vpnIP,
            advisory: notActivated ? "Sign in inside the ExpressVPN app, then press Refresh." : nil,
            appVersion: appVersion,
            appPath: appPath,
            cliState: cliState
        )
    }

    func tunnelState() async -> TunnelState {
        if let text = try? await run(["get", "connectionstate"], timeout: 12) {
            return TunnelState.parse(text)
        }
        if let text = try? await run(["status"], timeout: 12),
           let first = text.split(separator: "\n").first {
            return TunnelState.parse(String(first))
        }
        return .unknown
    }

    func publicIP() async -> String? {
        guard let text = try? await run(["get", "vpnip"], timeout: 12) else { return nil }
        return CLIOutput.extractIPv4(text)
    }

    // MARK: - Protocols

    func protocolOptions() async -> [ProtocolOption] {
        let available = Self.cliPath() != nil
        let availability: ProtocolAvailability = available ? .liveTunnel : .unavailable
        var list = Self.protocolSpecs.map {
            ProtocolOption(
                id: $0.id,
                title: $0.title,
                note: $0.note,
                ports: [],
                transport: $0.transport,
                availability: availability
            )
        }
        if available, let help = try? await run(["--help"], timeout: 8) {
            var captureNext = false
            for raw in help.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces).lowercased()
                if line.hasPrefix("- protocol ") {
                    captureNext = true
                    continue
                }
                if captureNext {
                    captureNext = false
                    if line.hasPrefix("values:") {
                        let vals = line.dropFirst("values:".count)
                            .split(whereSeparator: { $0 == "," || $0.isWhitespace })
                            .map(String.init)
                            .filter { !$0.isEmpty && $0 != "auto" && $0.allSatisfy({ $0.isLetter || $0.isNumber }) }
                        for v in vals where !list.contains(where: { $0.id == v }) {
                            let trans: RouteTransport = v.contains("tcp") ? .tcp : (v.contains("udp") || v.contains("wg") ? .udp : .unknown)
                            list.append(ProtocolOption(
                                id: v,
                                title: v == "amneziawg" ? "AmneziaWG" : v.capitalized,
                                note: "Protocol reported by your installed ExpressVPN client.",
                                ports: [],
                                transport: trans,
                                availability: availability
                            ))
                        }
                    }
                }
            }
        }
        return list
    }

    // MARK: - Locations

    func loadLocations() async -> [VPNLocation] {
        await loadCatalog().locations
    }

    func loadCatalog() async -> CatalogLoadResult {
        if let live = try? await run(["get", "regions"], timeout: 20), !live.isEmpty {
            let parsed = Self.parseRegions(live)
            if !parsed.isEmpty {
                try? live.write(to: AppPaths.cachedExpressRegions, atomically: true, encoding: .utf8)
                return CatalogLoadResult(locations: parsed, metadata: Self.buildMetadata(for: parsed, source: .liveCLI))
            }
        }
        if let cached = try? String(contentsOf: AppPaths.cachedExpressRegions, encoding: .utf8), !cached.isEmpty {
            let parsed = Self.parseRegions(cached)
            if !parsed.isEmpty {
                let staleNote = "Cached from last ExpressVPN CLI sync (live list unavailable)"
                return CatalogLoadResult(
                    locations: parsed,
                    metadata: Self.buildMetadata(for: parsed, source: .refreshedCache, note: staleNote, degradedReason: staleNote)
                )
            }
        }
        return CatalogLoadResult(
            locations: [],
            metadata: CatalogMetadata(
                source: .unavailable,
                loadedAt: Date(),
                totalServers: 0,
                standardServers: 0,
                staticServers: 0,
                cityCount: 0,
                countryCount: 0,
                note: "Open ExpressVPN so expressvpnctl can export its live region list.",
                state: .failed("ExpressVPN catalog unavailable — open ExpressVPN so expressvpnctl can export regions.")
            )
        )
    }

    static func parseRegions(_ rawText: String) -> [VPNLocation] {
        var seen = Set<String>()
        var out: [VPNLocation] = []
        for raw in rawText.split(separator: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            // ExpressVPN region lines are single lowercase slug tokens (e.g. "germany-frankfurt-1", "usa-st.-louis", "india-(via-uk)").
            // Reject multi-word error/usage prose lines so daemon errors never become fake servers.
            let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
            guard tokens.count == 1 else { continue }
            let slug = String(tokens[0])
            let lowered = slug.lowercased()
            guard !slug.isEmpty,
                  lowered != "smart",
                  !slug.contains(":"),
                  let first = lowered.first, first.isLetter && first.isASCII,
                  lowered.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" || $0 == "." || $0 == "(" || $0 == ")" }),
                  seen.insert(lowered).inserted else { continue }
            out.append(Self.describe(region: slug))
        }
        return VPNLocation.normalizeCatalog(out)
    }

    /// Parses ExpressVPN region slugs cleanly, preserving the exact CLI slug in
    /// `id` and `connectIdentifier`, separating city from numbered node suffixes,
    /// and never producing empty city strings.
    static func describe(region: String) -> VPNLocation {
        let original = region.trimmingCharacters(in: .whitespacesAndNewlines)
        var slug = original.lowercased()
        var suffix = ""

        if slug.hasPrefix("gaming-") {
            let label = prettyPlace(slug)
            return VPNLocation(
                id: original,
                city: label,
                node: original,
                country: "Special Regions",
                countryCode: "",
                continent: "",
                isPremium: false,
                connectIdentifier: original,
                serverType: "special"
            )
        }

        if let dash = slug.lastIndex(of: "-") {
            let tail = slug[slug.index(after: dash)...]
            if !tail.isEmpty, tail.allSatisfy({ $0.isNumber }) {
                suffix = String(tail)
                slug = String(slug[slug.startIndex..<dash])
            }
        }

        if let match = longestCountryMatch(in: slug) {
            let rest = String(slug.dropFirst(match.slug.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let isVirtual = rest.contains("(via-") || rest.contains("via-")
            let cityName: String
            if rest.isEmpty {
                // Country-level region (e.g., "armenia", "sweden-2")
                cityName = match.name
            } else {
                cityName = prettyPlace(rest)
            }
            let nodeLabel: String = {
                if !suffix.isEmpty {
                    return "\(cityName) #\(suffix) (\(original))"
                }
                return original
            }()

            return VPNLocation(
                id: original,
                city: cityName,
                node: nodeLabel,
                country: match.name,
                countryCode: match.code,
                continent: "",
                isPremium: false,
                connectIdentifier: original,
                serverType: isVirtual ? "virtual" : "standard"
            )
        }

        let parts = slug.split(separator: "-").map(String.init)
        let country = prettyPlace(parts.first ?? slug)
        let restCity = prettyPlace(parts.dropFirst().joined(separator: " "))
        return VPNLocation(
            id: original,
            city: restCity.isEmpty ? country : restCity,
            node: original,
            country: country,
            countryCode: "",
            continent: "",
            isPremium: false,
            connectIdentifier: original,
            serverType: "standard"
        )
    }

    private struct CountryMatch {
        let slug: String
        let name: String
        let code: String
    }

    private static let countryIndex: [CountryMatch] = {
        var out: [CountryMatch] = []
        var seenSlugs = Set<String>()
        let english = Locale(identifier: "en_US")

        func add(_ slug: String, _ name: String, _ code: String) {
            guard !slug.isEmpty, seenSlugs.insert(slug).inserted else { return }
            out.append(CountryMatch(slug: slug, name: name, code: code))
        }

        // ExpressVPN spellings that differ from macOS Foundation's ICU names
        // (e.g. Foundation returns "Türkiye", "Czechia", "Bosnia & Herzegovina", "Macao", "St. Lucia", "Myanmar (Burma)").
        let aliases: [(slug: String, name: String, code: String)] = [
            ("usa", "United States", "US"),
            ("united-states", "United States", "US"),
            ("uk", "United Kingdom", "GB"),
            ("united-kingdom", "United Kingdom", "GB"),
            ("turkey", "Turkey", "TR"),
            ("turkiye", "Turkey", "TR"),
            ("czech-republic", "Czech Republic", "CZ"),
            ("czechia", "Czech Republic", "CZ"),
            ("bosnia-and-herzegovina", "Bosnia and Herzegovina", "BA"),
            ("trinidad-and-tobago", "Trinidad and Tobago", "TT"),
            ("saint-lucia", "Saint Lucia", "LC"),
            ("st-lucia", "Saint Lucia", "LC"),
            ("china", "China", "CN"),
            ("macau", "Macau", "MO"),
            ("macao", "Macau", "MO"),
            ("myanmar", "Myanmar", "MM"),
            ("south-korea", "South Korea", "KR"),
            ("north-macedonia", "North Macedonia", "MK"),
            ("isle-of-man", "Isle of Man", "IM"),
            ("hong-kong", "Hong Kong", "HK"),
            ("united-arab-emirates", "United Arab Emirates", "AE"),
            ("russia", "Russia", "RU"),
            ("vietnam", "Vietnam", "VN"),
            ("taiwan", "Taiwan", "TW"),
            ("moldova", "Moldova", "MD"),
            ("bolivia", "Bolivia", "BO"),
            ("venezuela", "Venezuela", "VE"),
            ("tanzania", "Tanzania", "TZ"),
            ("syria", "Syria", "SY"),
            ("iran", "Iran", "IR"),
            ("laos", "Laos", "LA"),
            ("brunei", "Brunei", "BN"),
        ]
        for a in aliases {
            add(a.slug, a.name, a.code)
        }

        for region in Locale.Region.isoRegions {
            let code = region.identifier
            guard code.count == 2,
                  let name = english.localizedString(forRegionCode: code),
                  !name.isEmpty
            else { continue }
            let cleanName = name.replacingOccurrences(of: " & ", with: " and ")
            add(slugify(name), cleanName, code)
            add(slugify(cleanName), cleanName, code)
        }

        return out.sorted { $0.slug.count > $1.slug.count }
    }()

    private static func longestCountryMatch(in slug: String) -> CountryMatch? {
        for candidate in countryIndex {
            if slug == candidate.slug { return candidate }
            if slug.hasPrefix(candidate.slug + "-") { return candidate }
        }
        return nil
    }

    private static func slugify(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: " & ", with: "-and-")
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: ",", with: "")
    }

    private static func prettyPlace(_ slug: String) -> String {
        guard !slug.isEmpty else { return "" }
        let cleaned = slug.replacingOccurrences(of: "-", with: " ")
        return cleaned.split(separator: " ")
            .map { token -> String in
                let s = String(token)
                let low = s.lowercased()
                if low == "uk" || low == "uk)" { return s.uppercased() }
                if low == "dc" || low == "us" { return s.uppercased() }
                if low == "(via" { return "(via" }
                if s.hasPrefix("(") && s.count > 1 {
                    return "(" + s.dropFirst().prefix(1).uppercased() + s.dropFirst(2)
                }
                return s.prefix(1).uppercased() + s.dropFirst()
            }
            .joined(separator: " ")
    }

    // MARK: - Connecting

    func prepare(_ target: RouteTarget) async throws {
        _ = try await run(["set", "protocol", target.proto], timeout: 20)
    }

    func beginConnect(_ target: RouteTarget) async throws {
        let text = try await run(["connect", target.identifier], timeout: 30)
        let lowered = text.lowercased()
        if lowered.contains("error") || lowered.contains("failed") || CLIOutput.isAuthUnavailableError(text) {
            throw ProcessError.launchFailed(
                text.split(separator: "\n").first.map(String.init) ?? "Connect was refused."
            )
        }
    }

    func disconnect() async {
        _ = try? await run(["disconnect"], timeout: 25)
    }
}
