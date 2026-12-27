import Foundation
import Combine
import Darwin

// This fixture has no transport, no vendor executable and no system tunnel.
// Any unexpected tunnel operation terminates the test.
private struct Fixture: VPNProvider {
    let kind: ProviderKind
    var displayName: String { "Fixture" }
    let locations: [VPNLocation]
    var managesSystemTunnel: Bool = false
    var ports = [443, 8443]
    func probeStatus() async -> ProviderStatus {
        .init(cliPath: nil, installed: true, loggedIn: true, detail: "Fixture", tunnel: .disconnected)
    }
    func loadLocations() async -> [VPNLocation] { locations }
    func protocolOptions() async -> [ProtocolOption] {
        [.init(id: "fixture", title: "Test", note: "", ports: ports, availability: .directReachable)]
    }
    func beginConnect(_ target: RouteTarget) async throws { fatalError("unexpected tunnel connect") }
    func disconnect() async { fatalError("unexpected tunnel disconnect") }
    func tunnelState() async -> TunnelState { fatalError("unexpected tunnel state") }
    func probeDirectRoute(_ target: RouteTarget, options: SweepOptions, probeHost: String,
                          probeURL: String) async -> SweepResult? {
        var result = SweepResult(target: target, verificationMode: .directReachability)
        result.connectSeconds = 0.001
        result.pingMs = 1
        result.directReachable = true
        result.outcome = .succeeded
        return result
    }
}

private final class FixtureDefaults: UserDefaults {
    var selectionWrites = 0
    override func set(_ value: Any?, forKey key: String) {
        if key.hasPrefix("routesweep.selection.") { selectionWrites += 1 }
        super.set(value, forKey: key)
    }
}

private func check(_ value: Bool, _ why: String = "", line: Int = #line) {
    if !value {
        print("FAIL fixture line \(line): \(why)")
        exit(1)
    }
}

// Current resident size, not the process lifetime high-water mark printed by time -l.
private func residentKiB() -> UInt64 {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
    let capacity = Int(count)
    let code = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    check(code == KERN_SUCCESS)
    return info.resident_size / 1024
}

@main private enum Checks {
    @MainActor static func main() async {
        let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ROUTESWEEP_FIXTURE_HOME"]!).standardizedFileURL.resolvingSymlinksInPath()
        // Fail closed BEFORE accessing any app paths. Preferences and potential history/log roots are disposable.
        for kind in [FileManager.SearchPathDirectory.applicationSupportDirectory, .documentDirectory, .libraryDirectory] {
            let path = FileManager.default.urls(for: kind, in: .userDomainMask)[0].standardizedFileURL.resolvingSymlinksInPath().path
            check(path.hasPrefix(home.path + "/"), "Fixture requires an isolated Foundation home.")
        }
        let suite = "routeplan.fixture.\(UUID())", prefs = FixtureDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let locations = (0..<384).map { i in
            VPNLocation(id: "fixture-\(i)", city: "City \(i / 2)", node: "Node \(i)", country: "Fixture \(i / 48)",
                        countryCode: "XX", continent: "", isPremium: false)
        }
        func overrides(_ rows: [VPNLocation], _ ports: [Int] = [443,8443]) -> [ProviderKind:any VPNProvider] {
            Dictionary(uniqueKeysWithValues: ProviderKind.allCases.map { ($0, Fixture(kind: $0, locations: rows, ports: ports)) })
        }
        let state = AppState(defaults: prefs, providerOverrides: overrides(locations), skipSystemVPNProbe: true)
        state.uiMode = .advanced
        await state.refreshAll()
        state.selectedKeys = Set(locations.map(\.id))
        state.selectedPorts = [443,8443]
        let reference = state.planSummary
        check(reference.targets.count == 768)
        let ts = DispatchTime.now().uptimeNanoseconds, cpu = clock()
        var checksum = 0, sameBuffer = 0
        for i in 0..<32 {
            state.searchText = "irrelevant filter \(i)" // a real UI input, not a plan input
            let snapshot = state.planSummary
            checksum += snapshot.targets.count + state.targets.count + Int(state.estimatedSeconds)
            sameBuffer += reference.targets.withUnsafeBufferPointer { a in
                snapshot.targets.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress ? 1 : 0 }
            }
        }
        let wall = Double(DispatchTime.now().uptimeNanoseconds - ts) / 1e6
        let cpuMs = Double(clock() - cpu) * 1000 / Double(CLOCKS_PER_SEC)
        check(checksum == 32 * (768 + 768 + Int(768.0 * 2.2)))
        print(String(format: "384 locations; 768 routes; 96 plan reads; unchanged storage %d/32; wall %.3f ms; CPU %.3f ms; checksum %d", sameBuffer, wall, cpuMs, checksum))

