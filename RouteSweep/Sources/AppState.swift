import Foundation
import SwiftUI

/// How finely the server list is broken up. A city usually has several
/// datacenters behind it, and they do not fail together — sweeping each one
/// separately is often what finds the route that survives.
enum Granularity: String, CaseIterable, Identifiable {
    case city
    case datacenter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .city: return "One per city"
        case .datacenter: return "Every datacenter"
        }
    }
}

/// Which of the two interfaces is on screen. Simple is for someone who has
/// never had a reason to think about protocols or ports; it drives the same
/// engine, on settings chosen for them.
enum UIMode: String, CaseIterable, Identifiable {
    case simple
    case advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .simple: return "Simple"
        case .advanced: return "Advanced"
        }
    }
}

/// How much work the simple interface is allowed to do on the user's behalf.
/// Each one is a real preset over granularity, protocols, ports and probes.
enum SimpleDepth: String, CaseIterable, Identifiable {
    case quick
    case thorough
    case careful

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quick: return "Quick"
        case .thorough: return "Thorough"
        case .careful: return "Careful"
        }
    }

    var blurb: String {
        switch self {
        case .quick:
            return "One server per city, over the settings almost everything accepts. "
                + "Minutes rather than an hour."
        case .thorough:
            return "Every datacenter in the countries below, over both TCP and UDP. "
                + "This is what finds the routes the quick pass misses."
        case .careful:
            return "Everything Thorough does, plus a real page load through each tunnel. "
                + "Slower, and it is the one that catches a route which connects but carries nothing."
        }
    }
}

private let uiModeDefaultsKey = "routesweep.uiMode"

/// One selectable line in the server list. In city mode this stands for every
/// datacenter in that city; in datacenter mode for a single machine.
struct LocationRow: Identifiable, Hashable {
    let id: String
    let representative: VPNLocation
    let members: [VPNLocation]

    var nodeCount: Int { members.count }
    var isMultiNode: Bool { members.count > 1 }
    var country: String { representative.country }
    var flag: String? { representative.flag }
}

/// How location picks survive a change of granularity or interface mode.
/// Pure so the rule can be checked by `script/check_harness.py` and reused by
/// both list layouts.
enum RouteSelectionPolicy {
    static func cityKey(_ location: VPNLocation) -> String {
        "\(location.countryCode)|\(location.city)"
    }

    static func representativeDatacenterID(forCityKey key: String,
                                            locations: [VPNLocation]) -> String? {
        locations
            .filter { cityKey($0) == key }
            .sorted { ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node) }
            .first?.id
    }

    static func representativeDatacenterIDs(forCityKeys keys: Set<String>,
                                             locations: [VPNLocation]) -> Set<String> {
        Set(keys.compactMap { representativeDatacenterID(forCityKey: $0, locations: locations) })
    }

    static func allDatacenterIDs(forCityKeys keys: Set<String>,
                                 locations: [VPNLocation]) -> Set<String> {
        Set(locations.filter { keys.contains(cityKey($0)) }.map(\.id))
    }

    static func cityKeys(forDatacenterIDs ids: Set<String>,
                         locations: [VPNLocation]) -> Set<String> {
        Set(locations.filter { ids.contains($0.id) }.map(cityKey))
    }
}

@MainActor
final class AppState: ObservableObject {

    // MARK: Provider

    @Published var providerKind: ProviderKind = .surfshark {
        didSet {
            guard providerKind != oldValue else { return }
            resetForProviderChange()
        }
    }
    @Published private(set) var status: ProviderStatus = .unavailable
    @Published private(set) var providerStatuses: [ProviderKind: ProviderStatus] = [:]
    @Published private(set) var isRefreshing = false

    var providerManagesSystemTunnel: Bool { provider.managesSystemTunnel }

    var activeConnectedVPN: (kind: ProviderKind, status: ProviderStatus)? {
        for kind in ProviderKind.allCases {
            if let st = providerStatuses[kind], st.tunnel == .connected {
                return (kind, st)
            }
        }
        return nil
    }

    var detectedClientsCount: Int {
        ProviderKind.allCases.filter { providerStatuses[$0]?.installed == true }.count
    }

    // MARK: Locations

    @Published private(set) var locations: [VPNLocation] = []
    @Published var selectedKeys: Set<String> = []
    @Published var searchText: String = ""
    @Published var granularity: Granularity = .city {
        didSet {
            guard granularity != oldValue else { return }
            translateSelection(from: oldValue, to: granularity)
        }
    }

    private var suppressGranularityTranslation = false

    // MARK: Protocols

