import Combine
import Foundation
import SwiftUI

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
            return "One standard server per city over the primary testable protocol. Fast overview."
        case .thorough:
            return "Every server in the picked countries over all primary testable protocols."
        case .careful:
            return "Every server over all testable protocols and common ports with full probes."
        }
    }
}

enum QuickRegionFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case nearby = "Nearby"
    case europe = "Europe"
    case americas = "Americas"
    case asia = "Asia-Pacific"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .all: return "All"
        case .nearby: return "Nearby"
        case .europe: return "Europe"
        case .americas: return "Americas"
        case .asia: return "Asia"
        }
    }

    func matches(_ location: VPNLocation) -> Bool {
        switch self {
        case .all: return true
        case .nearby:
            return ["Turkey", "United Arab Emirates", "Armenia", "Georgia", "Qatar", "Cyprus", "Azerbaijan", "Oman", "Bahrain", "Saudi Arabia", "Egypt", "Greece", "Bulgaria"]
                .contains(location.country)
        case .europe:
            let cont = location.continent.lowercased()
            if cont.contains("europe") || cont == "eu" { return true }
            return ["Germany", "Netherlands", "France", "United Kingdom", "Sweden", "Switzerland", "Austria", "Italy", "Spain", "Poland", "Finland", "Norway", "Denmark", "Ireland", "Belgium", "Czech Republic", "Romania", "Hungary", "Portugal"]
                .contains(location.country)
        case .americas:
            let cont = location.continent.lowercased()
            if cont.contains("america") || cont == "na" || cont == "sa" { return true }
            return ["United States", "Canada", "Mexico", "Brazil", "Argentina", "Chile", "Colombia"]
                .contains(location.country)
        case .asia:
            let cont = location.continent.lowercased()
            if cont.contains("asia") || cont.contains("pacific") || cont.contains("oceania") || cont == "as" || cont == "oc" { return true }
            return ["Singapore", "Japan", "Hong Kong", "South Korea", "Taiwan", "India", "Australia", "New Zealand", "Thailand", "Malaysia", "Vietnam"]
                .contains(location.country)
        }
    }
}

enum PendingConsentAction: Equatable {
    case sweep
    case lazySweep
}

private let uiModeDefaultsKey = "routesweep.uiMode"

struct LocationRow: Identifiable, Hashable {
    let id: String
    let representative: VPNLocation
    let members: [VPNLocation]

    var nodeCount: Int { members.count }
    var isMultiNode: Bool { members.count > 1 }
    var country: String { representative.country }
    var flag: String? { representative.flag }
}

/// Pure selection translation policy shared across Simple, Advanced, and granularity changes.
/// Always picks a standard (non-static) representative first when mapping city -> datacenter.
enum RouteSelectionPolicy {
    static func cityKey(_ location: VPNLocation) -> String {
        "\(location.countryCode.isEmpty ? location.country : location.countryCode)|\(location.city)"
    }

