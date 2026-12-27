import AppKit
import Combine
import Foundation
import SwiftUI

@main
struct RouteSweepApp: App {
    @NSApplicationDelegateAdaptor(RouteSweepAppDelegate.self) var appDelegate
    @StateObject private var state: AppState

    private static let isAcceptanceMode = CommandLine.arguments.contains("--acceptance-fixture")

    init() {
        if Self.isAcceptanceMode {
            let isoSuite = "com.routesweep.acceptance.bootstrap.\(ProcessInfo.processInfo.processIdentifier)"
            let isoDefaults = UserDefaults(suiteName: isoSuite) ?? UserDefaults()
            _state = StateObject(wrappedValue: AppState(defaults: isoDefaults, skipSystemVPNProbe: true))
        } else {
            _state = StateObject(wrappedValue: AppState())
        }
    }

    var body: some Scene {
        WindowGroup("RouteSweep: find the VPN route that survives") {
            if Self.isAcceptanceMode {
                Color.clear.frame(width: 1, height: 1)
            } else {
                ContentView()
                    .environmentObject(state)
                    .background(HoveringGlassWindowAccessor())
            }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Run Sweep") { state.requestStartSweep() }
                    .keyboardShortcut("r", modifiers: [.command])
                    .disabled(state.engine.isRunning || state.engine.isStopping || state.targets.isEmpty || !state.status.isDrivable)
                Button("Stop Sweep") { state.stopSweep() }
                    .keyboardShortcut(".", modifiers: [.command])
                    .disabled(!state.engine.isRunning)
            }
        }
    }
}

@MainActor
final class RouteSweepAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let owner = SweepEngine.tunnelOwner else { return .terminateNow }
        owner.stop()
        Task { @MainActor in
            await owner.waitForIdle()
            // If cleanup failed, keep the warning visible. A second explicit
            // quit can leave the connection under the VPN client's control.
            if case .disconnectFailed = owner.stopReason {
                sender.reply(toApplicationShouldTerminate: false)
            } else {
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.contains("--acceptance-fixture") else { return }
        for win in NSApp.windows { win.orderOut(nil) }
        Task { @MainActor in
            let exitCode = await RouteSweepAcceptanceRunner.run(arguments: CommandLine.arguments)
            exit(exitCode)
        }
    }
}

// MARK: - Isolated Packaged-App Acceptance Harness (Zero Real VPN / Zero Network / Isolated Defaults)

@MainActor
enum RouteSweepAcceptanceRunner {
    private struct CheckRecord: Codable {
        let id: String
        let passed: Bool
        let detail: String
    }

    private struct AcceptanceReport: Codable {
        let app: String
        let phase: String
        let fixturePath: String
        let defaultsSuite: String
        let passed: Bool
        let checks: [CheckRecord]
        let screenshots: [String]
    }

    private final class FixtureDirectProvider: VPNProvider, @unchecked Sendable {
        let kind: ProviderKind = .surfshark
        let displayName = "Surfshark"
        let managesSystemTunnel = false

        var catalogToReturn: CatalogLoadResult
        var probeDelayLastNs: UInt64 = 0
        var lastTargetID: String?
        var perTargetDelayNs: UInt64 = 0
        var failTargetID: String?
        var onProbeCompleted: (@Sendable (String) -> Void)?

        init(catalog: CatalogLoadResult) {
            self.catalogToReturn = catalog
        }

        func probeStatus() async -> ProviderStatus {
            ProviderStatus(
                cliPath: nil,
                installed: true,
                loggedIn: true,
                detail: "Direct check (isolated acceptance fixture)",
                tunnel: .disconnected,
                publicIP: nil,
                advisory: nil,
                appVersion: "fixture-1.0",
                appPath: nil,
                cliState: .verified
            )
        }

        func loadLocations() async -> [VPNLocation] { catalogToReturn.locations }
        func loadCatalog() async -> CatalogLoadResult { catalogToReturn }

        func protocolOptions() async -> [ProtocolOption] {
            await SurfsharkProvider().protocolOptions()
        }

        func prepare(_ target: RouteTarget) async throws {}
        func beginConnect(_ target: RouteTarget) async throws {}
        func disconnect() async {}
        func tunnelState() async -> TunnelState { .disconnected }