        state.selectedKeys = []
        var keyWrites = 0
        let observer = state.$selectedKeys.dropFirst().sink { _ in keyWrites += 1 }
        prefs.selectionWrites = 0
        state.simpleCountries = Set(locations.map(\.country))
        let savesForEightCountries = prefs.selectionWrites
        let writesForEightCountries = keyWrites
        state.applySimpleCountries()
        let writesForUnchangedSelection = keyWrites - writesForEightCountries
        let savesForUnchangedSelection = prefs.selectionWrites - savesForEightCountries
        observer.cancel()
        check(state.selectedKeys == Set(locations.map(\.id)))
        print("Selection publications: \(writesForEightCountries) for eight countries, \(writesForUnchangedSelection) for unchanged reapply.")

        print("Preference saves: \(savesForEightCountries) for eight countries, \(savesForUnchangedSelection) for unchanged reapply.")

        // Selection, granularity, backend capability, catalog and protocol lists must all invalidate.
        state.selectedPorts = [443]
        check(state.targets.count == 384 && state.targets.allSatisfy { $0.port == 443 })
        state.selectedProtocols = []
        check(state.targets.isEmpty)
        state.selectedProtocols = ["fixture"]
        state.selectedKeys = ["fixture-0", "fixture-1"]
        check(Set(state.targets.map(\.location.id)) == ["fixture-0","fixture-1"])
        state.granularity = .city
        check(state.targets.count == 1)
        state.granularity = .datacenter
        check(state.targets.count == 2)
        var managed = Fixture(kind: .surfshark, locations: locations)
        managed.managesSystemTunnel = true
        state.providerOverrides[.surfshark] = managed
        check(state.targets.isEmpty)
        state.providerOverrides = overrides([locations[1]], [8443])
        await state.refreshAll()
        check(state.targets.count == 1 && state.targets[0].port == 8443 && state.targets[0].location.id == "fixture-1")

        // No real tunnel command can run. Check process-wide exclusion, immediate cancellation, release, and restart.
        let engine = state.engine, contender = SweepEngine(), targets = reference.targets
        var options = SweepOptions()
        options.randomizeOrder = false
        func start(_ e: SweepEngine, _ p: any VPNProvider) -> Bool {
            e.start(provider: p, targets: targets, options: options, probeHost: "", probeURL: "")
        }
        check(start(engine, managed))
        check(!start(contender, managed))
        engine.stop()
        check(engine.accounting.canceled == 768 && SweepEngine.tunnelOwner == nil)
        check(start(contender, managed))
        contender.stop()
        let direct = Fixture(kind: .surfshark, locations: [])
        engine.directInterRouteDelay = 0
        var idleRSS = [UInt64]()
        for _ in 0..<6 {
            check(start(engine, direct))
            await engine.waitForIdle()
            check(engine.results.map(\.id) == targets.map(\.id))
            check(engine.accounting.succeeded == 768 && engine.accounting.pending == 0 && !engine.isRunning)
            engine.clearResults()
            check(engine.results.isEmpty && engine.accounting == .empty)
            idleRSS.append(residentKiB())
        }
        print("Settled RSS after clearing six fake sweeps (KiB): \(idleRSS)")
        print("PASS dependency changes; exact order and complete accounting across 6 × 768 fake routes; immediate cancel, owner exclusion/release.")
        if writesForEightCountries != 1 || writesForUnchangedSelection != 0 {
            print("FAIL intermediate or redundant selections were published.")
        }
        if sameBuffer != 32 {
            print("FAIL unchanged plan rematerialized its nonempty route array.")
            exit(1)
        }
        check(writesForEightCountries == 1 && writesForUnchangedSelection == 0)
        check(savesForEightCountries == 1 && savesForUnchangedSelection == 0)
    }
}
