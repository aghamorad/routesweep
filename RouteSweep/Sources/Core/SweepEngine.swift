import Foundation

/// A measurement taken with no tunnel up, for comparison against the routes.
struct BaselineSample: Codable, Sendable {
    var pingMs: Double?
    var jitterMs: Double?
    var packetLoss: Double?
    var fetchSeconds: Double?
    var fetchSucceeded: Bool = false
    var testedAt: Date = Date()
}

/// Drives a provider through a list of routes, one at a time, with strict
/// per-case accounting (`succeeded + failed + skipped + canceled + pending == scheduled`),
/// explicit stop reasons, and race-free cancellation/teardown.
@MainActor
final class SweepEngine: ObservableObject {

    @Published private(set) var isRunning = false
    @Published private(set) var isStopping = false
    @Published private(set) var phase: SweepPhase = .idle
    @Published private(set) var currentTarget: RouteTarget?
    @Published private(set) var results: [SweepResult] = []
    @Published private(set) var accounting: SweepAccounting = .empty
    @Published private(set) var stopReason: SweepStopReason?
    @Published private(set) var activity: String = ""
    @Published private(set) var baseline: BaselineSample?
    @Published private(set) var startedAt: Date?
    @Published var errorMessage: String?

    var completedCount: Int { accounting.processed }
    var testedCount: Int { accounting.tested }
    var totalCount: Int { accounting.scheduled }
    var succeededCount: Int { accounting.succeeded }
    var failedCount: Int { accounting.failed }
    var skippedCount: Int { accounting.skipped }
    var canceledCount: Int { accounting.canceled }

    /// Called once when a sweep ends. `true` only when every scheduled route finished without cancellation/abort.
    var onFinish: ((Bool) -> Void)?

    private var task: Task<Void, Never>?
    private var teardownTask: Task<Void, Never>?
    private var activeProvider: (any VPNProvider)?
    // One tunnel owner per process; cancellation and normal quit can touch only this provider.
    private(set) static weak var tunnelOwner: SweepEngine?
    private var touchedTunnel = false
    var disconnectTimeout: Double = 10
    private func releaseTunnelOwnership() {
        if Self.tunnelOwner === self { Self.tunnelOwner = nil }
        touchedTunnel = false
    }
    private var activeRunID: UUID?
    private var stopReasonPending: SweepStopReason?
    private var isMeasuringBaseline = false

    /// Tunable poll interval (default 0.25s; deterministic unit tests may shorten it).
    var pollInterval: Double = 0.25
    /// Tunable inter-route pause for direct probes (default 0.10s; tests may shorten it).
    var directInterRouteDelay: Double = 0.10

    // MARK: - Public control

    @discardableResult
    func start(
        provider: any VPNProvider,
        targets: [RouteTarget],
        options: SweepOptions,
        probeHost: String,
        probeURL: String
    ) -> Bool {
        guard !isRunning, !isStopping, !targets.isEmpty else { return false }

        // Deduplicate targets defensively so every scheduled case ID is strictly unique.
        var seen = Set<String>()
        let uniqueTargets = targets.filter { seen.insert($0.id).inserted }
        guard !uniqueTargets.isEmpty else { return false }

        if provider.managesSystemTunnel {
            guard Self.tunnelOwner == nil else { return false }
            Self.tunnelOwner = self
        }
        touchedTunnel = false
        let runID = UUID()
        activeRunID = runID
        isMeasuringBaseline = false
        stopReasonPending = nil
        stopReason = nil
        results = []
        accounting = SweepAccounting(scheduled: uniqueTargets.count)
        errorMessage = nil
        startedAt = Date()
        isRunning = true
        isStopping = false

        let order = options.randomizeOrder ? uniqueTargets.shuffled() : uniqueTargets

        task = Task { [weak self] in
            guard let self else { return }
            await self.run(
                runID: runID,
                provider: provider,
                targets: order,
                options: options,
                probeHost: probeHost,
                probeURL: probeURL
            )
        }
        return true
    }

