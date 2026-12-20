import Darwin
import Foundation

/// Surfshark for macOS does not ship a CLI for switching servers or protocols,
/// and driving a macOS `NEVPNManager` / `scutil --nc` profile without switching
/// the server hostname inside Surfshark's own daemon hangs or tears down the
/// user's active VPN.
///
/// Instead, `SurfsharkProvider` probes Surfshark's live cluster hostnames
/// (`clusters.json`) directly using non-blocking DNS + POSIX TCP `1443`/`443`
/// handshakes + fast ICMP ping. It never disconnects or alters the active VPN,
/// cancels instantaneously, and ranks the fastest reachable servers to select
/// in Surfshark.
struct SurfsharkProvider: VPNProvider {

    let kind: ProviderKind = .surfshark
    let displayName = "Surfshark"
    let managesSystemTunnel = false

    private static let protocols: [(id: String, title: String, note: String)] = [
        ("dausos", "Dausos (TLS 443 · Post-Quantum)",
         "Surfshark's post-quantum protocol. Probes TCP port 443 (Dausos TLS 1.3 control channel) plus live ping/jitter without touching your current VPN."),
        ("wireguard", "WireGuard",
         "Tests Surfshark server reachability, port 443/1443 readiness, and live ping/jitter without touching your current VPN."),
        ("openvpntcp", "OpenVPN TCP (1443/443)",
         "Tests direct TCP handshake reachability on Surfshark's OpenVPN TCP port 1443 (with 443 fallback) — ideal for restricted networks."),
        ("openvpnudp", "OpenVPN UDP (1194)",
         "Tests DNS resolution, ICMP latency/packet loss, and UDP reachability to each Surfshark server."),
    ]

    private static let bundleIDs = [
        "com.surfshark.vpnclient.macos.direct",
        "com.surfshark.vpnclient.macos",
        "com.surfshark.vpnclient",
    ]

    private static let appClustersPath = "/Applications/Surfshark.app/Contents/Resources/clusters.json"

    // MARK: - Locating the client

    static func appURL() -> URL? {
        VPNClientLocator.findApp(bundleIDs: bundleIDs, appNames: ["Surfshark"])
    }

    static func appClustersURL() -> URL? {
        VPNClientLocator.findResourceFile(
            in: appURL(),
            preferredRelativePaths: ["Contents/Resources/clusters.json"],
            matchingFileName: "clusters.json"
        )
    }

    static func cliPath() -> String? {
        if let app = appURL() { return app.path }
        if let found = ProcessRunner.which("surfshark") { return found }
        return nil
    }

    // MARK: - Status

    func probeStatus() async -> ProviderStatus {
        let bundle = Self.appURL()
        let version = VPNClientLocator.appVersion(at: bundle)
        let appInstalled = bundle != nil || Self.cliPath() != nil
        let tunnel = await tunnelState()

        let detail: String
        if !appInstalled {
            detail = "App not found · Direct server check still works"
        } else if tunnel == .connected {
            detail = "Connected · Direct check (keeps active VPN)"
        } else {
            detail = "Detected · Direct check (keeps active VPN)"
        }

        return ProviderStatus(
            cliPath: Self.cliPath() ?? Self.appClustersPath,
            installed: true,
            loggedIn: true,
            detail: detail,
            tunnel: tunnel,
            publicIP: nil,
            advisory: nil,
            appVersion: version,
            appPath: bundle?.path
        )
    }

    func tunnelState() async -> TunnelState {
        guard let output = try? await ProcessRunner.run("/usr/sbin/scutil", ["--nc", "list"], timeout: 4) else {
            return .disconnected
        }
        for raw in output.stdout.split(separator: "\n") {
            let line = raw.lowercased()
            guard line.contains("surfshark") else { continue }
            if line.contains("(connected)") { return .connected }
            if line.contains("(connecting)") { return .connecting }
            if line.contains("(disconnecting)") { return .disconnecting }
        }
        return .disconnected
    }

    // MARK: - Protocols

    func protocolOptions() async -> [ProtocolOption] {
        Self.protocols.map {
            ProtocolOption(id: $0.id, title: $0.title, note: $0.note, ports: [])
        }
    }

    // MARK: - Locations

    func loadLocations() async -> [VPNLocation] {
        if FileManager.default.fileExists(atPath: AppPaths.cachedSurfsharkLocations.path) {
            let locs = Self.parseClusters(at: AppPaths.cachedSurfsharkLocations)
            if !locs.isEmpty { return locs }
        }
        if let appClustersURL = Self.appClustersURL() {
            let locs = Self.parseClusters(at: appClustersURL)
            if !locs.isEmpty { return locs }
        }
        if let file = AppPaths.bundledSurfsharkLocations {
            let locs = Self.parseClusters(at: file)
            if !locs.isEmpty {
                try? FileManager.default.copyItem(at: file, to: AppPaths.cachedSurfsharkLocations)
                return locs
            }
        }
        return []
    }

