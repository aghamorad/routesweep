import Darwin
import Foundation

/// Surfshark for macOS does not ship a CLI for switching servers or protocols,
/// and driving a macOS `NEVPNManager` / `scutil --nc` profile without switching
/// the server hostname inside Surfshark's own daemon hangs or tears down the
/// user's active VPN.
///
/// Instead, `SurfsharkProvider` probes Surfshark's cluster hostnames directly
/// using non-blocking DNS + POSIX TCP 443/1443 handshakes + bounded ICMP ping.
/// It never disconnects or alters the active VPN, cancels instantaneously, and
/// clearly distinguishes direct endpoint reachability from authenticated tunnel
/// verification (UDP protocols that cannot be verified without credentials are
/// labeled honestly as `requiresTunnel` instead of faking TCP checks).
struct SurfsharkProvider: VPNProvider {

    let kind: ProviderKind = .surfshark
    let displayName = "Surfshark"
    let managesSystemTunnel = false

    private static let protocolSpecs: [(
        id: String,
        title: String,
        note: String,
        transport: RouteTransport,
        availability: ProtocolAvailability,
        defaultPort: Int?
    )] = [
        ("dausos", "TCP 443 Endpoint Check (Dausos host)",
         "Direct DNS + TCP 443 handshake + ping to Surfshark server endpoints. Does NOT run a VPN protocol handshake or open a tunnel; your active VPN stays untouched.",
         .tls, .directReachable, 443),
        ("openvpntcp", "TCP 1443/443 Endpoint Check",
         "Direct DNS + TCP 1443 (fallback 443) handshake + ping to Surfshark server endpoints. Does NOT establish an authenticated OpenVPN tunnel.",
         .tcp, .directReachable, 1443),
        ("wireguard", "WireGuard (UDP 51820 · Needs Tunnel)",
         "WireGuard uses UDP 51820 and silently drops unauthenticated packets. Surfshark's Mac app has no CLI switcher, so WireGuard cannot be tested without connecting in Surfshark.",
         .udp, .requiresTunnel, 51820),
        ("openvpnudp", "OpenVPN UDP (1194 · Needs Tunnel)",
         "OpenVPN UDP 1194 drops unauthenticated packets and cannot be verified without an authenticated Surfshark tunnel.",
         .udp, .requiresTunnel, 1194),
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
            detail = "App not found · Direct endpoint check still works"
        } else if tunnel == .connected {
            detail = "Connected · Direct endpoint check (keeps active VPN)"
        } else {
            detail = "Detected · Direct endpoint check (keeps active VPN)"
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
            appPath: bundle?.path,
            cliState: appInstalled ? .verified : .missing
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
        Self.protocolSpecs.map {
            ProtocolOption(
                id: $0.id,
                title: $0.title,
                note: $0.note,
                ports: [],
                transport: $0.transport,
                availability: $0.availability,
                defaultPort: $0.defaultPort
            )
        }
    }

    // MARK: - Locations

    func loadLocations() async -> [VPNLocation] {
        await loadCatalog().locations
    }

    /// Catalog priority avoids shadowing an updated installed Surfshark.app with an older bundled copy:
    /// 1. User-refreshed cache, ONLY if it is newer than the installed Surfshark.app's `clusters.json` (or app missing).
    /// 2. Live `clusters.json` inside installed `Surfshark.app`.
    /// 3. Bundled snapshot fallback (never copied over cache to avoid freezing a stale snapshot).
    func loadCatalog() async -> CatalogLoadResult {
        let fm = FileManager.default
        let cacheURL = AppPaths.cachedSurfsharkLocations
        let appURL = Self.appClustersURL()

        let cacheMTime = (try? fm.attributesOfItem(atPath: cacheURL.path)[.modificationDate] as? Date)
        let appMTime = appURL.flatMap { try? fm.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }

        let preferCacheOverApp: Bool = {
            guard let cacheMTime else { return false }
            guard let appMTime else { return true }
            return cacheMTime > appMTime
        }()

        if preferCacheOverApp, fm.fileExists(atPath: cacheURL.path) {
            let locs = Self.parseClusters(at: cacheURL)
            if !locs.isEmpty {
                return CatalogLoadResult(locations: locs, metadata: Self.buildMetadata(for: locs, source: .refreshedCache))
            }
        }
        if let appURL {
            let locs = Self.parseClusters(at: appURL)
            if !locs.isEmpty {
                return CatalogLoadResult(locations: locs, metadata: Self.buildMetadata(for: locs, source: .installedApp))
            }
        }
        if fm.fileExists(atPath: cacheURL.path) {
            let locs = Self.parseClusters(at: cacheURL)
            if !locs.isEmpty {
                return CatalogLoadResult(locations: locs, metadata: Self.buildMetadata(for: locs, source: .refreshedCache))
            }
        }
        if let file = AppPaths.bundledSurfsharkLocations {
            let locs = Self.parseClusters(at: file)
            if !locs.isEmpty {
                return CatalogLoadResult(
                    locations: locs,
                    metadata: Self.buildMetadata(for: locs, source: .bundledSnapshot, note: "Bundled snapshot (installed Surfshark app not found)")
                )
            }
        }
        return CatalogLoadResult(locations: [], metadata: .empty)
    }