    func stop(reason: SweepStopReason = .userCancelled) {
        guard isRunning, !isStopping else { return }
        if isMeasuringBaseline {
            task?.cancel()
            task = nil
            activeRunID = nil
            isMeasuringBaseline = false
            isRunning = false
            isStopping = false
            phase = .idle
            activity = ""
            return
        }
        let runID = activeRunID
        let provider = activeProvider
        let managedTunnel = provider?.managesSystemTunnel ?? false

        stopReasonPending = reason
        isStopping = true
        let previousWork = task
        previousWork?.cancel()
        task = nil
        currentTarget = nil

        // Account for any remaining unrun targets immediately as canceled so invariant holds.
        let remaining = accounting.pending
        if remaining > 0 {
            accounting.canceled += remaining
        }
        stopReason = reason

        if !managedTunnel || !touchedTunnel || provider == nil {
            releaseTunnelOwnership()
            isRunning = false
            isStopping = false
            phase = .idle
            activeProvider = nil
            activeRunID = nil
            activity = reason.title
            onFinish?(false)
            return
        }

        phase = .disconnecting
        activity = "Closing tunnel…"
        teardownTask?.cancel()
        teardownTask = Task { [weak self] in
            guard let self else { return }
            // A vendor command can finish *after* Swift cancellation. Retire that
            // operation before the last disconnect, otherwise it may reopen the tunnel.
            await previousWork?.value
            guard self.activeRunID == runID, let provider else { return }
            let down = await self.disconnectAndVerify(provider, ignoreCancellation: true)
            guard self.activeRunID == runID else { return }
            if !down {
                let reason = self.disconnectFailure(provider)
                self.stopReason = reason
                self.errorMessage = reason.detail
            }
            self.releaseTunnelOwnership()
            self.activeProvider = nil
            self.activeRunID = nil
            self.isRunning = false
            self.isStopping = false
            self.phase = .idle
            self.activity = self.stopReason?.title ?? reason.title
            self.teardownTask = nil
            self.onFinish?(false)
        }
    }

    /// Awaits any in-flight teardown (useful for deterministic tests and clean resume).
    func waitForIdle() async {
        if let t = task { await t.value }
        if let td = teardownTask { await td.value }
    }

    private func finish(runID: UUID, completed: Bool, reason: SweepStopReason) {
        guard activeRunID == runID else { return }
        releaseTunnelOwnership()
        stopReason = reason
        isRunning = false
        isStopping = false
        phase = .idle
        currentTarget = nil
        activeProvider = nil
        activeRunID = nil
        task = nil
        activity = reason.title
        onFinish?(completed)
    }

    /// Measure the network with no tunnel up, so every route has a reference.
    func measureBaseline(probeHost: String, probeURL: String, options: SweepOptions) {
        guard !isRunning, !isStopping else { return }
        let runID = UUID()
        activeRunID = runID
        isMeasuringBaseline = true
        isRunning = true
        phase = .measuring
        activity = "Measuring this connection with no tunnel…"

        task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.activeRunID == runID {
                    self.isMeasuringBaseline = false
                    self.isRunning = false
                    self.isStopping = false
                    self.phase = .idle
                    self.activity = ""
                    self.activeRunID = nil
                    self.task = nil
                }
            }

