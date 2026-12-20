import SwiftUI

struct ConfigPanel: View {
    @EnvironmentObject var state: AppState
    @State private var showLiveTunnelWarning = false
    @State private var showSelectedOnly = false
    @State private var regionFilter: QuickRegion = .all

    private enum QuickRegion: String, CaseIterable, Identifiable {
        case all = "All"
        case nearby = "Nearby"
        case europe = "Europe"
        case americas = "US"
        case asia = "Asia"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .all: return "globe"
            case .nearby: return "location.fill"
            case .europe: return "globe.europe.africa.fill"
            case .americas: return "globe.americas.fill"
            case .asia: return "globe.asia.australia.fill"
            }
        }

        var tint: Color {
            switch self {
            case .all: return Theme.accent
            case .nearby: return Theme.directSafe
            case .europe: return Theme.sky
            case .americas: return Theme.violet
            case .asia: return Theme.warmOrange
            }
        }

        func matches(_ row: LocationRow) -> Bool {
            switch self {
            case .all: return true
            case .nearby:
                return ["Turkey", "United Arab Emirates", "Armenia", "Georgia", "Qatar", "Cyprus", "Azerbaijan", "Oman", "Bahrain", "Saudi Arabia", "Israel", "Egypt", "Greece", "Bulgaria"]
                    .contains(row.country)
            case .europe:
                let cont = row.representative.continent.lowercased()
                if cont.contains("europe") { return true }
                return ["Germany", "Netherlands", "France", "United Kingdom", "Sweden", "Switzerland", "Austria", "Italy", "Spain", "Poland", "Finland", "Norway", "Denmark", "Ireland", "Belgium", "Czech Republic", "Romania", "Hungary", "Portugal"]
                    .contains(row.country)
            case .americas:
                let cont = row.representative.continent.lowercased()
                if cont.contains("america") { return true }
                return ["United States", "Canada", "Mexico", "Brazil", "Argentina", "Chile", "Colombia"]
                    .contains(row.country)
            case .asia:
                let cont = row.representative.continent.lowercased()
                if cont.contains("asia") || cont.contains("pacific") || cont.contains("oceania") { return true }
                return ["Singapore", "Japan", "Hong Kong", "South Korea", "Taiwan", "India", "Australia", "New Zealand", "Thailand", "Malaysia", "Vietnam"]
                    .contains(row.country)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                providerSection
                compactProtocolRow
                locationsHeader
                serverList
            }
            .padding(.horizontal, 14)
            .padding(.top, 38)
            .padding(.bottom, 10)
            .frame(maxHeight: .infinity, alignment: .top)

            Divider().opacity(0.35)
            runBar
        }
        .alert("Your VPN is currently connected", isPresented: $showLiveTunnelWarning) {
            Button("Keep Current VPN (Cancel)", role: .cancel) {}
            if state.providerKind != .surfshark {
                Button("Switch to Surfshark Direct Check") {
                    state.providerKind = .surfshark
                }
            }
            Button("Continue Live Tunnel Sweep", role: .destructive) {
                state.startSweep()
            }
        } message: {
            let activeName = state.activeConnectedVPN?.kind.displayName ?? "Your VPN"
            Text("\(activeName) is connected right now. Running a live tunnel sweep on \(state.providerKind.displayName) will temporarily disconnect it. Surfshark Direct Check tests servers without touching your active VPN.")
        }
    }

    // MARK: - Provider

    private var providerSection: some View {
        let isSafeDirect = state.providerKind == .surfshark
        let statusTint = isSafeDirect ? Theme.directSafe : Theme.liveTunnel
        return VStack(alignment: .leading, spacing: 6) {
            DetectedClientsPicker()

            HStack(spacing: 6) {
                Circle()
                    .fill(state.status.installed ? statusTint : Color.secondary.opacity(0.4))
                    .frame(width: 6, height: 6)
                Text(
                    isSafeDirect
                        ? "Safe check · keeps your active VPN connected"
                        : (state.status.loggedIn
                            ? "Live tunnel · switches your VPN while testing"
                            : state.status.detail)
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Compact Protocols Row (always visible above servers)

    @ViewBuilder
    private var compactProtocolRow: some View {
        if !state.protocols.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text("Protocol")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(state.protocols) { option in
                            let on = state.selectedProtocols.contains(option.id)
                            let vis = Theme.protocolVisual(for: option.id, title: option.title)
                            Button {
                                toggleProtocol(option.id)
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: vis.icon)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(on ? Color.white : vis.tint)
                                    Text(vis.shortLabel)
                                        .font(.system(size: 10.5, weight: on ? .semibold : .medium))
                                        .foregroundStyle(on ? Color.white : Color.primary.opacity(0.84))
                                }
                                .padding(.horizontal, 7.5)
                                .frame(height: 26)
                                .background(
                                    Capsule().fill(on ? vis.tint : vis.tint.opacity(0.11))
                                )
                                .overlay(
                                    Capsule().strokeBorder(vis.tint.opacity(on ? 0.0 : 0.25), lineWidth: 0.6)
                                )
                            }
                            .buttonStyle(.plain)
                            .help("\(option.title) — \(option.note)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Locations

    private var locationsHeader: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sky)
                Text("Servers")
                    .font(.system(size: 12, weight: .semibold))
                Text("\(state.selectedKeys.count) picked")
                    .font(Theme.metric(11, weight: .medium))
                    .foregroundStyle(state.selectedKeys.isEmpty ? Color.secondary : Theme.directSafe)
                Spacer()
                if !state.selectedKeys.isEmpty {
                    Button("Clear") {
                        state.clearSelection()
                        showSelectedOnly = false
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.danger)
                }
                Picker("", selection: $state.granularity) {
                    Text("City").tag(Granularity.city)
                    Text("Node").tag(Granularity.datacenter)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 96)
                .controlSize(.small)
                .help("City shows one server per city. Node shows every individual server.")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3.5) {
                    ForEach(QuickRegion.allCases) { region in
                        let active = regionFilter == region
                        Button {
                            regionFilter = region
                        } label: {
                            HStack(spacing: 3.5) {
                                Image(systemName: region.icon)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(active ? Color.white : region.tint)
                                Text(region.rawValue)
                                    .font(.system(size: 10, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? Color.white : Color.secondary)
                            }
                            .padding(.horizontal, 6.5)
                            .frame(height: 23)
                            .background(Capsule().fill(active ? region.tint : Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 6) {
                SearchField(placeholder: "Search city or country", text: $state.searchText)
                Menu {
                    Button("Select all shown") { state.selectAllVisible() }
                    Button("One per country") { state.selectOnePerVisibleCountry() }
                    Button(showSelectedOnly ? "Show all servers" : "Show picked only") {
                        showSelectedOnly.toggle()
                    }
                    Divider()
                    Button("Clear selection", role: .destructive) {
                        state.clearSelection()
                        showSelectedOnly = false
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 26, height: 26)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("More selection actions")
            }
        }
    }

    private var serverList: some View {
        let base = state.rows.filter { regionFilter.matches($0) }
        let rows = showSelectedOnly
            ? base.filter { state.selectedKeys.contains($0.id) }
            : base
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if rows.isEmpty {
                    Text(state.locations.isEmpty
                         ? "No server list loaded."
                         : (showSelectedOnly
                            ? "Nothing picked yet."
                            : "Nothing matches “\(state.searchText)”."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity)
                } else {
                    ForEach(rows) { row in
                        LocationRowView(
                            row: row,
                            isSelected: state.selectedKeys.contains(row.id),
                            granularity: state.granularity,
                            onToggle: { toggle(row) }
                        )
                    }
                }
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 3)
        }
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
    }

    private func toggle(_ row: LocationRow) {
        if state.selectedKeys.contains(row.id) {
            state.selectedKeys.remove(row.id)
        } else {
            state.selectedKeys.insert(row.id)
        }
    }

    // MARK: - Protocols

    private var protocolsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Protocols") {
                if !state.availablePorts.isEmpty {
                    Text(state.selectedPorts.count == 1
                         ? "1 port" : "\(state.selectedPorts.count) ports")
                        .font(Theme.metric(10))
                        .foregroundStyle(.secondary)
                }
            }

            if state.protocols.isEmpty {
                Text("No protocols reported by this client.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Hint("Selecting a protocol reveals the ports it came back with. The port matters "
                     + "as much as the protocol — port 443 is the hardest one to block, and it is "
                     + "the one worth trying first.")

                ForEach(state.protocols) { option in
                    ProtocolCard(
                        option: option,
                        isSelected: state.selectedProtocols.contains(option.id),
                        selectedPorts: $state.selectedPorts,
                        onToggle: { toggleProtocol(option.id) }
                    )
                }

                if !state.availablePorts.isEmpty {
                    FlowRow(spacing: 8) {
                        Button("Common") { selectPorts(state.commonPorts) }
                        Button("All") { selectPorts(state.availablePorts) }
                        Button("None") { state.selectedPorts.removeAll() }
                    }
                    .controlSize(.small)
                    .font(.system(size: 11))
                }
            }
        }
    }

    private func toggleProtocol(_ id: String) {
        if state.selectedProtocols.contains(id) {
            state.selectedProtocols.remove(id)
        } else {
            state.selectedProtocols.insert(id)
            // A protocol just turned on may offer none of the pinned ports.
            if let option = state.protocols.first(where: { $0.id == id }),
               !option.ports.isEmpty,
               state.selectedPorts.isDisjoint(with: Set(option.ports)) {
                state.selectedPorts.insert(option.ports[0])
            }
        }
    }

    private func selectPorts(_ ports: [Int]) {
        state.selectedPorts = Set(ports)
    }

    // MARK: - Options

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Sweep")

            Toggle("Fetch probe after ping", isOn: $state.options.runFetchProbe)
                .help("A route can answer ping and still carry no traffic; this is what catches that")
            Toggle("Randomise order", isOn: $state.options.randomizeOrder)

            Stepper(value: $state.options.connectTimeout, in: 10...120, step: 5) {
                optionRow("Connect timeout", "\(Int(state.options.connectTimeout))s")
            }
            Stepper(value: $state.options.pingCount, in: 1...20) {
                optionRow("Ping count", "\(state.options.pingCount)")
            }
            Stepper(value: $state.options.settleSeconds, in: 0...5, step: 0.5) {
                optionRow("Settle", String(format: "%.1fs", state.options.settleSeconds))
            }
            Stepper(value: $state.options.cooldownSeconds, in: 0...5, step: 0.25) {
                optionRow("Cooldown", String(format: "%.2fs", state.options.cooldownSeconds))
            }

            VStack(alignment: .leading, spacing: 5) {
                optionRow("Ping host", "")
                TextField("", text: $state.probeHost)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                optionRow("Fetch URL", "")
                TextField("", text: $state.probeURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
            }
            .padding(.top, 2)

            Button("Measure with no tunnel") { state.measureBaseline() }
                .controlSize(.small)
                .font(.system(size: 11))
                .disabled(state.engine.isRunning)
        }
        .toggleStyle(.checkbox)
        .font(.system(size: 11))
    }

    private func optionRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
            Spacer(minLength: 4)
            Text(value)
                .font(Theme.metric(11))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Run bar

    private var runBar: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(routeCountText)
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Text(estimateText)
                    .font(Theme.metric(11))
                    .foregroundStyle(.secondary)
            }

            KeepLogQuestion()

            if state.engine.isRunning {
                Button(role: .destructive) {
                    state.stopSweep()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RouteCapsuleButtonStyle(tint: Theme.color(for: .failed), prominent: true))
            } else {
                let runTint: Color = state.providerManagesSystemTunnel ? Theme.liveTunnel : Theme.directSafe
                Button {
                    if state.providerManagesSystemTunnel && state.activeConnectedVPN != nil {
                        showLiveTunnelWarning = true
                    } else {
                        state.startSweep()
                    }
                } label: {
                    Label(
                        "Start Sweep",
                        systemImage: state.providerManagesSystemTunnel ? "bolt.fill" : "play.fill"
                    )
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RouteCapsuleButtonStyle(tint: runTint, prominent: true))
                .disabled(state.targets.isEmpty || !state.status.isDrivable)
            }
        }
        .padding(14)
    }

    private var routeCountText: String {
        let count = state.targets.count
        return count == 1 ? "1 route" : "\(count) routes"
    }

    private var estimateText: String {
        let seconds = state.estimatedSeconds
        guard seconds >= 1 else { return "" }
        if seconds < 90 { return "≈\(Int(seconds.rounded()))s" }
        let minutes = Int((seconds / 60).rounded())
        return "≈\(minutes) min"
    }
}
