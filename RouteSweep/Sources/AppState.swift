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

@MainActor
final class AppState: ObservableObject {

    // MARK: Provider

    @Published var providerKind: ProviderKind = .windscribe {
        didSet {
            guard providerKind != oldValue else { return }
            resetForProviderChange()
        }
    }
    @Published private(set) var status: ProviderStatus = .unavailable
    @Published private(set) var isRefreshing = false

    // MARK: Locations

    @Published private(set) var locations: [VPNLocation] = []
    @Published var selectedKeys: Set<String> = []
    @Published var searchText: String = ""
    @Published var granularity: Granularity = .city {
        didSet {
            guard granularity != oldValue else { return }
            // Selection keys are not comparable across granularities.
            selectedKeys.removeAll()
        }
    }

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

    let engine = SweepEngine()

    private var provider: any VPNProvider { ProviderRegistry.provider(for: providerKind) }
    private var hasLoaded = false

    // MARK: - Lifecycle

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        await refreshAll()
    }

    func refreshAll() async {
        isRefreshing = true
        defer { isRefreshing = false }

        let active = provider
        status = await active.probeStatus()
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
        }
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

    func select(country: String) {
        let keys = rows.filter { $0.country == country }.map(\.id)
        selectedKeys.formUnion(keys)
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
                ? [(row.representative, row.representative.cityConnectID)]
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

    /// Rough wall-clock estimate: connect plus probes plus teardown per route.
    var estimatedSeconds: Double {
        let perRoute = min(options.connectTimeout, 14)
            + options.settleSeconds
            + Double(options.pingCount) * 0.5
            + (options.runFetchProbe ? 2.5 : 0)
            + options.cooldownSeconds
            + 1.0
        return Double(targets.count) * perRoute
    }

    // MARK: - Running

    func startSweep() {
        let list = targets
        guard !list.isEmpty else {
            banner = "Pick at least one location, protocol and port first."
            return
        }
        banner = nil
        engine.start(
            provider: provider, targets: list, options: options,
            probeHost: probeHost, probeURL: probeURL
        )
    }

    func stopSweep() { engine.stop() }

    func measureBaseline() {
        engine.measureBaseline(probeHost: probeHost, probeURL: probeURL, options: options)
    }

    // MARK: - Windscribe list refresh

    func refreshWindscribeLocations() {
        guard providerKind == .windscribe else { return }
        isRefreshing = true
        Task {
            defer { isRefreshing = false }
            do {
                let count = try await WindscribeProvider.refreshLocations()
                locations = await WindscribeProvider().loadLocations()
                banner = "Server list refreshed: \(count) datacenters."
            } catch {
                banner = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }

    // MARK: - Export

    func currentRun() -> SweepRun {
        SweepRun(
            provider: providerKind,
            baseline: engine.baseline,
            results: engine.results
        )
    }
}
