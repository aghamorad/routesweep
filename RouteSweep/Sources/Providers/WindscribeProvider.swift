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

    // MARK: - Locating the client

    static func cliPath() -> String? {
        let candidates = [
            "/Applications/Windscribe.app/Contents/MacOS/windscribe-cli",
            "/Applications/Windscribe.app/Contents/Resources/windscribe-cli",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return ProcessRunner.which("windscribe-cli")
    }

    private func requireCLI() throws -> String {
        guard let path = Self.cliPath() else {
            throw ProcessError.launchFailed(
                "windscribe-cli not found. Install the Windscribe client for macOS."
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
        guard let path = Self.cliPath() else { return .unavailable }

        let text: String
        do {
            text = try await run(["status"], timeout: 20)
        } catch {
            return ProviderStatus(
                cliPath: path, installed: true, loggedIn: false,
                detail: "Client installed, but the app is not responding.",
                advisory: "Open the Windscribe app and sign in, then refresh."
            )
        }

        let fields = CLIOutput.keyValuePairs(text)
        let login = fields["login state"] ?? "Unknown"
        let connect = fields["connect state"] ?? "Unknown"
        let internet = fields["internet connectivity"] ?? ""
        let ip = fields["public ip"]

        return ProviderStatus(
            cliPath: path,
            installed: true,
            loggedIn: login.lowercased().contains("logged in"),
            detail: [connect, internet.isEmpty ? nil : internet]
                .compactMap { $0 }
                .joined(separator: " · "),
            tunnel: TunnelState.parse(connect),
            publicIP: ip
        )
    }

    func tunnelState() async -> TunnelState {
        guard let text = try? await run(["status"], timeout: 15) else { return .unknown }
        let fields = CLIOutput.keyValuePairs(text)
        return TunnelState.parse(fields["connect state"] ?? "")
    }

    func publicIP() async -> String? {
        guard let text = try? await run(["status"], timeout: 15) else { return nil }
        return CLIOutput.keyValuePairs(text)["public ip"]
    }

    // MARK: - Protocols

    func protocolOptions() async -> [ProtocolOption] {
        let available = Self.cliPath() != nil
        var options: [ProtocolOption] = []

        for proto in Self.protocolOrder {
            var ports = Self.fallbackPorts[proto] ?? []
            if available, let text = try? await run(["ports", proto], timeout: 15) {
                let live = CLIOutput.parseIntList(text)
                if !live.isEmpty { ports = live }
            }
            options.append(ProtocolOption(
                id: proto,
                title: Self.prettyName(proto),
                note: Self.protocolNotes[proto] ?? "",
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
        default: return proto.capitalized
        }
    }

    // MARK: - Locations

    /// Windscribe's own `locations` command returns an empty payload, so the
    /// list comes from the bundled file — the same dataset the public status
    /// endpoint serves — with a user refresh layered over it.
    func loadLocations() async -> [VPNLocation] {
        let file = FileManager.default.fileExists(atPath: AppPaths.cachedLocations.path)
            ? AppPaths.cachedLocations
            : AppPaths.bundledLocations
        guard let file else { return [] }
        return Self.parseLocations(at: file)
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
        // -n returns as soon as the request is accepted, so the engine owns
        // the deadline and can time the transition itself.
        let text = try await run(["connect", "-n", target.identifier, route], timeout: 25)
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