    @Published private(set) var protocols: [ProtocolOption] = []
    @Published var selectedProtocols: Set<String> = ["tcp"]
    @Published var selectedPorts: Set<Int> = [443]

    // MARK: Sweep settings

    @Published var options = SweepOptions()
    @Published var probeHost: String = "1.1.1.1"
    @Published var probeURL: String = "https://www.cloudflare.com/cdn-cgi/trace"

    // MARK: Messaging

    @Published var banner: String?

    // MARK: Interface mode

    @Published var uiMode: UIMode =
        UIMode(rawValue: UserDefaults.standard.string(forKey: uiModeDefaultsKey) ?? "") ?? .simple {
        didSet {
            guard uiMode != oldValue else { return }
            UserDefaults.standard.set(uiMode.rawValue, forKey: uiModeDefaultsKey)
            if uiMode == .advanced {
                enterAdvancedMode()
            } else {
                prepareSimpleMode()
            }
        }
    }

    /// Advanced is where individual datacenters are chosen. Open it on the
    /// datacenter list while keeping the exact route that was already picked
    /// (one representative per city) instead of dropping the selection.
    private func enterAdvancedMode() {
        guard granularity == .city else { return }
        let mapped = RouteSelectionPolicy.representativeDatacenterIDs(
            forCityKeys: selectedKeys, locations: locations)
        suppressGranularityTranslation = true
        granularity = .datacenter
        suppressGranularityTranslation = false
        if !selectedKeys.isEmpty { selectedKeys = mapped }
    }

    private func translateSelection(from oldGranularity: Granularity, to newGranularity: Granularity) {
        guard !suppressGranularityTranslation else { return }
        let oldKeys = selectedKeys
        guard !oldKeys.isEmpty else { return }
        if oldGranularity == .city && newGranularity == .datacenter {
            selectedKeys = RouteSelectionPolicy.allDatacenterIDs(
                forCityKeys: oldKeys, locations: locations)
        } else if oldGranularity == .datacenter && newGranularity == .city {
            selectedKeys = RouteSelectionPolicy.cityKeys(
                forDatacenterIDs: oldKeys, locations: locations)
        }
    }

    /// The countries the simple interface is pointed at, by display name.
    @Published var simpleCountries: Set<String> = [] {
        didSet {
            guard simpleCountries != oldValue else { return }
            applySimpleCountries()
        }
    }

    @Published var simpleDepth: SimpleDepth = .quick {
        didSet {
            guard simpleDepth != oldValue else { return }
            applySimplePreset()
        }
    }

    // MARK: - The written log

    static let keepLogDefaultsKey = "routesweep.keepLog"

    /// Whether a sweep should leave a markdown record of itself behind. Off by
    /// default: it writes a file outside the app, so it is the user's call.
    @Published var keepLog: Bool =
        UserDefaults.standard.bool(forKey: keepLogDefaultsKey) {
        didSet {
            guard keepLog != oldValue else { return }
            UserDefaults.standard.set(keepLog, forKey: Self.keepLogDefaultsKey)
        }
    }

    /// A spread of nearby and well-connected countries, used only until the
    /// user picks for themselves.
    static let starterCountries = [
        "Turkey", "United Arab Emirates", "Armenia", "Georgia",
        "Germany", "Netherlands", "France", "Qatar",
    ]

    let engine = SweepEngine()

    private var provider: any VPNProvider { ProviderRegistry.provider(for: providerKind) }
    private var hasLoaded = false
    private var lazyDeadlineTask: Task<Void, Never>?