        func probeDirectRoute(
            _ target: RouteTarget,
            options: SweepOptions,
            probeHost: String,
            probeURL: String
        ) async -> SweepResult? {
            if perTargetDelayNs > 0 {
                try? await Task.sleep(nanoseconds: perTargetDelayNs)
            }
            if let lastID = lastTargetID, target.id == lastID, probeDelayLastNs > 0 {
                try? await Task.sleep(nanoseconds: probeDelayLastNs)
            }
            if Task.isCancelled { return nil }
            onProbeCompleted?(target.id)
            if let failID = failTargetID, target.id == failID {
                var r = SweepResult(target: target, verificationMode: .directReachability)
                r.outcome = .failed
                r.failureReason = "Simulated probe timeout"
                return r
            }
            var r = SweepResult(target: target, verificationMode: .directReachability)
            r.connectSeconds = 0.09
            r.pingMs = 42.0
            r.jitterMs = 1.5
            r.packetLoss = 0.0
            r.directReachable = true
            r.outcome = .succeeded
            r.exitIP = "198.51.100.10"
            r.exitCountry = target.location.countryCode
            return r
        }
    }

    private final class StubUnavailableProvider: VPNProvider, @unchecked Sendable {
        let kind: ProviderKind
        var displayName: String { kind.displayName }
        let managesSystemTunnel = true
        init(kind: ProviderKind) { self.kind = kind }
        func probeStatus() async -> ProviderStatus { .unavailable }
        func loadLocations() async -> [VPNLocation] { [] }
        func loadCatalog() async -> CatalogLoadResult {
            CatalogLoadResult(
                locations: [],
                metadata: CatalogMetadata(
                    source: .unavailable,
                    loadedAt: Date(),
                    totalServers: 0,
                    standardServers: 0,
                    staticServers: 0,
                    cityCount: 0,
                    countryCount: 0,
                    note: "Stub",
                    state: .failed("Stub")
                )
            )
        }
        func protocolOptions() async -> [ProtocolOption] { [] }
        func prepare(_ target: RouteTarget) async throws {}
        func beginConnect(_ target: RouteTarget) async throws {}
        func disconnect() async {}
        func tunnelState() async -> TunnelState { .disconnected }
    }

    private struct SyntheticFixtureTrustVerifier: CodeTrustVerifying {
        let allowedRoots: [String]
        func verify(cliPath: String, bundlePath: String, policy: VendorSigningPolicy) -> CodeTrustOutcome {
            let normBundle = URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath().standardizedFileURL.path
            let okRoot = allowedRoots.contains { root in
                let nr = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
                return normBundle.hasPrefix(nr.hasSuffix("/") ? nr : nr + "/")
            }
            guard okRoot else { return .rejected("Synthetic verifier rejected root outside fixture") }
            return .trusted(signingIdentifier: policy.expectedBundleIDs.first, teamID: policy.expectedTeamIDs.first)
        }
    }

    private static let fixtureWindscribePolicy = VendorSigningPolicy(
        expectedTeamIDs: VendorSigningPolicy.windscribe.expectedTeamIDs,
        expectedBundleIDs: VendorSigningPolicy.windscribe.expectedBundleIDs,
        expectedCLINames: VendorSigningPolicy.windscribe.expectedCLINames,
        allowedRelativeSubdirs: VendorSigningPolicy.defaultAllowedSubdirs
    )