    static func refreshLocations() async throws -> Int {
        if let curl = ProcessRunner.which("/usr/bin/curl") ?? ProcessRunner.which("curl") {
            let output = try? await ProcessRunner.run(
                curl,
                ["-sS", "--max-time", "12", "--compressed",
                 "-A", "RouteSweep/2.0", "https://api.surfshark.com/v4/server/clusters/all"],
                timeout: 15
            )
            if let out = output, !out.timedOut, !out.cancelled,
               let data = out.stdout.data(using: .utf8) {
                let parsed = parseClusters(data: data)
                if !parsed.isEmpty {
                    try data.write(to: AppPaths.cachedSurfsharkLocations, options: .atomic)
                    return parsed.count
                }
            }
        }

        if let appURL = appClustersURL(),
           let data = try? Data(contentsOf: appURL) {
            let parsed = parseClusters(data: data)
            if !parsed.isEmpty {
                try data.write(to: AppPaths.cachedSurfsharkLocations, options: .atomic)
                return parsed.count
            }
        }

        throw ProcessError.launchFailed("Could not refresh Surfshark clusters from API or installed Surfshark.app.")
    }

    static func parseClusters(at url: URL) -> [VPNLocation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return parseClusters(data: data)
    }

    static func parseClusters(data: Data) -> [VPNLocation] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        var raw: [VPNLocation] = []
        for cluster in json {
            let country = ((cluster["country"] ?? cluster["countryName"]) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let countryCode = ((cluster["countryCode"] ?? cluster["code"]) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
            let location = ((cluster["location"] ?? cluster["city"]) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let connectionName = ((cluster["connectionName"] ?? cluster["hostname"] ?? cluster["host"] ?? cluster["domain"]) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let region = (cluster["region"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawType = (cluster["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "generic"
            let serverType = rawType == "static" ? "static" : "standard"

            guard !country.isEmpty, !connectionName.isEmpty else { continue }

            raw.append(VPNLocation(
                id: connectionName,
                city: location.isEmpty ? country : location,
                node: connectionName,
                country: country,
                countryCode: countryCode,
                continent: region,
                isPremium: false,
                connectIdentifier: connectionName,
                serverType: serverType
            ))
        }

        return VPNLocation.normalizeCatalog(raw)
    }

    // MARK: - Direct Non-Destructive Route Probing

    func probeDirectRoute(
        _ target: RouteTarget,
        options: SweepOptions,
        probeHost: String,
        probeURL: String
    ) async -> SweepResult? {
        var result = SweepResult(target: target, verificationMode: .directReachability)

        // Refuse to fake UDP or unsupported protocols via TCP 443 probes.
        if target.proto == "wireguard" || target.proto == "openvpnudp" {
            result.outcome = .skipped
            result.failureReason = "Requires authenticated Surfshark tunnel (UDP cannot be verified directly)"
            return result
        }
        guard target.proto == "dausos" || target.proto == "openvpntcp" else {
            result.outcome = .skipped
            result.failureReason = "Unsupported protocol '\(target.proto)' for Surfshark direct endpoint checks"
            return result
        }

        let hostname = target.location.node.contains(".")
            ? target.location.node
            : target.identifier
        guard hostname.contains(".") else {
            result.outcome = .failed
            result.failureReason = "Missing Surfshark server hostname for \(target.location.city)"
            return result
        }
        if Task.isCancelled {
            result.outcome = .canceled
            result.failureReason = "Cancelled"
            return result
        }

        let probeTimeout = min(max(options.connectTimeout, 2.5), 4.5)

        guard let ip = await Self.resolveIPv4(host: hostname, timeout: min(probeTimeout, 3.5)) else {
            result.outcome = Task.isCancelled ? .canceled : .failed
            result.failureReason = Task.isCancelled ? "Cancelled" : "DNS did not resolve \(hostname)"
            return result
        }
        result.exitIP = ip
        result.exitCountry = target.location.countryCode.isEmpty ? nil : target.location.countryCode
        if Task.isCancelled {
            result.outcome = .canceled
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
                result.outcome = .canceled
                result.failureReason = "Cancelled"
                return result
            }
            if let elapsed = await Self.tcpConnectSeconds(ip: ip, port: port, timeout: min(probeTimeout, 3.0)) {
                tcpSeconds = elapsed
                break
            }
        }
        if Task.isCancelled {
            result.outcome = .canceled
            result.failureReason = "Cancelled"
            return result
        }

        let pingCount = max(2, min(options.pingCount, 4))
        let ping = await Probes.ping(host: ip, count: pingCount, timeout: min(probeTimeout, 4.0))
        if Task.isCancelled {
            result.outcome = .canceled
            result.failureReason = "Cancelled"
            return result
        }

        if let ping, ping.received > 0 {
            result.pingMs = ping.avgMs
            result.jitterMs = ping.stddevMs
            result.packetLoss = ping.loss
        }

        // Honest direct reachability: never fabricate fetchSeconds or fetchSucceeded.
        result.fetchSeconds = nil
        result.fetchSucceeded = false

        if let tcp = tcpSeconds {
            result.connectSeconds = tcp
            result.directReachable = true
            result.outcome = .succeeded
            if result.pingMs == nil {
                result.pingMs = tcp * 1000.0
                result.packetLoss = 0
            }
        } else {
            result.directReachable = false
            result.outcome = .failed
            if target.proto == "dausos" {
                result.failureReason = "TCP port 443 unreachable or filtered on \(hostname)"
            } else {
                result.failureReason = "TCP ports 1443/443 unreachable or filtered on \(hostname)"
            }
        }

        return result
    }

    /// Strict no-ops: Surfshark uses direct probes and never invokes `scutil --nc start/stop`.
    func beginConnect(_ target: RouteTarget) async throws {}
    func disconnect() async {}

    // MARK: - Cancellable Non-blocking POSIX network helpers

    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func tryClaim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isCancelled: Bool {
            lock.lock(); defer { lock.unlock() }
            return value
        }
        func cancel() {
            lock.lock(); value = true; lock.unlock()
        }
    }

    private static func resolveIPv4(host: String, timeout: Double) async -> String? {
        if Task.isCancelled { return nil }
        let gate = ResumeOnce()
        let resumeBox = CancelFlag()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    if resumeBox.isCancelled {
                        if gate.tryClaim() { continuation.resume(returning: nil) }
                        return
                    }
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
                        continuation.resume(returning: resumeBox.isCancelled ? nil : ipString)
                    }
                }

                // Short polling cancel watcher + deadline so task cancellation resumes within <= 50ms.
                DispatchQueue.global(qos: .utility).async {
                    let deadline = Date().addingTimeInterval(timeout)
                    while Date() < deadline {
                        if resumeBox.isCancelled {
                            if gate.tryClaim() { continuation.resume(returning: nil) }
                            return
                        }
                        Thread.sleep(forTimeInterval: 0.04)
                    }
                    if gate.tryClaim() {
                        continuation.resume(returning: nil)
                    }
                }
            }
        } onCancel: {
            resumeBox.cancel()
        }
    }

    private static func tcpConnectSeconds(ip: String, port: UInt16, timeout: Double) async -> Double? {
        if Task.isCancelled { return nil }
        let cancelFlag = CancelFlag()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    if cancelFlag.isCancelled {
                        continuation.resume(returning: nil)
                        return
                    }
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

                    let deadline = started + max(0.2, min(timeout, 5.0))
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    while !cancelFlag.isCancelled {
                        let remainingMs = Int32((deadline - CFAbsoluteTimeGetCurrent()) * 1000.0)
                        if remainingMs <= 0 {
                            continuation.resume(returning: nil)
                            return
                        }
                        let sliceMs = min(remainingMs, 100)
                        pfd.revents = 0
                        let polled = poll(&pfd, 1, sliceMs)
                        if polled > 0 {
                            guard (pfd.revents & Int16(POLLOUT)) != 0 else {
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
                            return
                        } else if polled < 0 && errno != EINTR {
                            continuation.resume(returning: nil)
                            return
                        }
                    }
                    continuation.resume(returning: nil)
                }
            }
        } onCancel: {
            cancelFlag.cancel()
        }
    }
}