            let ping = await Probes.ping(host: probeHost, count: options.pingCount,
                                         timeout: options.connectTimeout)
            var sample = BaselineSample(
                pingMs: ping?.avgMs, jitterMs: ping?.stddevMs, packetLoss: ping?.loss
            )
            if options.runFetchProbe && !Task.isCancelled {
                let fetch = await Probes.fetch(url: probeURL, timeout: 15)
                sample.fetchSeconds = fetch?.seconds
                sample.fetchSucceeded = fetch?.succeeded ?? false
            }
            if !Task.isCancelled && self.activeRunID == runID {
                self.baseline = sample
            }
        }
    }

    func clearResults() {
        guard !isRunning, !isStopping else { return }
        results = []
        accounting = .empty
        stopReason = nil
        errorMessage = nil
        activity = ""
        currentTarget = nil
    }

    // MARK: - The sweep

    private func recordResult(_ result: SweepResult, runID: UUID) {
        guard activeRunID == runID else { return }
        results.append(result)
        switch result.outcome {
        case .succeeded:
            accounting.succeeded += 1
        case .failed:
            accounting.failed += 1
        case .skipped:
            accounting.skipped += 1
        case .canceled:
            accounting.canceled += 1
        }
    }

    private func run(
        runID: UUID,
        provider: any VPNProvider,
        targets: [RouteTarget],
        options: SweepOptions,
        probeHost: String,
        probeURL: String
    ) async {
        // Stop may run on the main actor before this scheduled task starts.
        guard !Task.isCancelled, activeRunID == runID else { return }
        activeProvider = provider

        // Direct endpoint providers (e.g. Surfshark) probe cluster hostnames
        // directly without touching the OS tunnel or disconnecting an active VPN.
        if !provider.managesSystemTunnel {
            for (index, target) in targets.enumerated() {
                if Task.isCancelled || activeRunID != runID { return }
                currentTarget = target
                activity = "Checking \(index + 1) of \(targets.count) · \(target.location.city)"
                phase = .measuring

                var sample = await provider.probeDirectRoute(
                    target, options: options, probeHost: probeHost, probeURL: probeURL
                ) ?? {
                    var failed = SweepResult(target: target, verificationMode: .directReachability)
                    failed.outcome = .failed
                    failed.failureReason = "Probe returned no response for \(target.identifier)"
                    return failed
                }()

                if Task.isCancelled || activeRunID != runID { return }

                sample.verificationMode = .directReachability
                if sample.outcome != .skipped && sample.outcome != .canceled {
                    sample.outcome = sample.verdict == .failed ? .failed : .succeeded
                }
                recordResult(sample, runID: runID)

                if Task.isCancelled || activeRunID != runID { return }
                if directInterRouteDelay > 0, index < targets.count - 1 {
                    try? await Task.sleep(nanoseconds: UInt64(directInterRouteDelay * 1_000_000_000))
                }
            }

            guard !Task.isCancelled, activeRunID == runID else { return }
            finish(runID: runID, completed: true, reason: .completed)
            return
        }

        // Live-tunnel providers (Windscribe, ExpressVPN):
        // Start from a clean disconnected state before timing connects.
        phase = .disconnecting
        activity = "Checking tunnel state…"
        let initialState = await provider.tunnelState()
        if Task.isCancelled || activeRunID != runID { return }

        if initialState != .disconnected {
            activity = "Closing existing tunnel…"
            touchedTunnel = true
            await provider.disconnect()
            let settledDown = await waitForSettled(
                provider, target: .disconnected, timeout: 12, options: options
            )
            if Task.isCancelled || activeRunID != runID { return }
            if !settledDown {
                let state = await provider.tunnelState()
                if state != .disconnected {
                    let msg = "\(provider.displayName) still reports \(state.rawValue) and did not disconnect cleanly, so the sweep did not start."
                    errorMessage = msg
                    accounting.skipped += accounting.pending
                    finish(runID: runID, completed: false, reason: .disconnectFailed(msg))
                    return
                }
            }
        }

        var terminalAbort: SweepStopReason? = nil

        for (index, target) in targets.enumerated() {
            if Task.isCancelled || activeRunID != runID { return }

            currentTarget = target
            activity = "Route \(index + 1) of \(targets.count) · \(target.location.city)"
            phase = .connecting

            var result = SweepResult(target: target, verificationMode: .authenticatedTunnel)
            let outcome = await sweep(
                provider: provider, target: target,
                options: options, probeHost: probeHost,
                probeURL: probeURL, into: &result
            )

            if Task.isCancelled || activeRunID != runID { return }

            switch outcome {
            case .succeeded:
                result.outcome = result.verdict == .failed ? .failed : .succeeded
                recordResult(result, runID: runID)
            case .failed(let reason):
                result.failureReason = reason
                result.outcome = .failed
                recordResult(result, runID: runID)
            case .terminal(let stopReason):
                result.failureReason = stopReason.detail
                result.outcome = .failed
                recordResult(result, runID: runID)
                terminalAbort = stopReason
            }

            if terminalAbort != nil { break }

            phase = .cooling
            if options.cooldownSeconds > 0, index < targets.count - 1 {
                try? await Task.sleep(nanoseconds: UInt64(options.cooldownSeconds * 1_000_000_000))
            }
        }

        guard !Task.isCancelled, activeRunID == runID else { return }

        // Never leave the machine on a route the user did not pick.
        phase = .disconnecting
        activity = "Closing test tunnel…"
        let down = await disconnectAndVerify(provider)
        guard !Task.isCancelled, activeRunID == runID else { return }
        if !down { terminalAbort = disconnectFailure(provider) }
        if let abort = terminalAbort {
            let remaining = accounting.pending
            if remaining > 0 {
                accounting.skipped += remaining
            }
            errorMessage = abort.detail
            finish(runID: runID, completed: false, reason: abort)
            return
        }

        finish(runID: runID, completed: true, reason: .completed)
    }

    private func disconnectFailure(_ provider: any VPNProvider) -> SweepStopReason {
        let detail = "Could not confirm that \(provider.displayName) disconnected. Open that client and check its connection before trying again."
        return .disconnectFailed(detail)
    }

    private func disconnectAndVerify(_ provider: any VPNProvider, ignoreCancellation: Bool = false) async -> Bool {
        guard ignoreCancellation || !Task.isCancelled else { return false }
        await provider.disconnect()
        return await waitForSettled(provider, target: .disconnected, timeout: disconnectTimeout,
                                    options: SweepOptions(), ignoreCancellation: ignoreCancellation)
    }

    private enum SingleRouteOutcome {
        case succeeded
        case failed(String)
        case terminal(SweepStopReason)
    }

    private func classifyError(_ error: Error) -> SingleRouteOutcome {
        let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        if CLIOutput.isAuthUnavailableError(message) {
            return .terminal(.authUnavailable(message))
        }
        if CLIOutput.isDaemonUnavailableError(message) {
            return .terminal(.daemonUnavailable(message))
        }
        return .failed(message)
    }

    private func sweep(
        provider: any VPNProvider,
        target: RouteTarget,
        options: SweepOptions,
        probeHost: String,
        probeURL: String,
        into result: inout SweepResult
    ) async -> SingleRouteOutcome {

        do {
            try await provider.prepare(target)
        } catch is CancellationError {
            return .failed("Cancelled")
        } catch {
            return classifyError(error)
        }
        if Task.isCancelled { return .failed("Cancelled") }

        let started = Date()
        do {
            touchedTunnel = true
            try await provider.beginConnect(target)
        } catch is CancellationError {
            return .failed("Cancelled")
        } catch {
            result.connectSeconds = nil
            return classifyError(error)
        }
        if Task.isCancelled { return .failed("Cancelled") }

        let connected = await waitForSettled(
            provider, target: .connected, timeout: options.connectTimeout, options: options
        )
        if Task.isCancelled { return .failed("Cancelled") }

        if !connected {
            let state = await provider.tunnelState()
            result.connectSeconds = nil
            // Ensure a late-starting connect cannot bleed into the next target.
            if state != .disconnected {
                phase = .disconnecting
                guard await disconnectAndVerify(provider) else { return .terminal(disconnectFailure(provider)) }
            }
            return .failed("Did not connect within \(Int(options.connectTimeout))s (state: \(state.rawValue))")
        }

        result.connectSeconds = Date().timeIntervalSince(started)
        if Task.isCancelled { return .failed("Cancelled") }

        if options.settleSeconds > 0 {
            try? await Task.sleep(nanoseconds: UInt64(options.settleSeconds * 1_000_000_000))
        }
        if Task.isCancelled { return .failed("Cancelled") }

        phase = .measuring
        if let ping = await Probes.ping(host: probeHost, count: options.pingCount, timeout: 12) {
            result.pingMs = ping.received > 0 ? ping.avgMs : nil
            result.jitterMs = ping.stddevMs
            result.packetLoss = ping.loss
        }
        if Task.isCancelled { return .failed("Cancelled") }

        if options.runFetchProbe {
            let fetch = await Probes.fetch(url: probeURL, timeout: 20)
            result.fetchSeconds = fetch?.seconds
            result.fetchSucceeded = fetch?.succeeded ?? false
            result.exitIP = fetch?.exitIP
            result.exitCountry = fetch?.exitCountry
            if !result.fetchSucceeded {
                phase = .disconnecting
                guard await disconnectAndVerify(provider) else { return .terminal(disconnectFailure(provider)) }
                return .failed(result.pingMs == nil
                    ? "Tunnel came up but carried no traffic"
                    : "Tunnel answered ping but TLS page fetch failed")
            }
        } else {
            result.fetchSucceeded = result.pingMs != nil && (result.packetLoss ?? 1) < 1.0
            if !result.fetchSucceeded {
                phase = .disconnecting
                guard await disconnectAndVerify(provider) else { return .terminal(disconnectFailure(provider)) }
                return .failed("Tunnel came up but 100% of pings were lost")
            }
        }

        phase = .disconnecting
        guard await disconnectAndVerify(provider) else { return .terminal(disconnectFailure(provider)) }
        return .succeeded
    }

    // MARK: - Waiting

    /// Polls until the tunnel reports the state we want, or the deadline passes.
    ///
    /// Gives live VPN daemons a startup grace window before treating an initial
    /// `disconnected` state as a failed connect, and tolerates transient `unknown`
    /// CLI states during disconnect transitions so runs never cancel prematurely.
    private func waitForSettled(
        _ provider: any VPNProvider,
        target: TunnelState,
        timeout: Double,
        options: SweepOptions,
        ignoreCancellation: Bool = false
    ) async -> Bool {
        let clampedTimeout = max(0.5, timeout)
        let started = Date()
        let deadline = started.addingTimeInterval(clampedTimeout)
        let startupGrace = min(clampedTimeout * 0.5, 4.0)
        var sawTransition = false
        var consecutiveDisconnectedAfterTransition = 0
        var consecutiveUnknown = 0
        var retriedDisconnect = false

        while Date() < deadline {
            if !ignoreCancellation && Task.isCancelled { return false }
            let state = await provider.tunnelState()
            if !ignoreCancellation && Task.isCancelled { return false }

            if state == target { return true }

            if state == .unknown {
                consecutiveUnknown += 1
                let elapsed = Date().timeIntervalSince(started)
                if consecutiveUnknown >= 12 && elapsed >= min(clampedTimeout * 0.5, 4.0) {
                    return false
                }
            } else {
                consecutiveUnknown = 0
            }

            if target == .connected {
                if state == .connecting || state == .disconnecting {
                    sawTransition = true
                    consecutiveDisconnectedAfterTransition = 0
                } else if state == .disconnected {
                    let elapsed = Date().timeIntervalSince(started)
                    if sawTransition {
                        // Daemon started connecting and then fell back to Disconnected.
                        consecutiveDisconnectedAfterTransition += 1
                        if consecutiveDisconnectedAfterTransition >= 2 {
                            return false
                        }
                    } else if elapsed >= startupGrace {
                        // Never left Disconnected even after startup grace window.
                        return false
                    }
                }
            } else if target == .disconnected {
                // If still connected halfway through disconnect wait, re-issue disconnect once.
                let elapsed = Date().timeIntervalSince(started)
                if !retriedDisconnect && state == .connected && elapsed >= clampedTimeout * 0.45 {
                    retriedDisconnect = true
                    await provider.disconnect()
                }
            }

            try? await Task.sleep(nanoseconds: UInt64(max(0.02, pollInterval) * 1_000_000_000))
        }
        return false
    }
}