    // MARK: - Lifecycle

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        // A reopened Advanced window must start on the datacenter list, not
        // the city-grouped default it was saved over.
        if uiMode == .advanced, granularity == .city {
            suppressGranularityTranslation = true
            granularity = .datacenter
            suppressGranularityTranslation = false
        }
        await refreshAll()
    }

    func probeAllProviders() async {
        let probed: [(ProviderKind, ProviderStatus)] = await withTaskGroup(
            of: (ProviderKind, ProviderStatus).self
        ) { group in
            for p in ProviderRegistry.all {
                group.addTask {
                    let st = await p.probeStatus()
                    return (p.kind, st)
                }
            }
            var pairs: [(ProviderKind, ProviderStatus)] = []
            for await pair in group {
                pairs.append(pair)
            }
            return pairs
        }
        var map = providerStatuses
        for (k, st) in probed {
            map[k] = st
        }
        providerStatuses = map
    }

    func refreshAll() async {
        isRefreshing = true
        defer { isRefreshing = false }

        await probeAllProviders()

        let active = provider
        if let cached = providerStatuses[active.kind] {
            status = cached
        } else {
            status = await active.probeStatus()
        }
        locations = await active.loadLocations()
        protocols = await active.protocolOptions()

        // Drop selections that this provider does not offer.
        let validProtocols = Set(protocols.map(\.id))
        selectedProtocols.formIntersection(validProtocols)
        if selectedProtocols.isEmpty, let first = protocols.first {
            selectedProtocols = [first.id]
        }
        selectedPorts.formIntersection(Set(availablePorts))

        if locations.isEmpty, status.installed {
            banner = "No server list came back from \(active.displayName)."
        } else if !status.installed {
            banner = status.detail
        } else {
            banner = nil
        }

        // A simple-mode preset applied before the protocol list arrived would
        // have pinned ports nothing offers, so it is re-derived here.
        prepareSimpleMode()
    }

    // MARK: - Simple interface

    /// Everything the simple interface needs in place: somewhere to look, and
    /// settings that match the depth it is set to.
    func prepareSimpleMode() {
        guard uiMode == .simple else { return }

        if simpleCountries.isEmpty {
            let known = Set(countries)
            simpleCountries.formUnion(Self.starterCountries.filter(known.contains))
            // Nothing off the starter list is on offer; take a few rather than
            // leaving the user facing a dead button.
            if simpleCountries.isEmpty { simpleCountries.formUnion(countries.prefix(4)) }
        }

        applySimplePreset()
    }

    /// Turns the three simple choices into the engine's real settings.
    func applySimplePreset() {
        let depth = simpleDepth
        granularity = depth == .quick ? .city : .datacenter

        let supported = Set(protocols.map(\.id))
        var wanted: Set<String>
        switch depth {
        case .quick: wanted = ["tcp", "wireguard", "openvpntcp"]
        case .thorough: wanted = ["tcp", "udp", "wireguard", "openvpntcp", "openvpnudp"]
        case .careful: wanted = supported
        }
        wanted.formIntersection(supported)
        if depth == .quick, providerKind == .surfshark, supported.contains("openvpntcp") {
            wanted = ["openvpntcp"]
        }
        selectedProtocols = wanted.isEmpty ? supported : wanted

        // Derived from the protocol choice above, so it is read after it.
        if availablePorts.isEmpty {
            // Provider with no port axis: one route per protocol.
            selectedPorts = []
        } else {
            let preferred: Set<Int>
            switch depth {
            case .quick: preferred = [443]
            case .thorough: preferred = [443, 80, 1194]
            case .careful: preferred = Set(commonPorts)
            }
            let pinned = preferred.intersection(Set(availablePorts))
            selectedPorts = pinned.isEmpty ? Set(availablePorts) : pinned
        }

        switch depth {
        case .quick:
            options.runFetchProbe = false
            options.pingCount = 3
            options.settleSeconds = 0
        case .thorough:
            options.runFetchProbe = true
            options.pingCount = 4
            options.settleSeconds = 0.5
        case .careful:
            options.runFetchProbe = true
            options.pingCount = 8
            options.settleSeconds = 1.5
        }
        options.randomizeOrder = false

        applySimpleCountries()
    }

    /// Re-applies the simple picks. Selection keys are not comparable across
    /// granularities, so this runs again after any change to either.
    func applySimpleCountries() {
        searchText = ""
        selectedKeys.removeAll()
        let known = Set(countries)
        for country in simpleCountries.sorted() where known.contains(country) {
            select(country: country)
        }
    }

    /// Countries the provider offers, each with a flag where it has a code.
    var countryChoices: [(name: String, flag: String?)] {
        var flags: [String: String] = [:]
        for loc in locations {
            if flags[loc.country] == nil, let flag = loc.flag { flags[loc.country] = flag }
        }
        return countries.map { (name: $0, flag: flags[$0]) }
    }

    private func resetForProviderChange() {
        selectedKeys.removeAll()
        selectedProtocols = []
        selectedPorts = []
        locations = []
        protocols = []
        status = .unavailable
        banner = nil
        engine.clearResults()
        Task { await refreshAll() }
    }

    // MARK: - Locations

    /// Every location the provider can be swept against, grouped and filtered.
    var rows: [LocationRow] { groupedRows(matching: searchText) }

    /// Pure, so it can be called from a view body without touching published
    /// state. A getter that wrote to `searchText` to see the unfiltered list
    /// would re-invalidate the view on every read and never settle.
    private func groupedRows(matching query: String) -> [LocationRow] {
        let grouped: [LocationRow]

        switch granularity {
        case .city:
            var byCity: [String: [VPNLocation]] = [:]
            for loc in locations {
                byCity["\(loc.countryCode)|\(loc.city)", default: []].append(loc)
            }
            grouped = byCity.map { key, members in
                LocationRow(id: key, representative: members[0], members: members)
            }
        case .datacenter:
            grouped = locations.map {
                LocationRow(id: $0.id, representative: $0, members: [$0])
            }
        }

        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = needle.isEmpty ? grouped : grouped.filter {
            $0.representative.city.lowercased().contains(needle)
                || $0.representative.country.lowercased().contains(needle)
                || $0.representative.node.lowercased().contains(needle)
                || $0.members.contains { $0.node.lowercased().contains(needle) }
        }

        return filtered.sorted {
            ($0.representative.country, $0.representative.city)
                < ($1.representative.country, $1.representative.city)
        }
    }

    var countries: [String] {
        Array(Set(locations.map(\.country))).sorted()
    }

    func selectAllVisible() {
        selectedKeys.formUnion(rows.map(\.id))
    }

    /// One representative datacenter per visible country — handy when a country
    /// list is long and a full per-datacenter sweep would take too long.
    func selectOnePerVisibleCountry() {
        var seen = Set<String>()
        for row in rows where seen.insert(row.country).inserted {
            selectedKeys.insert(row.id)
        }
    }

    func select(country: String) {
        let keys = rows.filter { $0.country == country }.map(\.id)
        selectedKeys.formUnion(keys)
    }

    /// Picks one representative server per matching country (replacing the current selection)
    /// and optionally pins specific protocols. Used by the 1-click Quick Start actions.
    func applyQuickStart(countries names: [String], preferProtocolIDs: [String]? = nil) {
        let known = Set(countries)
        let matched = names.filter { known.contains($0) }
        guard !matched.isEmpty else { return }

        if uiMode == .simple {
            simpleCountries = Set(matched)
        } else {
            let allRows = rowsForSelection
            var picked = Set<String>()
            var seenCountries = Set<String>()
            for row in allRows where matched.contains(row.country) {
                if seenCountries.insert(row.country).inserted {
                    picked.insert(row.id)
                }
            }
            selectedKeys = picked
        }

        if let prefer = preferProtocolIDs {
            let available = Set(protocols.map(\.id))
            let valid = Set(prefer.filter { available.contains($0) })
            if !valid.isEmpty {
                selectedProtocols = valid
            }
        }
    }

    func clearSelection() { selectedKeys.removeAll() }

    var selectedRows: [LocationRow] {
        let index = Dictionary(uniqueKeysWithValues: rowsForSelection.map { ($0.id, $0) })
        return selectedKeys.compactMap { index[$0] }
    }

    /// Built from the unfiltered list so that narrowing the search box does
    /// not silently drop locations that are already selected.
    private var rowsForSelection: [LocationRow] { groupedRows(matching: "") }

    // MARK: - Ports

    /// Ports offered by at least one selected protocol.
    var availablePorts: [Int] {
        let ports = protocols
            .filter { selectedProtocols.contains($0.id) }
            .flatMap(\.ports)
        return Array(Set(ports)).sorted()
    }

    /// Ports that appear in most protocols — the ones worth trying first.
    var commonPorts: [Int] {
        let counts = protocols
            .filter { selectedProtocols.contains($0.id) }
            .flatMap(\.ports)
            .reduce(into: [Int: Int]()) { $0[$1, default: 0] += 1 }
        return counts.filter { $0.value >= 3 }.keys.sorted()
    }

    // MARK: - Route generation

    var targets: [RouteTarget] {
        let rows = selectedRows
        guard !rows.isEmpty, !selectedProtocols.isEmpty else { return [] }
        let active = provider
        var out: [RouteTarget] = []
        var seen = Set<String>()

        for row in rows {
            let pins: [(VPNLocation, String)] = granularity == .city
                ? [(row.representative, active.kind == .surfshark ? row.representative.connectID : row.representative.cityConnectID)]
                : row.members.map { ($0, $0.connectID) }

            for (location, identifier) in pins {
                for proto in protocols where selectedProtocols.contains(proto.id) {
                    if proto.ports.isEmpty {
                        // Provider with no port axis.
                        append(&out, &seen, RouteTarget(
                            provider: active.kind, location: location,
                            identifier: identifier, proto: proto.id, port: nil
                        ))
                    } else {
                        for port in proto.ports where selectedPorts.contains(port) {
                            append(&out, &seen, RouteTarget(
                                provider: active.kind, location: location,
                                identifier: identifier, proto: proto.id, port: port
                            ))
                        }
                    }
                }
            }
        }
        return out
    }

    private func append(_ out: inout [RouteTarget], _ seen: inout Set<String>, _ target: RouteTarget) {
        guard !seen.contains(target.id) else { return }
        seen.insert(target.id)
        out.append(target)
    }

    /// Rough wall-clock estimate: direct probe (~2.2s) or connect + probes + teardown.
    var estimatedSeconds: Double {
        if !provider.managesSystemTunnel {
            return Double(targets.count) * 2.2
        }
        let perRoute = min(options.connectTimeout, 14)
            + options.settleSeconds
            + Double(options.pingCount) * 0.5
            + (options.runFetchProbe ? 2.5 : 0)
            + options.cooldownSeconds
            + 1.0
        return Double(targets.count) * perRoute
    }

    // MARK: - Running

    /// Populates a smart 10-minute worldwide sweep excluding Israel (`IL`).
    @discardableResult
    func applyLazyMode() -> LazySweepPlan {
        let plan = LazySweepPlanner.plan(
            locations: locations,
            protocols: protocols,
            managesSystemTunnel: providerManagesSystemTunnel
        )
        guard !plan.datacenterIDs.isEmpty else { return plan }

        if uiMode == .simple {
            simpleCountries = plan.countryNames
        }
        selectedKeys = granularity == .city ? plan.cityKeys : plan.datacenterIDs
        if !plan.protocolIDs.isEmpty {
            selectedProtocols = plan.protocolIDs
        }
        if !plan.ports.isEmpty {
            selectedPorts = plan.ports
        }
        return plan
    }

    /// Runs a 10-minute Lazy Mode sweep with an automatic 600-second wall-clock cap.
    func startLazySweep() {
        let plan = applyLazyMode()
        guard !plan.datacenterIDs.isEmpty, !targets.isEmpty else {
            banner = "No eligible servers loaded yet for Lazy Mode."
            return
        }
        banner = "Lazy Mode (10 min): automatically testing \(plan.countryNames.count) countries worldwide (Israel excluded)."
        startSweep()
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(LazySweepPlanner.budgetSeconds) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.engine.isRunning else { return }
                self.stopSweep()
                self.banner = "Lazy Mode reached its 10-minute limit — showing the best routes found so far."
            }
        }
    }

    func startSweep() {
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = nil
        let list = targets
        guard !list.isEmpty else {
            banner = "Pick at least one location, protocol and port first."
            return
        }
        banner = nil
        engine.onFinish = { [weak self] completed in
            self?.sweepDidFinish(completed: completed)
        }
        engine.start(
            provider: provider, targets: list, options: options,
            probeHost: probeHost, probeURL: probeURL
        )
    }

    /// Everything the log needs is already in the engine; this only decides
    /// whether to write it.
    private func sweepDidFinish(completed: Bool) {
        guard keepLog else { return }
        let run = currentRun()
        guard !run.results.isEmpty else { return }
        do {
            let url = try SweepLog.append(run)
            banner = completed
                ? "Sweep logged to \(AppPaths.logDirectoryDisplayPath)/\(url.lastPathComponent)"
                : "Logged the \(run.results.count) routes tested before you stopped."
        } catch {
            banner = "The sweep ran, but its log could not be written: \(error.localizedDescription)"
        }
    }

    func openLogFolder() {
        try? FileManager.default.createDirectory(
            at: AppPaths.logDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(AppPaths.logDirectory)
    }

    func stopSweep() {
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = nil
        engine.stop()
    }

    func measureBaseline() {
        engine.measureBaseline(probeHost: probeHost, probeURL: probeURL, options: options)
    }

    // MARK: - Server list refresh

    func refreshProviderLocations() {
        isRefreshing = true
        let kind = providerKind
        Task {
            defer { isRefreshing = false }
            do {
                switch kind {
                case .windscribe:
                    let count = try await WindscribeProvider.refreshLocations()
                    locations = await WindscribeProvider().loadLocations()
                    banner = "Windscribe server list refreshed: \(count) datacenters."
                case .surfshark:
                    let count = try await SurfsharkProvider.refreshLocations()
                    locations = await SurfsharkProvider().loadLocations()
                    banner = "Surfshark server list refreshed: \(count) clusters."
                case .expressvpn:
                    await refreshAll()
                }
            } catch {
                banner = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }

    // MARK: - Export

    func currentRun() -> SweepRun {
        SweepRun(
            startedAt: engine.startedAt ?? Date(),
            provider: providerKind,
            baseline: engine.baseline,
            results: engine.results
        )
    }
}
