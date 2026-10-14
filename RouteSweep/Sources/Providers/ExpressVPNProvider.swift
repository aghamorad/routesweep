import Foundation

struct ExpressVPNProvider: VPNProvider {

    let kind: ProviderKind = .expressvpn
    let displayName = "ExpressVPN"

    /// `auto` is deliberately absent. It picks a protocol per network, which
    /// makes the protocol column meaningless in a sweep.
    private static let protocols: [(id: String, title: String, note: String)] = [
        ("lightwayudp", "Lightway UDP",
         "ExpressVPN's own protocol. Fastest of the five, and the one it uses by default."),
        ("lightwaytcp", "Lightway TCP",
         "Same protocol carried over TCP — slower, but survives UDP filtering."),
        ("openvpnudp", "OpenVPN UDP", "The long-standing standard. Quick, and widely recognised."),
        ("openvpntcp", "OpenVPN TCP",
         "Port 443 TCP. The classic fallback when a network only lets HTTPS out."),
        ("wireguard", "WireGuard", "Lean and fast, but an obvious fingerprint on the wire."),
    ]

    // MARK: - Locating the client

    static func cliPath() -> String? {
        if let found = ProcessRunner.which("expressvpnctl") { return found }
        for path in ["/usr/local/bin/expressvpnctl", "/opt/homebrew/bin/expressvpnctl"]
        where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private func requireCLI() throws -> String {
        guard let path = Self.cliPath() else {
            throw ProcessError.launchFailed(
                "expressvpnctl not found. Install the ExpressVPN client for macOS."
            )
        }
        return path
    }

    /// The CLI refuses to do anything unless the GUI client is running or
    /// background mode has been switched on, so it gets a longer leash.
    private func run(_ args: [String], timeout: Double = 30) async throws -> String {
        let output = try await ProcessRunner.run(requireCLI(), args, timeout: timeout)
        if output.timedOut {
            throw ProcessError.timedOut(timeout)
        }
        let text = (output.stdout + "\n" + output.stderr)
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
        guard let path = Self.cliPath() else { return .unavailable }

        let text: String
        do {
            text = try await run(["status"], timeout: 25)
        } catch {
            return ProviderStatus(
                cliPath: path, installed: true, loggedIn: false,
                detail: "Installed, but the background service is not answering.",
                advisory: Self.daemonAdvisory
            )
        }

        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let state = lines.first { !$0.isEmpty } ?? "Unknown"
        let fields = CLIOutput.keyValuePairs(text)
        let location = fields["location"]

        let protocolName = (try? await run(["get", "protocol"], timeout: 15)) ?? ""

        return ProviderStatus(
            cliPath: path,
            installed: true,
            // `status` does not report login, but a daemon that answers is a
            // daemon with an activated account behind it.
            loggedIn: true,
            detail: [state, location, protocolName.isEmpty ? nil : protocolName.lowercased()]
                .compactMap { $0 }
                .joined(separator: " · "),
            tunnel: TunnelState.parse(state),
            publicIP: (try? await run(["get", "vpnip"], timeout: 12)) ?? nil,
            advisory: nil
        )
    }

    func tunnelState() async -> TunnelState {
        guard let text = try? await run(["get", "connectionstate"], timeout: 15) else {
            return .unknown
        }
        return TunnelState.parse(text)
    }

    func publicIP() async -> String? {
        guard let text = try? await run(["get", "vpnip"], timeout: 15) else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value.lowercased() == "unknown" ? nil : value
    }

    // MARK: - Protocols

    func protocolOptions() async -> [ProtocolOption] {
        Self.protocols.map {
            ProtocolOption(id: $0.id, title: $0.title, note: $0.note, ports: [])
        }
    }

    // MARK: - Locations

    func loadLocations() async -> [VPNLocation] {
        guard let text = try? await run(["get", "regions"], timeout: 25) else { return [] }
        return text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.lowercased() != "smart" }
            .map { Self.describe(region: $0) }
            .sorted { ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node) }
    }

    /// ExpressVPN names regions as slugs — `germany-frankfurt-1`, `uk-london`,
    /// `isle-of-man`. Splitting on the first hyphen would make the country of
    /// `isle-of-man` come out as "Isle", so the country is resolved by longest
    /// match against the ISO region names Foundation already knows.
    static func describe(region: String) -> VPNLocation {
        var slug = region.lowercased()
        var suffix = ""

        // A trailing number distinguishes two nodes in the same city.
        if let dash = slug.lastIndex(of: "-") {
            let tail = slug[slug.index(after: dash)...]
            if !tail.isEmpty, tail.allSatisfy({ $0.isNumber }) {
                suffix = String(tail)
                slug = String(slug[slug.startIndex..<dash])
            }
        }

        if let match = longestCountryMatch(in: slug) {
            let rest = slug.dropFirst(match.slug.count)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let city = prettyPlace(rest)
            return VPNLocation(
                id: region,
                city: city.isEmpty ? (suffix.isEmpty ? "" : "Node #\(suffix)")
                                   : (suffix.isEmpty ? city : "\(city) #\(suffix)"),
                node: "",
                country: match.name,
                countryCode: match.code,
                continent: "",
                isPremium: false
            )
        }

        // Unknown slug: fall back to reading it as country-then-city.
        let parts = slug.split(separator: "-").map(String.init)
        let country = prettyPlace(parts.first ?? slug)
        let city = prettyPlace(parts.dropFirst().joined(separator: " "))
        return VPNLocation(
            id: region, city: city, node: "",
            country: country, countryCode: "", continent: "", isPremium: false
        )
    }

    private struct CountryMatch {
        let slug: String
        let name: String
        let code: String
    }

    /// Built once from Foundation's own region table, so it covers countries
    /// ExpressVPN has not added yet and never needs maintaining by hand.
    private static let countryIndex: [CountryMatch] = {
        var out: [CountryMatch] = []
        let english = Locale(identifier: "en_US")

        // ExpressVPN's own spellings that Foundation disagrees with.
        let aliases: [String: String] = [
            "usa": "US",
            "uk": "GB",
            "south-korea": "KR",
            "russia": "RU",
            "vietnam": "VN",
            "taiwan": "TW",
            "moldova": "MD",
            "bolivia": "BO",
            "venezuela": "VE",
            "tanzania": "TZ",
            "syria": "SY",
            "iran": "IR",
            "laos": "LA",
            "brunei": "BN",
        ]

        for region in Locale.Region.isoRegions {
            let code = region.identifier
            guard code.count == 2,
                  let name = english.localizedString(forRegionCode: code),
                  !name.isEmpty
            else { continue }
            out.append(CountryMatch(slug: slugify(name), name: name, code: code))
        }
        for (slug, code) in aliases {
            let name = english.localizedString(forRegionCode: code) ?? slug
            // The alias keeps the provider's own word, so the list reads the
            // way ExpressVPN writes it.
            let display = slug == "usa" ? "United States"
                        : slug == "uk" ? "United Kingdom"
                        : name
            out.append(CountryMatch(slug: slug, name: display, code: code))
        }

        // Longest slug first, so `south-korea` wins over a `south` prefix.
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
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    // MARK: - Connecting

    func prepare(_ target: RouteTarget) async throws {
        _ = try await run(["set", "protocol", target.proto], timeout: 20)
    }

    func beginConnect(_ target: RouteTarget) async throws {
        let text = try await run(["connect", target.identifier], timeout: 30)
        let lowered = text.lowercased()
        if lowered.contains("error") || lowered.contains("failed") {
            throw ProcessError.launchFailed(
                text.split(separator: "\n").first.map(String.init) ?? "Connect was refused."
            )
        }
    }

    func disconnect() async {
        _ = try? await run(["disconnect"], timeout: 25)
    }
}