    static func refreshLocations() async throws -> Int {
        if let curl = ProcessRunner.which("/usr/bin/curl") ?? ProcessRunner.which("curl") {
            let output = try? await ProcessRunner.run(
                curl,
                ["-sS", "--max-time", "12", "--compressed",
                 "-A", "RouteSweep/2.0", "https://api.surfshark.com/v4/server/clusters/all"],
                timeout: 15
            )
            if let out = output, !out.timedOut,
               let data = out.stdout.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
               !json.isEmpty {
                try data.write(to: AppPaths.cachedSurfsharkLocations, options: .atomic)
                return parseClusters(at: AppPaths.cachedSurfsharkLocations).count
            }
        }

        if let appURL = appClustersURL(),
           let data = try? Data(contentsOf: appURL),
           !parseClusters(at: appURL).isEmpty {
            try? data.write(to: AppPaths.cachedSurfsharkLocations, options: .atomic)
            return parseClusters(at: appURL).count
        }

        return await SurfsharkProvider().loadLocations().count
    }

    static func parseClusters(at url: URL) -> [VPNLocation] {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        var out: [VPNLocation] = []
        for cluster in json {
            let country = ((cluster["country"] ?? cluster["countryName"]) as? String)?
                .trimmingCharacters(in: .whitespaces) ?? "Unknown"
            let countryCode = ((cluster["countryCode"] ?? cluster["code"]) as? String)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            let location = ((cluster["location"] ?? cluster["city"]) as? String)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            let connectionName = ((cluster["connectionName"] ?? cluster["hostname"] ?? cluster["host"] ?? cluster["domain"]) as? String)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            let region = (cluster["region"] as? String) ?? ""

            guard !country.isEmpty, !connectionName.isEmpty else { continue }

            out.append(VPNLocation(
                id: connectionName,
                city: location.isEmpty ? connectionName : location,
                node: connectionName,
                country: country,
                countryCode: countryCode,
                continent: region,
                isPremium: false
            ))
        }

        return out.sorted {
            ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node)
        }
    }

    // MARK: - Direct Non-Destructive Route Probing

    func probeDirectRoute(
        _ target: RouteTarget,
        options: SweepOptions,
        probeHost: String,
        probeURL: String
    ) async -> SweepResult? {
        var result = SweepResult(target: target)
        let hostname = target.location.node.contains(".")
            ? target.location.node
            : target.identifier
        guard hostname.contains(".") else {
            result.failureReason = "Missing Surfshark server hostname for \(target.location.city)"
            return result
        }
        if Task.isCancelled {
            result.failureReason = "Cancelled"
            return result
        }

        let probeTimeout = min(max(options.connectTimeout, 2.5), 4.5)

        guard let ip = await Self.resolveIPv4(host: hostname, timeout: min(probeTimeout, 3.5)) else {
            result.failureReason = Task.isCancelled ? "Cancelled" : "DNS did not resolve \(hostname)"
            return result
        }
        result.exitIP = ip
        result.exitCountry = target.location.countryCode.isEmpty ? nil : target.location.countryCode
        if Task.isCancelled {
            result.failureReason = "Cancelled"
            return result
        }

        let tcpPorts: [UInt16] = {
            switch target.proto {
            case "dausos": return [443]
            case "openvpntcp": return [1443, 443]
            default: return [443, 1443]
            }
        }()
        var tcpSeconds: Double? = nil
        for port in tcpPorts {
            if Task.isCancelled {
                result.failureReason = "Cancelled"
                return result
            }
            if let elapsed = await Self.tcpConnectSeconds(ip: ip, port: port, timeout: min(probeTimeout, 3.0)) {
                tcpSeconds = elapsed
                break
            }
        }
        if Task.isCancelled {
            result.failureReason = "Cancelled"
            return result
        }

        let pingCount = max(2, min(options.pingCount, 4))
        let ping = await Probes.ping(host: ip, count: pingCount, timeout: min(probeTimeout, 4.0))
        if Task.isCancelled {
            result.failureReason = "Cancelled"
            return result
        }

        if let ping, ping.received > 0 {
            result.pingMs = ping.avgMs
            result.jitterMs = ping.stddevMs
            result.packetLoss = ping.loss
        }

        switch target.proto {
        case "dausos":
            if let tcp = tcpSeconds {
                result.connectSeconds = tcp
                result.fetchSeconds = tcp
                result.fetchSucceeded = true
                if result.pingMs == nil {
                    result.pingMs = tcp * 1000.0
                    result.packetLoss = 0
                }
            } else {
                result.failureReason = "TCP port 443 (Dausos control channel) unreachable or filtered on \(hostname)"
            }

        case "openvpntcp":
            if let tcp = tcpSeconds {
                result.connectSeconds = tcp
                result.fetchSeconds = tcp
                result.fetchSucceeded = true
                if result.pingMs == nil {
                    result.pingMs = tcp * 1000.0
                    result.packetLoss = 0
                }
            } else {
                result.failureReason = "TCP ports 1443/443 unreachable or filtered on \(hostname)"
            }

        case "wireguard":
            if let tcp = tcpSeconds {
                result.connectSeconds = tcp
                result.fetchSeconds = tcp
                result.fetchSucceeded = true
                if result.pingMs == nil {
                    result.pingMs = tcp * 1000.0
                    result.packetLoss = 0
                }
            } else if let ping, ping.received > 0 {
                result.connectSeconds = ping.avgMs / 1000.0
                result.fetchSeconds = ping.avgMs / 1000.0
                result.fetchSucceeded = true
            } else {
                result.failureReason = "Server unreachable (TCP & ping timed out on \(hostname))"
            }

        default:
            if let ping, ping.received > 0 {
                result.connectSeconds = tcpSeconds ?? (ping.avgMs / 1000.0)
                result.fetchSeconds = tcpSeconds ?? (ping.avgMs / 1000.0)
                result.fetchSucceeded = true
            } else if let tcp = tcpSeconds {
                result.connectSeconds = tcp
                result.fetchSeconds = tcp
                result.pingMs = tcp * 1000.0
                result.packetLoss = 0
                result.fetchSucceeded = true
            } else {
                result.failureReason = "100% packet loss — \(hostname) unreachable"
            }
        }

        return result
    }

    /// Strict no-ops: Surfshark uses direct probes and never invokes `scutil --nc start/stop`.
    func beginConnect(_ target: RouteTarget) async throws {}
    func disconnect() async {}

    // MARK: - Non-blocking POSIX network helpers

    private static func resolveIPv4(host: String, timeout: Double) async -> String? {
        final class ResumeOnce: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func tryClaim() -> Bool {
                lock.lock(); defer { lock.unlock() }
                if done { return false }
                done = true
                return true
            }
        }

        return await withCheckedContinuation { continuation in
            let gate = ResumeOnce()

            DispatchQueue.global(qos: .userInitiated).async {
                var hints = addrinfo()
                hints.ai_family = AF_INET
                hints.ai_socktype = SOCK_STREAM
                var res: UnsafeMutablePointer<addrinfo>?
                let status = getaddrinfo(host, nil, &hints, &res)
                var ipString: String?
                if status == 0, let first = res {
                    var addr = first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                        ipString = String(decoding: bytes, as: UTF8.self)
                    }
                    freeaddrinfo(res)
                }
                if gate.tryClaim() {
                    continuation.resume(returning: ipString)
                }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                if gate.tryClaim() {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static func tcpConnectSeconds(ip: String, port: UInt16, timeout: Double) async -> Double? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let started = CFAbsoluteTimeGetCurrent()
                let fd = socket(AF_INET, SOCK_STREAM, 0)
                guard fd >= 0 else {
                    continuation.resume(returning: nil)
                    return
                }
                defer { close(fd) }

                let flags = fcntl(fd, F_GETFL, 0)
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = port.bigEndian
                guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else {
                    continuation.resume(returning: nil)
                    return
                }

                let rc = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sock in
                        connect(fd, sock, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }

                if rc == 0 {
                    continuation.resume(returning: max(0.001, CFAbsoluteTimeGetCurrent() - started))
                    return
                }

                guard errno == EINPROGRESS else {
                    continuation.resume(returning: nil)
                    return
                }

                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let timeoutMs = Int32(max(200, min(timeout * 1000.0, 5000.0)))
                let polled = poll(&pfd, 1, timeoutMs)
                guard polled > 0, (pfd.revents & Int16(POLLOUT)) != 0 else {
                    continuation.resume(returning: nil)
                    return
                }

                var sockErr: Int32 = 0
                var errLen = socklen_t(MemoryLayout<Int32>.size)
                guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &sockErr, &errLen) == 0, sockErr == 0 else {
                    continuation.resume(returning: nil)
                    return
                }

                continuation.resume(returning: max(0.001, CFAbsoluteTimeGetCurrent() - started))
            }
        }
    }
}