    static func representativeDatacenterID(forCityKey key: String,
                                            locations: [VPNLocation]) -> String? {
        locations
            .filter { cityKey($0) == key }
            .sorted(by: VPNLocation.canonicalSort)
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
            cachedPlan = nil
            resetForProviderChange()
        }
    }
    @Published private(set) var status: ProviderStatus = .unavailable
    @Published private(set) var providerStatuses: [ProviderKind: ProviderStatus] = [:]
    @Published private(set) var activeSystemVPNName: String? = nil
    @Published private(set) var catalogMetadata: CatalogMetadata = .empty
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

    /// Name of any active VPN (either a tracked client or any system macOS VPN interface).
    var activeVPNDisplayName: String? {
        if let active = activeConnectedVPN { return active.kind.displayName }
        return activeSystemVPNName
    }

    var detectedClientsCount: Int {
        ProviderKind.allCases.filter { providerStatuses[$0]?.isClientInstalled == true }.count
    }

    // MARK: Locations

    @Published private(set) var locations: [VPNLocation] = [] {
        didSet { cachedPlan = nil }
    }
    @Published var selectedKeys: Set<String> = [] {
        didSet {
            guard selectedKeys != oldValue else { return }
            cachedPlan = nil
            savePersistedSelection()
        }
    }
    @Published var searchText: String = ""
    @Published var regionFilter: QuickRegionFilter = .all
    @Published var granularity: Granularity = .city {
        didSet {
            guard granularity != oldValue else { return }
            cachedPlan = nil
            translateSelection(from: oldValue, to: granularity)
            savePersistedSelection()
        }
    }

    private var suppressGranularityTranslation = false
    private var suppressSimpleSync = false

    private struct AdvancedSelectionSnapshot {
        let provider: ProviderKind
        let granularity: Granularity
        let selectedKeys: Set<String>
        let selectedProtocols: Set<String>
        let selectedPorts: Set<Int>
    }
    private var savedAdvancedSelection: AdvancedSelectionSnapshot?
    private var simpleSelectionDirty = false

    // MARK: Protocols

    @Published private(set) var protocols: [ProtocolOption] = [] {
        didSet { cachedPlan = nil }
    }
    @Published var selectedProtocols: Set<String> = ["dausos"] {
        didSet {
            guard selectedProtocols != oldValue else { return }
            cachedPlan = nil
            savePersistedSelection()
        }
    }
    @Published var selectedPorts: Set<Int> = [443] {
        didSet {
            guard selectedPorts != oldValue else { return }
            cachedPlan = nil
            savePersistedSelection()
        }
    }

    // MARK: Sweep settings

    @Published var options = SweepOptions()
    @Published var probeHost: String = "1.1.1.1"
    @Published var probeURL: String = "https://www.cloudflare.com/cdn-cgi/trace"

    // MARK: Messaging & explicit live-tunnel consent

    @Published var banner: String?
    @Published var pendingConsentAction: PendingConsentAction? = nil

    // MARK: Interface mode

    @Published var uiMode: UIMode = .simple {
        didSet {
            guard uiMode != oldValue else { return }
            if !suppressSelectionPersistence {
                defaults.set(uiMode.rawValue, forKey: uiModeDefaultsKey)
            }
            if uiMode == .advanced {
                enterAdvancedMode()
            } else {
                enterSimpleModePreservingSelection()
            }
        }
    }

    /// Advanced opens on individual datacenters while preserving the user's exact picks.
    private func enterAdvancedMode() {
        if let saved = savedAdvancedSelection,
           saved.provider == providerKind,
           !simpleSelectionDirty {
            suppressGranularityTranslation = true
            granularity = saved.granularity
            suppressGranularityTranslation = false
            selectedKeys = saved.selectedKeys
            selectedProtocols = saved.selectedProtocols
            selectedPorts = saved.selectedPorts
            pruneSelectionKeys()
            return
        }
        guard granularity == .city else {
            pruneSelectionKeys()
            return
        }
        let mapped = RouteSelectionPolicy.representativeDatacenterIDs(
            forCityKeys: selectedKeys, locations: locations)
        suppressGranularityTranslation = true
        granularity = .datacenter
        suppressGranularityTranslation = false
        if !selectedKeys.isEmpty { selectedKeys = mapped }
        pruneSelectionKeys()
    }

    /// Switching Advanced -> Simple preserves the user's picked countries and saves
    /// their exact datacenter picks so switching right back never loses work.
    private func enterSimpleModePreservingSelection() {
        savedAdvancedSelection = AdvancedSelectionSnapshot(
            provider: providerKind,
            granularity: granularity,
            selectedKeys: selectedKeys,
            selectedProtocols: selectedProtocols,
            selectedPorts: selectedPorts
        )
        simpleSelectionDirty = false

        let pickedCountries = Set(selectedRows.map(\.country))
        if !pickedCountries.isEmpty {
            suppressSimpleSync = true
            simpleCountries = pickedCountries
            suppressSimpleSync = false
        }
        prepareSimpleMode()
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

    @Published var simpleCountries: Set<String> = [] {
        didSet {
            guard simpleCountries != oldValue else { return }
            if !suppressSimpleSync {
                simpleSelectionDirty = true
                // Updating selectedKeys already persists this same complete snapshot.
                if applySimpleCountries() { return }
            }
            savePersistedSelection()
        }
    }

    @Published var simpleDepth: SimpleDepth = .quick {
        didSet {
            guard simpleDepth != oldValue else { return }
            simpleSelectionDirty = true
            applySimplePreset()
        }
    }

    // MARK: - The written log

    static let keepLogDefaultsKey = "routesweep.keepLog"

    @Published var keepLog: Bool = false {
        didSet {
            guard keepLog != oldValue else { return }
            if !suppressSelectionPersistence {
                defaults.set(keepLog, forKey: Self.keepLogDefaultsKey)
            }
        }
    }

    static let starterCountries = [
        "Turkey", "United Arab Emirates", "Armenia", "Georgia",
        "Germany", "Netherlands", "France",
    ]

    let engine = SweepEngine()

    let defaults: UserDefaults
    var providerOverrides: [ProviderKind: any VPNProvider] = [:]
    var skipSystemVPNProbe: Bool = false

    private func resolvedProvider(for kind: ProviderKind) -> any VPNProvider {
        providerOverrides[kind] ?? ProviderRegistry.provider(for: kind)
    }

    private var allProviders: [any VPNProvider] {
        ProviderKind.allCases.map { resolvedProvider(for: $0) }
    }

    private var provider: any VPNProvider { resolvedProvider(for: providerKind) }
    private var hasLoaded = false
    private var lazyDeadlineTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration: Int = 0
    private var engineSink: AnyCancellable?
    private var suppressSelectionPersistence = false

    init(
        defaults: UserDefaults = .standard,
        providerOverrides: [ProviderKind: any VPNProvider] = [:],
        skipSystemVPNProbe: Bool = false
    ) {
        self.defaults = defaults
        self.providerOverrides = providerOverrides
        self.skipSystemVPNProbe = skipSystemVPNProbe
        self.suppressSelectionPersistence = true
        self.uiMode = UIMode(rawValue: defaults.string(forKey: uiModeDefaultsKey) ?? "") ?? .simple
        self.keepLog = defaults.bool(forKey: Self.keepLogDefaultsKey)
        self.suppressSelectionPersistence = false
        // Critical: forward nested SweepEngine changes so SwiftUI stays live on every tick.
        engineSink = engine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        restorePersistedSelection(for: providerKind)
    }

    private func selectionKey(for provider: ProviderKind) -> String {
        "routesweep.selection.\(provider.rawValue)"
    }

    func savePersistedSelection() {
        guard !suppressSelectionPersistence else { return }
        let snap = PersistedProviderSelection(
            provider: providerKind,
            granularityRaw: granularity.rawValue,
            selectedKeys: Array(selectedKeys).sorted(),
            selectedProtocols: Array(selectedProtocols).sorted(),
            selectedPorts: Array(selectedPorts).sorted(),
            simpleCountries: Array(simpleCountries).sorted()
        )
        if let data = try? JSONEncoder().encode(snap) {
            defaults.set(data, forKey: selectionKey(for: providerKind))
        }
    }

    func restorePersistedSelection(for provider: ProviderKind) {
        guard let data = defaults.data(forKey: selectionKey(for: provider)),
              let snap = try? JSONDecoder().decode(PersistedProviderSelection.self, from: data) else {
            return
        }
        suppressSelectionPersistence = true
        suppressGranularityTranslation = true
        suppressSimpleSync = true
        if let g = Granularity(rawValue: snap.granularityRaw) {
            granularity = g
        }
        selectedKeys = Set(snap.selectedKeys)
        if !snap.selectedProtocols.isEmpty {
            selectedProtocols = Set(snap.selectedProtocols)
        }
        selectedPorts = Set(snap.selectedPorts)
        simpleCountries = Set(snap.simpleCountries)
        suppressSimpleSync = false
        suppressGranularityTranslation = false
        suppressSelectionPersistence = false
    }

    // MARK: - Lifecycle

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        if uiMode == .advanced, granularity == .city {
            suppressGranularityTranslation = true
            granularity = .datacenter
            suppressGranularityTranslation = false
        }
        await refreshAll()
        if Task.isCancelled && locations.isEmpty {
            hasLoaded = false
        }
    }

    private func probeAllProviders(generation: Int) async {
        let list = allProviders
        let probed: [(ProviderKind, ProviderStatus)] = await withTaskGroup(
            of: (ProviderKind, ProviderStatus).self
        ) { group in
            for p in list {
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
        let sysVPN: String? = skipSystemVPNProbe ? nil : await VPNClientLocator.activeSystemVPNServiceName()
        guard !Task.isCancelled, refreshGeneration == generation else { return }
        var map = providerStatuses
        for (k, st) in probed {
            map[k] = st
        }
        providerStatuses = map
        activeSystemVPNName = sysVPN
    }

    func refreshAll() async {
        refreshGeneration += 1
        let gen = refreshGeneration
        let targetKind = providerKind
        isRefreshing = true
        defer {
            if refreshGeneration == gen {
                isRefreshing = false
            }
        }

        await probeAllProviders(generation: gen)
        guard !Task.isCancelled, refreshGeneration == gen, providerKind == targetKind else { return }

        let active = resolvedProvider(for: targetKind)
        let activeStatus: ProviderStatus
        if let cached = providerStatuses[active.kind] {
            activeStatus = cached
        } else {
            activeStatus = await active.probeStatus()
        }
        let catalog = await active.loadCatalog()
        let protoList = await active.protocolOptions()

        guard !Task.isCancelled, refreshGeneration == gen, providerKind == targetKind else { return }

        status = activeStatus
        catalogMetadata = catalog.metadata
        protocols = protoList

        if catalog.metadata.state.isFailure {
            // Do NOT silently replace a valid selection or pretend catalog load succeeded with 0 servers.
            locations = catalog.locations
            banner = catalog.metadata.state.failureReason
                ?? catalog.metadata.note
                ?? "Failed to load server list for \(active.displayName)."
            return
        }

        let testableIDs = Set(protocols.filter {
            active.managesSystemTunnel ? $0.availability == .liveTunnel : $0.availability == .directReachable
        }.map(\.id))
        if testableIDs.isEmpty {
            // A transient CLI failure is not an edit to the saved user selection.
            locations = catalog.locations
            banner = "No protocols are confirmed by the client. Your route choices are saved; refresh to try again."
            return
        }
        selectedProtocols.formIntersection(testableIDs)
        if selectedProtocols.isEmpty, let first = protocols.first(where: { testableIDs.contains($0.id) }) {
            selectedProtocols = [first.id]
        }
        selectedPorts.formIntersection(Set(availablePorts))
        if selectedPorts.isEmpty, !availablePorts.isEmpty {
            selectedPorts = availablePorts.contains(443) ? [443] : [availablePorts[0]]
        }

        locations = catalog.locations
        pruneSelectionKeys()

        if activeStatus.cliState == .incompatible || activeStatus.cliState == .untrustedPathRejected {
            banner = activeStatus.advisory ?? activeStatus.detail
        } else if locations.isEmpty, status.installed {
            banner = catalogMetadata.note ?? "No server list came back from \(active.displayName)."
        } else if !status.installed {
            banner = status.detail
        } else {
            banner = nil
        }

        if uiMode == .simple {
            prepareSimpleMode()
        } else if selectedKeys.isEmpty && !locations.isEmpty {
            pruneSelectionKeys()
        }
        savePersistedSelection()
    }

    private func pruneSelectionKeys() {
        guard !locations.isEmpty else { return }
        let valid = Set(rowsForSelection.map(\.id))
        let pruned = selectedKeys.intersection(valid)
        if pruned != selectedKeys {
            selectedKeys = pruned
        }
    }

    // MARK: - Simple interface

    func prepareSimpleMode() {
        guard uiMode == .simple else { return }

        let known = Set(countries)
        let filteredSimple = simpleCountries.intersection(known)
        if filteredSimple != simpleCountries {
            suppressSimpleSync = true
            simpleCountries = filteredSimple
            suppressSimpleSync = false
        }

        if simpleCountries.isEmpty {
            var defaults = Set(Self.starterCountries.filter(known.contains))
            if defaults.isEmpty { defaults = Set(countries.prefix(4)) }
            suppressSimpleSync = true
            simpleCountries = defaults
            suppressSimpleSync = false
        }

        applySimplePreset()
    }

    func applySimplePreset() {
        let depth = simpleDepth
        let targetGranularity: Granularity = (depth == .quick) ? .city : .datacenter
        if granularity != targetGranularity {
            suppressGranularityTranslation = true
            granularity = targetGranularity
            suppressGranularityTranslation = false
        }

        let testable = protocols.filter {
            providerManagesSystemTunnel ? $0.availability == .liveTunnel : $0.availability == .directReachable
        }
        let supported = Set(testable.map(\.id))
        var wanted: Set<String>
        switch depth {
        case .quick:
            if !providerManagesSystemTunnel {
                wanted = supported.contains("dausos") ? ["dausos"] : (supported.contains("openvpntcp") ? ["openvpntcp"] : supported)
            } else {
                wanted = ["wireguard", "lightwayudp", "tcp"]
            }
        case .thorough:
            if !providerManagesSystemTunnel {
                wanted = supported
            } else {
                wanted = ["wireguard", "lightwayudp", "lightwaytcp", "tcp", "udp", "openvpntcp"]
            }
        case .careful:
            wanted = supported
        }
        wanted.formIntersection(supported)
        if wanted.isEmpty, let first = testable.first {
            wanted = [first.id]
        }
        selectedProtocols = wanted

        if availablePorts.isEmpty {
            selectedPorts = []
        } else {
            let preferred: Set<Int>
            switch depth {
            case .quick: preferred = [443]
            case .thorough: preferred = [443, 80, 1194]
            case .careful: preferred = Set(commonPorts.isEmpty ? availablePorts : commonPorts)
            }
            let pinned = preferred.intersection(Set(availablePorts))
            selectedPorts = pinned.isEmpty ? Set(availablePorts.prefix(1)) : pinned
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

    /// Returns true if the selectedKeys setter was invoked (and handled persistence).
    @discardableResult
    func applySimpleCountries() -> Bool {
        if !searchText.isEmpty { searchText = "" }
        if regionFilter != .all { regionFilter = .all }
        let countries = simpleCountries
        let keys: Set<String> = countries.isEmpty ? [] : Set(
            rowsForSelection.lazy.filter { countries.contains($0.country) }.map(\.id)
        )
        // Persist/publish the complete choice once, not an empty set followed by
        // increasingly large intermediate selections for each country.
        guard selectedKeys != keys else { return false }
        selectedKeys = keys
        return true
    }

    var countryChoices: [(name: String, flag: String?)] {
        var flags: [String: String] = [:]
        for loc in locations {
            if flags[loc.country] == nil, let flag = loc.flag { flags[loc.country] = flag }
        }
        return countries.map { (name: $0, flag: flags[$0]) }
    }

    private func resetForProviderChange() {
        refreshGeneration += 1
        refreshTask?.cancel()
        pendingConsentAction = nil
        savedAdvancedSelection = nil
        simpleSelectionDirty = false
        suppressSelectionPersistence = true
        selectedKeys.removeAll()
        selectedProtocols = []
        selectedPorts = []
        simpleCountries = []
        suppressSelectionPersistence = false
        restorePersistedSelection(for: providerKind)
        locations = []
        catalogMetadata = .empty
        protocols = []
        status = .unavailable
        banner = nil
        engine.clearResults()
        refreshTask = Task { [weak self] in
            await self?.refreshAll()
        }
    }

    // MARK: - Locations

    /// Every location matching the active search text and region filter.
    var rows: [LocationRow] { groupedRows(matching: searchText, region: regionFilter) }

    private func groupedRows(matching query: String, region: QuickRegionFilter = .all) -> [LocationRow] {
        let regionLocations = region == .all ? locations : locations.filter { region.matches($0) }
        let grouped: [LocationRow]

        switch granularity {
        case .city:
            var byCity: [String: [VPNLocation]] = [:]
            for loc in regionLocations {
                byCity[RouteSelectionPolicy.cityKey(loc), default: []].append(loc)
            }
            grouped = byCity.map { key, members in
                let sortedMembers = members.sorted(by: VPNLocation.canonicalSort)
                return LocationRow(id: key, representative: sortedMembers[0], members: sortedMembers)
            }
        case .datacenter:
            grouped = regionLocations.map {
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
            VPNLocation.canonicalSort($0.representative, $1.representative)
        }
    }

    var countries: [String] {
        Array(Set(locations.map(\.country))).sorted()
    }

    func selectAllVisible() {
        selectedKeys.formUnion(rows.map(\.id))
    }

    func selectOnePerVisibleCountry() {
        var seen = Set<String>()
        for row in rows where seen.insert(row.country).inserted {
            selectedKeys.insert(row.id)
        }
    }

    func select(country: String) {
        let keys = rowsForSelection.filter { $0.country == country }.map(\.id)
        selectedKeys.formUnion(keys)
    }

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
            let testable = Set(protocols.filter {
                providerManagesSystemTunnel ? $0.availability == .liveTunnel : $0.availability == .directReachable
            }.map(\.id))
            let valid = Set(prefer.filter { testable.contains($0) })
            if !valid.isEmpty {
                selectedProtocols = valid
            }
        }
    }

    func clearSelection() { selectedKeys.removeAll() }

    var selectedRows: [LocationRow] {
        let index = Dictionary(rowsForSelection.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return selectedKeys.compactMap { index[$0] }.sorted {
            VPNLocation.canonicalSort($0.representative, $1.representative)
        }
    }

    private var rowsForSelection: [LocationRow] { groupedRows(matching: "", region: .all) }

    // MARK: - Ports

    var availablePorts: [Int] {
        let ports = protocols
            .filter { selectedProtocols.contains($0.id) && $0.availability.isTestable }
            .flatMap(\.ports)
        return Array(Set(ports)).sorted()
    }

    var commonPorts: [Int] {
        let counts = protocols
            .filter { selectedProtocols.contains($0.id) && $0.availability.isTestable }
            .flatMap(\.ports)
            .reduce(into: [Int: Int]()) { $0[$1, default: 0] += 1 }
        return counts.filter { $0.value >= 3 }.keys.sorted()
    }

    // MARK: - Route generation (single source of truth)

    // A count, ETA and start must describe the same plan. Do not normalize/sort the
    // full catalog and allocate another route array on every engine progress tick.
    // Hold only the current plan; input setters release it even before the next read.
    private var cachedPlan: (managed: Bool, summary: RoutePlanSummary)?
    var planSummary: RoutePlanSummary {
        let managed = providerManagesSystemTunnel
        if let cachedPlan, cachedPlan.managed == managed { return cachedPlan.summary }
        let summary = RoutePlanBuilder.build(
            provider: providerKind,
            managesSystemTunnel: managed,
            locations: locations,
            protocols: protocols,
            selectedKeys: selectedKeys,
            perDatacenter: granularity == .datacenter,
            selectedProtocols: selectedProtocols,
            selectedPorts: selectedPorts
        )
        cachedPlan = (managed, summary)
        return summary
    }

    var targets: [RouteTarget] { planSummary.targets }

    var routeCountBreakdownText: String {
        let plan = planSummary
        let total = plan.targets.count
        let warning = plan.ambiguousLocationCount > 0
            ? " · skipped " + String(plan.ambiguousLocationCount) + (plan.ambiguousLocationCount == 1 ? " location" : " locations") + " with a shared CLI name" : ""
        if total == 0 { return "0 routes" + warning }
        let locWord = granularity == .city ? "city" : "server"
        let locPlural = granularity == .city ? "cities" : "servers"
        let locPart = "\(plan.locationCount) \(plan.locationCount == 1 ? locWord : locPlural)"
        let protoPart = "\(plan.testableProtocolCount) proto"
        if plan.activePortCount > 0 {
            let portPart = "\(plan.activePortCount) \(plan.activePortCount == 1 ? "port" : "ports")"
            return "\(total) \(total == 1 ? "route" : "routes") (\(locPart) · \(protoPart) · \(portPart))" + warning
        }
        return "\(total) \(total == 1 ? "route" : "routes") (\(locPart) × \(protoPart))" + warning
    }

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

    // MARK: - Running & Explicit Live-Tunnel Consent

    /// Safe entry point for UI buttons and keyboard shortcuts (`⌘R`):
    /// Direct checks (Surfshark) start immediately; live-tunnel providers ALWAYS require explicit user consent.
    func requestStartSweep() {
        guard !engine.isRunning, !engine.isStopping else { return }
        guard status.isDrivable else {
            banner = status.advisory ?? "\(providerKind.displayName) is not ready yet."
            return
        }
        guard !targets.isEmpty else {
            banner = "Pick at least one location, testable protocol, and port first."
            return
        }
        if providerManagesSystemTunnel {
            pendingConsentAction = .sweep
        } else {
            startSweep()
        }
    }

    func requestStartLazySweep() {
        guard !engine.isRunning, !engine.isStopping else { return }
        guard status.isDrivable, !locations.isEmpty else {
            banner = "No eligible servers loaded yet for Lazy Mode."
            return
        }
        if providerManagesSystemTunnel {
            applyLazyMode()
            pendingConsentAction = .lazySweep
        } else {
            startLazySweep()
        }
    }

    func confirmPendingConsent() {
        guard let action = pendingConsentAction else { return }
        pendingConsentAction = nil
        switch action {
        case .sweep:
            startSweep()
        case .lazySweep:
            startLazySweep()
        }
    }

    @discardableResult
    func applyLazyMode() -> LazySweepPlan {
        let plan = LazySweepPlanner.plan(
            locations: locations,
            protocols: protocols,
            managesSystemTunnel: providerManagesSystemTunnel
        )
        guard !plan.datacenterIDs.isEmpty else { return plan }

        if uiMode == .simple {
            suppressSimpleSync = true
            simpleCountries = plan.countryNames
            suppressSimpleSync = false
        }
        selectedKeys = granularity == .city ? plan.cityKeys : plan.datacenterIDs
        if !plan.protocolIDs.isEmpty {
            selectedProtocols = plan.protocolIDs
        }
        if !plan.ports.isEmpty {
            selectedPorts = plan.ports
        }
        pruneSelectionKeys()
        return plan
    }

    func startLazySweep() {
        let plan = applyLazyMode()
        guard !plan.datacenterIDs.isEmpty, !targets.isEmpty else {
            banner = "No eligible servers loaded yet for Lazy Mode."
            return
        }
        banner = "Lazy Mode (10 min): testing \(plan.countryNames.count) countries worldwide (Israel excluded)."
        startSweep()
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(LazySweepPlanner.budgetSeconds) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.engine.isRunning else { return }
                self.stopSweep(reason: .budgetReached)
                self.banner = SweepStopReason.budgetReached.detail
            }
        }
    }

    func startSweep() {
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = nil
        let list = targets
        guard !list.isEmpty else {
            banner = "Pick at least one location, testable protocol, and port first."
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

    private func sweepDidFinish(completed: Bool) {
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = nil
        if let reason = engine.stopReason, reason != .completed {
            banner = "\(reason.title): \(reason.detail)"
        }
        guard keepLog else { return }
        let run = currentRun()
        guard !run.results.isEmpty else { return }
        do {
            let url = try SweepLog.append(run)
            let logMsg = completed
                ? "Sweep logged to \(AppPaths.logDirectoryDisplayPath)/\(url.lastPathComponent)"
                : "Logged \(run.results.count) partial results to \(url.lastPathComponent)."
            if let existing = banner, !existing.isEmpty {
                banner = "\(existing) · \(logMsg)"
            } else {
                banner = logMsg
            }
        } catch {
            banner = "The sweep ran, but its log could not be written: \(error.localizedDescription)"
        }
    }

    func openLogFolder() {
        try? FileManager.default.createDirectory(
            at: AppPaths.logDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(AppPaths.logDirectory)
    }

    func stopSweep(reason: SweepStopReason = .userCancelled) {
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = nil
        engine.stop(reason: reason)
    }

    func measureBaseline() {
        engine.measureBaseline(probeHost: probeHost, probeURL: probeURL, options: options)
    }

    // MARK: - Server list refresh

    func refreshProviderLocations() {
        guard !engine.isRunning, !engine.isStopping else { return }
        refreshGeneration += 1
        let gen = refreshGeneration
        let kind = providerKind
        isRefreshing = true
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.refreshGeneration == gen {
                    self.isRefreshing = false
                }
            }
            do {
                switch kind {
                case .windscribe:
                    let count = try await WindscribeProvider.refreshLocations()
                    guard !Task.isCancelled, self.refreshGeneration == gen, self.providerKind == kind else { return }
                    let catalog = await WindscribeProvider().loadCatalog()
                    guard !Task.isCancelled, self.refreshGeneration == gen, self.providerKind == .windscribe else { return }
                    self.locations = catalog.locations
                    self.catalogMetadata = catalog.metadata
                    self.pruneSelectionKeys()
                    self.banner = "Windscribe server list refreshed (\(count) remote; \(catalog.locations.count) loaded)."
                case .surfshark:
                    let count = try await SurfsharkProvider.refreshLocations()
                    guard !Task.isCancelled, self.refreshGeneration == gen, self.providerKind == kind else { return }
                    let catalog = await SurfsharkProvider().loadCatalog()
                    guard !Task.isCancelled, self.refreshGeneration == gen, self.providerKind == .surfshark else { return }
                    self.locations = catalog.locations
                    self.catalogMetadata = catalog.metadata
                    self.pruneSelectionKeys()
                    self.banner = "Surfshark server list refreshed: \(count) clusters (\(catalog.metadata.standardServers) standard, \(catalog.metadata.staticServers) static IP)."
                case .expressvpn:
                    await self.refreshAll()
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.refreshGeneration == gen, self.providerKind == kind else { return }
                self.banner = (error as? LocalizedError)?.errorDescription ?? "\(error)"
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
