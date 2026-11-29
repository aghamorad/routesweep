import Foundation

struct WindscribeProvider: VPNProvider {

    let kind: ProviderKind = .windscribe
    let displayName = "Windscribe"

    /// Ports to offer if the client cannot be asked. Mirrors what
    /// `windscribe-cli ports <protocol>` returns on v2.24.12.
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
        "wireguard": "Fastest, least overhead — and the first thing an ISP will fingerprint.",
        "ikev2": "Fixed on port 500. Hard to move out of the way of a block.",
        "udp": "OpenVPN over UDP. Quick, but a dead-silent protocol if UDP is throttled.",
        "tcp": "OpenVPN over TCP. Slower, but it looks like ordinary TLS traffic.",
        "stealth": "Obfuscated and TCP-based — the one built to survive active filtering.",
        "wstunnel": "Wraps the tunnel in a WebSocket on 443. Reads as plain web traffic.",
    ]

    private static let bundleIDs = [
        "com.windscribe.client",
        "com.windscribe.gui.macos",
        "com.aaa.windscribe.gui",
    ]

    // MARK: - Locating the client

    static func appURL() -> URL? {
        VPNClientLocator.findApp(bundleIDs: bundleIDs, appNames: ["Windscribe"])
    }

    static func cliPath() -> String? {
        VPNClientLocator.findCLI(
            in: appURL(),
            exactNames: ["windscribe-cli"],
            fuzzySubstrings: ["windscribe", "cli"]
        )
    }

    private func requireCLI() throws -> String {
        guard let path = Self.cliPath() else {
            throw ProcessError.launchFailed(
                "windscribe-cli not found. Install or reopen the Windscribe client for macOS."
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
        let bundle = Self.appURL()
        let version = VPNClientLocator.appVersion(at: bundle)
        guard let path = Self.cliPath() else {
            if let bundle {
                return ProviderStatus(
                    cliPath: nil, installed: true, loggedIn: false,
                    detail: "Windscribe app detected, but windscribe-cli was not found inside it.",
                    advisory: "Open Windscribe once or reinstall if a recent update moved windscribe-cli.",
                    appVersion: version, appPath: bundle.path
                )
            }
            return .unavailable
        }

        let text: String
        do {
            text = try await run(["status"], timeout: 15)
        } catch {
            return ProviderStatus(
                cliPath: path, installed: true, loggedIn: false,
                detail: "Installed, but the Windscribe app is not responding.",
                advisory: "Open the Windscribe app and sign in, then press Refresh.",
                appVersion: version, appPath: bundle?.path
            )
        }

        let fields = CLIOutput.keyValuePairs(text)
        let login = fields["login"] ?? fields["login state"] ?? fields["account"] ?? fields["auth"] ?? ""
        let connect = fields["connection"] ?? fields["connect state"] ?? fields["status"] ?? fields["state"] ?? "Disconnected"
        let internet = fields["internet"] ?? fields["internet connectivity"] ?? fields["network"] ?? ""
        let rawIP = fields["ip"] ?? fields["public ip"] ?? fields["vpn ip"] ?? fields["external ip"]
        let ip = CLIOutput.extractIPv4(rawIP)

        let loweredLogin = login.lowercased()
        let loweredText = text.lowercased()
        let isLoggingIn = loweredLogin.contains("logging in")
        let isLoggedIn = !isLoggingIn && (
            loweredLogin.contains("logged in")
            || loweredLogin.contains("signed in")
            || loweredLogin == "true"
            || (loweredText.contains("logged in") && !loweredText.contains("not logged in"))
        )

        var detailParts: [String] = [isLoggingIn ? "Signing in" : connect]
        if !internet.isEmpty && internet.lowercased() != "available" {
            detailParts.append("Internet: \(internet)")
        }

        let advisory: String? = isLoggedIn
            ? nil
            : (isLoggingIn
               ? "Windscribe is still signing in. Finish signing in inside the Windscribe app, then refresh."
               : "Sign in inside the Windscribe app to sweep live Windscribe tunnels.")

        return ProviderStatus(
            cliPath: path,
            installed: true,
            loggedIn: isLoggedIn,
            detail: detailParts.joined(separator: " · "),
            tunnel: TunnelState.parse(connect),
            publicIP: ip,
            advisory: advisory,
            appVersion: version,
            appPath: bundle?.path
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
        var order = Self.protocolOrder
        if available, let help = try? await run(["ports", "--help"], timeout: 8) {
            for raw in help.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.lowercased().hasPrefix("protocol ") {
                    let rest = line.dropFirst("protocol".count)
                    let tokens = rest
                        .lowercased()
                        .split(whereSeparator: { $0 == "," || $0.isWhitespace })
                        .map(String.init)
                        .filter { !$0.isEmpty && $0.allSatisfy({ $0.isLetter || $0.isNumber }) }
                    for token in tokens where !order.contains(token) {
                        order.append(token)
                    }
                }
            }
        }

        var options: [ProtocolOption] = []
        for proto in order {
            var ports = Self.fallbackPorts[proto] ?? []
            if available, let text = try? await run(["ports", proto], timeout: 10) {
                let live = CLIOutput.parseIntList(text)
                if !live.isEmpty { ports = live }
            }
            options.append(ProtocolOption(
                id: proto,
                title: Self.prettyName(proto),
                note: Self.protocolNotes[proto] ?? "Protocol reported by your installed Windscribe client.",
                ports: ports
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
        if FileManager.default.fileExists(atPath: AppPaths.cachedLocations.path) {
            let locs = Self.parseLocations(at: AppPaths.cachedLocations)
            if !locs.isEmpty { return locs }
        }
        if let file = AppPaths.bundledLocations {
            let locs = Self.parseLocations(at: file)
            if !locs.isEmpty { return locs }
        }
        if let cliLocs = await Self.loadLocationsFromCLI(), !cliLocs.isEmpty {
            return cliLocs
        }
        return []
    }

    static func loadLocationsFromCLI() async -> [VPNLocation]? {
        guard let cli = cliPath(),
              let output = try? await ProcessRunner.run(cli, ["locations"], timeout: 12),
              !output.timedOut else {
            return nil
        }
        let cleaned = CLIOutput.stripLogLines(output.stdout)
        var out: [VPNLocation] = []
        for raw in cleaned.split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let low = line.lowercased()
            if low.hasPrefix("best location") || low.hasPrefix("error") || low.hasPrefix("usage") {
                continue
            }
            if let paren = line.range(of: #"\s*\([^)]*\)\s*$"#, options: .regularExpression) {
                line = String(line[..<paren.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            let parts = line.components(separatedBy: " - ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard parts.count >= 2 else { continue }

            let rawCountry = parts[0]
            let country: String
            let code: String
            if rawCountry.hasPrefix("US ") || rawCountry == "US" {
                country = "United States"; code = "US"
            } else if rawCountry.hasPrefix("Canada") {
                country = "Canada"; code = "CA"
            } else if rawCountry == "UK" || rawCountry == "United Kingdom" {
                country = "United Kingdom"; code = "GB"
            } else {
                country = rawCountry; code = ""
            }
            let city = parts[1]
            let node = parts.count >= 3 ? parts.dropFirst(2).joined(separator: " - ") : ""
            out.append(VPNLocation(
                id: "cli|\(country)|\(city)|\(node)",
                city: city,
                node: node,
                country: country,
                countryCode: code,
                continent: "",
                isPremium: false
            ))
        }
        return out.isEmpty ? nil : out.sorted { ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node) }
    }

    static func parseLocations(at url: URL) -> [VPNLocation] {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataBlock = root["data"] as? [String: Any],
              let locations = dataBlock["locations"] as? [String: Any]
        else { return [] }

        var out: [VPNLocation] = []
        for (_, entry) in locations {
            guard let entry = entry as? [String: Any] else { continue }
            let country = (entry["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? "Unknown"
            let continent = (entry["continent"] as? String) ?? ""
            let code = (entry["country_code"] as? String) ?? ""

            for pop in (entry["pops"] as? [[String: Any]]) ?? [] {
                // Status 1 is the only value the app itself treats as usable.
                if let status = pop["status"] as? Int, status != 1 { continue }
                let raw = (pop["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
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

                out.append(VPNLocation(
                    id: "\(code)|\(city)|\(node)",
                    city: city,
                    node: node,
                    country: country,
                    countryCode: code,
                    continent: continent,
                    isPremium: (pop["is_premium"] as? Int ?? 0) == 1
                ))
            }
        }

        return out.sorted {
            ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node)
        }
    }

    /// Pull a fresh server list from Windscribe's public status endpoint.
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

        // Validate before overwriting: a captive portal or a poisoned DNS
        // answer returns 200 with something that is not a location list.
        guard let data = output.stdout.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let block = root["data"] as? [String: Any],
              block["locations"] is [String: Any]
        else {
            throw ProcessError.launchFailed(
                "The endpoint did not return a server list — the network may be redirecting it."
            )
        }

        try data.write(to: AppPaths.cachedLocations, options: .atomic)
        return parseLocations(at: AppPaths.cachedLocations).count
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

    /// Windscribe answers a rejected connect in prose rather than an exit
    /// code, so the text has to be inspected.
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