    private static func argValue(_ flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func createMockAppBundle(
        in rootDir: URL,
        appName: String,
        bundleID: String,
        version: String,
        cliRelativePath: String
    ) throws -> String {
        let appURL = rootDir.appendingPathComponent(appName, isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let cliURL = contents.appendingPathComponent(cliRelativePath)
        try FileManager.default.createDirectory(at: cliURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": appName.replacingOccurrences(of: ".app", with: ""),
            "CFBundleShortVersionString": version
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        try "#!/bin/sh\nexit 0\n".write(to: cliURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliURL.path)
        return cliURL.path
    }

    private static func captureWindow(_ win: NSWindow, to url: URL) async -> Bool {
        let number = String(win.windowNumber)
        guard let output = try? await ProcessRunner.run("/usr/sbin/screencapture", ["-x", "-o", "-l", number, url.path], timeout: 10),
              !output.timedOut, !output.cancelled, output.exitCode == 0 else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func waitUntilIdle(_ engine: SweepEngine, maxSeconds: Double = 6.0) async -> Bool {
        let deadline = Date().addingTimeInterval(maxSeconds)
        while engine.isRunning || engine.isStopping {
            if Date() >= deadline { return false }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return true
    }

    static func run(arguments: [String]) async -> Int32 {
        guard let fixturePath = argValue("--acceptance-fixture", in: arguments),
              let suiteName = argValue("--defaults-suite", in: arguments),
              let outPath = argValue("--acceptance-out", in: arguments) else {
            fputs("Missing required flags: --acceptance-fixture, --defaults-suite, --acceptance-out\n", stderr)
            return 2
        }
        let phase = argValue("--phase", in: arguments) ?? "primary"
        let workDirPath = argValue("--work-dir", in: arguments)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("rs-acc-\(ProcessInfo.processInfo.processIdentifier)").path
        let shotsDirPath = argValue("--screenshots-dir", in: arguments)

        // Acceptance is a disposable test harness, not a way to delete or
        // overwrite arbitrary directories, preferences or previous reports.
        let outputURL = URL(fileURLWithPath: outPath)
        let fm = FileManager.default
        guard (phase == "primary" || phase == "relaunch"),
              (suiteName.hasPrefix("com.routesweep.acceptance.") || suiteName.hasPrefix("com.dot.adversarial.")),
              !fm.fileExists(atPath: outputURL.path),
              (try? outputURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
            fputs("Refusing non-isolated acceptance preferences, phase or existing report.\n", stderr)
            return 2
        }
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fputs("Could not create isolated UserDefaults suite\n", stderr)
            return 2
        }

        var checks: [CheckRecord] = []
        var screenshots: [String] = []
        func record(_ id: String, _ ok: Bool, _ detail: String) {
            checks.append(CheckRecord(id: id, passed: ok, detail: detail))
        }

        guard let rawFixture = try? Data(contentsOf: URL(fileURLWithPath: fixturePath)),
              let rootObj = try? JSONSerialization.jsonObject(with: rawFixture) as? [String: Any],
              let ssObj = rootObj["surfshark"] as? [String: Any],
              let clustersObj = ssObj["clustersJson"],
              let clustersData = try? JSONSerialization.data(withJSONObject: clustersObj) else {
            record("fixture_load", false, "Failed to read parity fixture at \(fixturePath)")
            writeReport(outPath: outPath, phase: phase, fixturePath: fixturePath, suiteName: suiteName, checks: checks, screenshots: screenshots)
            return 1
        }

        let ssLocs = SurfsharkProvider.parseClusters(data: clustersData)
        let ssMeta = SurfsharkProvider.buildMetadata(for: ssLocs, source: .installedApp, note: "Parity fixture")
        let ssCatalog = CatalogLoadResult(locations: ssLocs, metadata: ssMeta)

        let expectedClusters = (ssObj["expectedClusterCount"] as? Int) ?? -1
        let expectedStd = (ssObj["expectedStandardCount"] as? Int) ?? -1
        let expectedStatic = (ssObj["expectedStaticCount"] as? Int) ?? -1
        let expectedCities = (ssObj["expectedCityCount"] as? Int) ?? -1
        record(
            "fixture_surfshark_counts",
            ssLocs.count == expectedClusters && ssMeta.standardServers == expectedStd && ssMeta.staticServers == expectedStatic && ssMeta.cityCount == expectedCities,
            "clusters=\(ssLocs.count)/\(expectedClusters), std=\(ssMeta.standardServers)/\(expectedStd), static=\(ssMeta.staticServers)/\(expectedStatic), cities=\(ssMeta.cityCount)/\(expectedCities)"
        )

        let workURL = URL(fileURLWithPath: workDirPath, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        let temporaryRoots = [
            fm.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath().path,
            URL(fileURLWithPath: "/private/tmp", isDirectory: true).standardizedFileURL.resolvingSymlinksInPath().path
        ]
        let marker = workURL.appendingPathComponent(".dot-acceptance-owner")
        do {
            guard temporaryRoots.contains(where: { workURL.path.hasPrefix($0 + "/") }) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            if phase == "primary" {
                try fm.createDirectory(at: workURL, withIntermediateDirectories: true)
                guard try fm.contentsOfDirectory(atPath: workURL.path).isEmpty else {
                    throw CocoaError(.fileWriteFileExists)
                }
                try Data(suiteName.utf8).write(to: marker, options: .withoutOverwriting)
            } else {
                guard try Data(contentsOf: marker) == Data(suiteName.utf8),
                      try containsNoSymlinks(workURL) else {
                    throw CocoaError(.fileReadNoPermission)
                }
            }
        } catch {
            record("isolated_work_dir", false, "Refusing a nonempty, non-temporary or unowned test directory; nothing was cleared.")
            writeReport(outPath: outPath, phase: phase, fixturePath: fixturePath, suiteName: suiteName, checks: checks, screenshots: screenshots)
            return 2
        }
        let appsA = workURL.appendingPathComponent("AppsA", isDirectory: true)
        let appsB = workURL.appendingPathComponent("AppsB", isDirectory: true)
        let untrustedDir = workURL.appendingPathComponent("Untrusted", isDirectory: true)

        if phase == "relaunch" {
            // Verify CLI moved path persisted & validates cleanly across actual process relaunch (using isolated fixture trust verifier)
            let synthVerifier = SyntheticFixtureTrustVerifier(allowedRoots: [appsA.path, appsB.path])
            let res = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: fixtureWindscribePolicy,
                appNames: ["Windscribe"],
                trustedAppRoots: [appsA.path, appsB.path],
                useWorkspaceLookup: false,
                defaults: defaults,
                trustVerifier: synthVerifier
            )
            let movedExpected = appsB.appendingPathComponent("Windscribe.app").resolvingSymlinksInPath().path
            record(
                "A4_relaunch_cli_persisted",
                res.state == .verified && res.appVersion == "2.26.0" && (res.bundlePath?.hasPrefix(movedExpected) == true),
                "state=\(res.state.rawValue), version=\(res.appVersion ?? "nil"), bundle=\(res.bundlePath ?? "nil")"
            )

            // Verify persisted user selection survived actual process relaunch
            let fakeSurf = FixtureDirectProvider(catalog: ssCatalog)
            let state = AppState(
                defaults: defaults,
                providerOverrides: [
                    .surfshark: fakeSurf,
                    .windscribe: StubUnavailableProvider(kind: .windscribe),
                    .expressvpn: StubUnavailableProvider(kind: .expressvpn)
                ],
                skipSystemVPNProbe: true
            )
            state.uiMode = .advanced
            await state.refreshAll()
            record(
                "A4_relaunch_selection_persisted",
                state.selectedKeys == Set(["de-fra.prod.surfshark.com"]),
                "selectedKeys=\(Array(state.selectedKeys).sorted())"
            )

            let wroteReport = writeReport(outPath: outPath, phase: phase, fixturePath: fixturePath, suiteName: suiteName, checks: checks, screenshots: screenshots)
            return wroteReport && checks.allSatisfy(\.passed) ? 0 : 1
        }

        // Primary phase: mount real ContentView inside an actual NSWindow
        let fakeSurf = FixtureDirectProvider(catalog: ssCatalog)
        let state = AppState(
            defaults: defaults,
            providerOverrides: [
                .surfshark: fakeSurf,
                .windscribe: StubUnavailableProvider(kind: .windscribe),
                .expressvpn: StubUnavailableProvider(kind: .expressvpn)
            ],
            skipSystemVPNProbe: true
        )
        state.uiMode = .simple
        await state.refreshAll()

        NSApp.setActivationPolicy(.regular)
        let hostView = ContentView().environmentObject(state)
        let win = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 1200, height: 780),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.title = "RouteSweep Acceptance"
        win.contentView = NSHostingView(rootView: hostView)
        win.orderFrontRegardless()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        win.displayIfNeeded()
        try? await Task.sleep(nanoseconds: 500_000_000)

        // Verify Simple mode beginner copy has no misleading 'protocol test' wording on Surfshark direct options
        let directTitles = state.protocols.filter { $0.availability == .directReachable }.map { $0.title.lowercased() }
        let noMisleadingProtocolClaim = !directTitles.contains { $0.contains("protocol test") }
        record("UI_direct_honest_labels", noMisleadingProtocolClaim, "directTitles=\(directTitles)")

        // A1: Delayed last result, NO Stop -> Completed observed ONCE and final count includes delayed last result
        state.uiMode = .advanced
        state.granularity = .city
        state.selectedKeys = Set(["DE|Frankfurt", "TR|Istanbul", "NL|Amsterdam"])
        state.selectedProtocols = ["dausos"]
        let plannedA1 = state.targets
        fakeSurf.perTargetDelayNs = 30_000_000
        fakeSurf.lastTargetID = plannedA1.last?.id
        fakeSurf.probeDelayLastNs = 350_000_000

        var completedTransitions = 0
        var cancellables = Set<AnyCancellable>()
        state.engine.$stopReason.sink { reason in
            if reason == .completed { completedTransitions += 1 }
        }.store(in: &cancellables)

        state.startSweep()
        let idleA1 = await waitUntilIdle(state.engine, maxSeconds: 6.0)
        try? await Task.sleep(nanoseconds: 100_000_000)
        let acctA1 = state.engine.accounting
        let includesDelayedLast = plannedA1.last.map { last in state.engine.results.contains { $0.target.id == last.id } } ?? false
        record(
            "A1_delayed_last_normal_completion",
            idleA1 && state.engine.stopReason == .completed && completedTransitions == 1 && state.engine.results.count == 3 && includesDelayedLast && acctA1.scheduled == 3 && acctA1.succeeded == 3 && acctA1.isBalanced && !state.engine.isRunning && !state.engine.isStopping,
            "idle=\(idleA1), stopReason=\(String(describing: state.engine.stopReason)), completedTransitions=\(completedTransitions), results=\(state.engine.results.count), includesDelayedLast=\(includesDelayedLast), acct=\(acctA1)"
        )

        // Capture screenshots of actual packaged RouteSweep candidate
        if let shotsDirPath {
            let shotsURL = URL(fileURLWithPath: shotsDirPath, isDirectory: true)
            try? FileManager.default.createDirectory(at: shotsURL, withIntermediateDirectories: true)

            let presets: [(String, UIMode, NSAppearance.Name, NSSize)] = [
                ("rs_pass4_simple_light_1200x780.png", .simple, .aqua, NSSize(width: 1200, height: 780)),
                ("rs_pass4_simple_dark_1200x780.png", .simple, .darkAqua, NSSize(width: 1200, height: 780)),
                ("rs_pass4_simple_light_900x700.png", .simple, .aqua, NSSize(width: 900, height: 700)),
                ("rs_pass4_advanced_dark_1200x780.png", .advanced, .darkAqua, NSSize(width: 1200, height: 780)),
                ("rs_pass4_advanced_light_900x700.png", .advanced, .aqua, NSSize(width: 900, height: 700)),
            ]
            for (name, mode, appName, size) in presets {
                state.uiMode = mode
                win.appearance = NSAppearance(named: appName)
                win.setContentSize(size)
                win.orderFrontRegardless()
                win.displayIfNeeded()
                try? await Task.sleep(nanoseconds: 350_000_000)
                let dst = shotsURL.appendingPathComponent(name)
                if await captureWindow(win, to: dst) {
                    screenshots.append(dst.path)
                }
            }
        }

        // A2: Explicit Stop -> Cancelled ONCE, zero late callbacks, zero retained locks, immediate new run succeeds
        state.uiMode = .advanced
        state.granularity = .datacenter
        state.selectedKeys = Set(ssLocs.map(\.id))
        state.selectedProtocols = ["dausos"]
        fakeSurf.lastTargetID = nil
        fakeSurf.probeDelayLastNs = 0
        fakeSurf.perTargetDelayNs = 1_200_000_000

        var cancelledTransitions = 0
        cancellables.removeAll()
        state.engine.$stopReason.sink { reason in
            if reason == .userCancelled { cancelledTransitions += 1 }
        }.store(in: &cancellables)

        state.startSweep()
        try? await Task.sleep(nanoseconds: 140_000_000)
        state.stopSweep()
        let idleA2 = await waitUntilIdle(state.engine, maxSeconds: 4.0)
        let countAtStop = state.engine.results.count
        let acctAtStop = state.engine.accounting
        try? await Task.sleep(nanoseconds: 300_000_000)
        let noLateCallbacks = state.engine.results.count == countAtStop
        let noLocks = !state.engine.isRunning && !state.engine.isStopping

        // Immediate new run
        fakeSurf.perTargetDelayNs = 20_000_000
        state.granularity = .city
        state.selectedKeys = Set(["DE|Frankfurt", "TR|Istanbul"])
        state.startSweep()
        let idleResume = await waitUntilIdle(state.engine, maxSeconds: 4.0)
        let resumedOK = idleResume && state.engine.stopReason == .completed && state.engine.results.count == 2 && state.engine.accounting.succeeded == 2
        record(
            "A2_explicit_stop_zero_late_and_resume",
            idleA2 && cancelledTransitions == 1 && noLateCallbacks && noLocks && acctAtStop.canceled > 0 && acctAtStop.isBalanced && resumedOK,
            "idleStop=\(idleA2), cancelTransitions=\(cancelledTransitions), countAtStop=\(countAtStop), noLate=\(noLateCallbacks), noLocks=\(noLocks), acctAtStop=\(acctAtStop), resumedOK=\(resumedOK)"
        )

        // A3: Timeout/partial results + failed catalog (explicit error, NOT '0 servers') + selection preserved
        let partialTargets = state.targets
        fakeSurf.failTargetID = partialTargets.last?.id
        state.startSweep()
        let idleA3 = await waitUntilIdle(state.engine, maxSeconds: 4.0)
        let acctA3 = state.engine.accounting
        fakeSurf.failTargetID = nil

        state.granularity = .datacenter
        state.selectedKeys = Set(["de-fra.prod.surfshark.com"])
        state.savePersistedSelection()
        fakeSurf.catalogToReturn = CatalogLoadResult(
            locations: [],
            metadata: CatalogMetadata(
                source: .unavailable,
                loadedAt: Date(),
                totalServers: 0,
                standardServers: 0,
                staticServers: 0,
                cityCount: 0,
                countryCount: 0,
                note: "Simulated offline catalog failure",
                state: .failed("Simulated offline catalog failure")
            )
        )
        await state.refreshAll()
        let failedCatalogExplicit = state.catalogMetadata.state.isFailure && (state.banner?.contains("Simulated offline catalog failure") == true)
        let selectionPreservedOnFail = state.selectedKeys == Set(["de-fra.prod.surfshark.com"])
        record(
            "A3_timeout_partial_and_failed_catalog",
            idleA3 && acctA3.scheduled == 2 && acctA3.succeeded == 1 && acctA3.failed == 1 && acctA3.isBalanced && failedCatalogExplicit && selectionPreservedOnFail,
            "acctPartial=\(acctA3), failedCatalogExplicit=\(failedCatalogExplicit), banner=\(state.banner ?? "nil"), preservedKeys=\(Array(state.selectedKeys))"
        )

        // A4: Real Security.framework fail-closed checks + synthetic CLI relocation (sets up state for --phase relaunch)
        do {
            try FileManager.default.createDirectory(at: appsA, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: appsB, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: untrustedDir, withIntermediateDirectories: true)

            let spoofCLI = try createMockAppBundle(
                in: appsA,
                appName: "Windscribe.app",
                bundleID: "com.windscribe.client",
                version: "2.25.8",
                cliRelativePath: "MacOS/windscribe-cli"
            )
            let unexpectedExec = appsA.appendingPathComponent("Windscribe.app/Contents/MacOS/unexpected-helper")
            try "#!/bin/sh\nexit 0\n".write(to: unexpectedExec, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: unexpectedExec.path)

            let evilCLI = untrustedDir.appendingPathComponent("windscribe-cli")
            try "#!/bin/sh\nexit 0\n".write(to: evilCLI, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: evilCLI.path)

            // Production Security.framework MUST reject unsigned spoofed bundle with real CFBundleIdentifier
            let realSecSpoofCheck = VPNClientLocator.validateOfficialCLIPath(
                spoofCLI,
                policy: .windscribe,
                trustedAppRoots: [appsA.path, appsB.path]
            )
            // Even with synthetic verifier, unexpected executable name inside bundle MUST be rejected
            let synthVerifier = SyntheticFixtureTrustVerifier(allowedRoots: [appsA.path, appsB.path])
            let unexpectedCheck = VPNClientLocator.validateOfficialCLIPath(
                unexpectedExec.path,
                policy: fixtureWindscribePolicy,
                trustedAppRoots: [appsA.path, appsB.path],
                trustVerifier: synthVerifier
            )
            let evilCheck = VPNClientLocator.validateOfficialCLIPath(
                evilCLI.path,
                policy: fixtureWindscribePolicy,
                trustedAppRoots: [appsA.path, appsB.path],
                trustVerifier: synthVerifier
            )

            // Synthetic relocation + version bump (using isolated fixture trust verifier)
            let initialRes = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: fixtureWindscribePolicy,
                appNames: ["Windscribe"],
                trustedAppRoots: [appsA.path, appsB.path],
                useWorkspaceLookup: false,
                defaults: defaults,
                trustVerifier: synthVerifier
            )
            try FileManager.default.removeItem(at: appsA.appendingPathComponent("Windscribe.app"))
            _ = try createMockAppBundle(
                in: appsB,
                appName: "Windscribe.app",
                bundleID: "com.windscribe.client",
                version: "2.26.0",
                cliRelativePath: "MacOS/windscribe-cli"
            )
            let movedRes = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: fixtureWindscribePolicy,
                appNames: ["Windscribe"],
                trustedAppRoots: [appsA.path, appsB.path],
                useWorkspaceLookup: false,
                defaults: defaults,
                trustVerifier: synthVerifier
            )
            record(
                "A4_cli_relocation_and_fail_closed",
                realSecSpoofCheck.state == .untrustedPathRejected
                    && unexpectedCheck.state == .untrustedPathRejected
                    && evilCheck.state == .untrustedPathRejected
                    && initialRes.state == .verified && initialRes.appVersion == "2.25.8"
                    && movedRes.state == .recoveredAfterMove && movedRes.appVersion == "2.26.0",
                "realSecSpoof=\(realSecSpoofCheck.state.rawValue), unexpected=\(unexpectedCheck.state.rawValue), evil=\(evilCheck.state.rawValue), initial=\(initialRes.state.rawValue)@\(initialRes.appVersion ?? "nil"), moved=\(movedRes.state.rawValue)@\(movedRes.appVersion ?? "nil")"
            )
        } catch {
            record("A4_cli_relocation_and_fail_closed", false, "Exception: \(error)")
        }

        // A5: Standalone semantic parsers & malformed/unsupported safety checks in packaged binary
        let notConnState = TunnelState.parse("Not connected")
        let evErrLocs = ExpressVPNProvider.parseRegions("Error: daemon not running\nPlease sign in to ExpressVPN\nUsage: expressvpnctl get regions\n")
        let wsErrLocs = WindscribeProvider.parseLocationsFromCLIText("Warning - daemon not ready\n2026-12-22 - connection failed\n")
        let badPorts = CLIOutput.parsePortList("Error 404: invalid protocol on v2.25.8")
        let goodPorts = CLIOutput.parsePortList("443, 80, 53, 123, 1194, 65142")
        let bogusTarget = RouteTarget(
            provider: .surfshark,
            location: ssLocs[0],
            identifier: ssLocs[0].connectIdentifier,
            proto: "bogusproto",
            port: nil
        )
        let bogusRes = await SurfsharkProvider().probeDirectRoute(
            bogusTarget,
            options: SweepOptions(),
            probeHost: "1.1.1.1",
            probeURL: "https://example.invalid"
        )
        record(
            "A5_parser_honesty_and_unsupported_proto",
            notConnState == .disconnected
                && evErrLocs.isEmpty
                && wsErrLocs.isEmpty
                && badPorts.isEmpty
                && goodPorts == [443, 80, 53, 123, 1194, 65142]
                && bogusRes?.outcome == .skipped,
            "notConn=\(notConnState.rawValue), evErr=\(evErrLocs.count), wsErr=\(wsErrLocs.count), badPorts=\(badPorts.count), goodPorts=\(goodPorts.count), bogusOutcome=\(String(describing: bogusRes?.outcome))"
        )

        win.orderOut(nil)
        win.contentView = nil
        win.close()
        defaults.synchronize()
        let wroteReport = writeReport(outPath: outPath, phase: phase, fixturePath: fixturePath, suiteName: suiteName, checks: checks, screenshots: screenshots)
        return wroteReport && checks.allSatisfy(\.passed) ? 0 : 1
    }

    private static func containsNoSymlinks(_ root: URL) throws -> Bool {
        guard let children = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]
        ) else { return false }
        for case let child as URL in children {
            guard try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { return false }
        }
        return true
    }

    @discardableResult
    private static func writeReport(
        outPath: String,
        phase: String,
        fixturePath: String,
        suiteName: String,
        checks: [CheckRecord],
        screenshots: [String]
    ) -> Bool {
        let report = AcceptanceReport(
            app: "RouteSweep",
            phase: phase,
            fixturePath: fixturePath,
            defaultsSuite: suiteName,
            passed: checks.allSatisfy(\.passed),
            checks: checks,
            screenshots: screenshots
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(report)
            try data.write(to: URL(fileURLWithPath: outPath), options: .withoutOverwriting)
            return true
        } catch {
            fputs("Could not write a new acceptance report.\n", stderr)
            return false
        }
    }
}
