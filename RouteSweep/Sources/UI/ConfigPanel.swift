import SwiftUI

struct ConfigPanel: View {
    @EnvironmentObject var state: AppState
    @State private var showLiveTunnelWarning = false
    @State private var showSelectedOnly = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    providerSection
                    locationsSection
                    protocolsSection
                    optionsSection
                }
                .padding(.horizontal, 14)
                .padding(.top, 38)
                .padding(.bottom, 14)
            }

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
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Detected VPN Clients") {
                if state.detectedClientsCount > 0 {
                    Text("\(state.detectedClientsCount) installed")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.color(for: .excellent))
                }
            }

            DetectedClientsPicker()

            statusBadge
        }
    }

    private var statusBadge: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                Text(statusHeadline)
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 2)
                if state.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.6)
                }
            }

            if let ip = state.status.publicIP, !ip.isEmpty {
                Text("Public IP \(ip)")
                    .font(Theme.metric(10))
                    .foregroundStyle(.secondary)
            }

            if let advisory = state.status.advisory {
                Text(advisory)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !state.status.installed {
                Text(state.status.detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6)
        )
    }

    private var statusColor: Color {
        if !state.status.installed { return Theme.color(for: .failed) }
        if !state.status.loggedIn { return Theme.color(for: .usable) }
        switch state.status.tunnel {
        case .connected: return Theme.color(for: .excellent)
        case .connecting, .disconnecting: return Theme.color(for: .usable)
        default: return Theme.color(for: .good)
        }
    }

    private var statusHeadline: String {
        guard state.status.installed else { return "Client not installed" }
        guard state.status.loggedIn else { return "Not signed in" }
        return state.status.tunnel.rawValue.capitalized
    }

    // MARK: - Locations

    private var locationsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Servers") {
                HStack(spacing: 6) {
                    if state.providerKind == .windscribe || state.providerKind == .surfshark {
                        Button {
                            state.refreshProviderLocations()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.plain)
                        .help("Re-download the \(state.providerKind.displayName) server list")
                    }
                    Text("\(state.selectedKeys.count) of \(state.rows.count)")
                        .font(Theme.metric(10))
                        .foregroundStyle(.secondary)
                }
            }

            Picker("", selection: $state.granularity) {
                ForEach(Granularity.allCases) { g in
                    Text(g.title).tag(g)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help(state.granularity == .city
                  ? "Shows one server per city. Switch to Every datacenter to pick each machine separately."
                  : "Shows every server separately so you can pick individual machines.")

            Hint(state.granularity == .city
                 ? "One server per city. Switch to Every datacenter to pick the individual servers "
                    + "inside a city — they do not fail together, and the good one is often not the first."
                 : "Every server is listed separately. Pick a country, then tick the machines to test.")

            SearchField(placeholder: "Search city, country or node", text: $state.searchText)

            HStack(spacing: 5) {
                RoutePresetChip(title: "All", tint: Theme.accent, enabled: !state.rows.isEmpty, help: "Tick every visible server.") {
                    state.selectAllVisible()
                }
                RoutePresetChip(title: "1 / Country", tint: Theme.accentDeep, enabled: !state.rows.isEmpty, help: "Pick one server per country.") {
                    state.selectOnePerVisibleCountry()
                }
                RoutePresetChip(title: "Picked", tint: Theme.directSafe, enabled: !state.selectedKeys.isEmpty || showSelectedOnly, active: showSelectedOnly, help: "Show only ticked servers.") {
                    showSelectedOnly.toggle()
                }
                RoutePresetChip(title: "Clear", tint: Theme.danger, enabled: !state.selectedKeys.isEmpty, help: "Untick all servers.") {
                    state.clearSelection()
                    showSelectedOnly = false
                }
            }

            HStack {
                Menu("Pick by country…") {
                    let countries = state.countries
                    if countries.isEmpty {
                        Text("No servers loaded")
                    } else {
                        ForEach(countries, id: \.self) { country in
                            Button(country) { state.select(country: country) }
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.accent)
                .fixedSize()
                Spacer()
            }

            serverList
        }
    }

    private var serverList: some View {
        let base = state.rows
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
                        .padding(.vertical, 10)
                        .padding(.horizontal, 4)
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
        .frame(height: 210)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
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
                Button {
                    if state.providerManagesSystemTunnel && state.activeConnectedVPN != nil {
                        showLiveTunnelWarning = true
                    } else {
                        state.startSweep()
                    }
                } label: {
                    Label("Run sweep", systemImage: "bolt.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RouteCapsuleButtonStyle(tint: Theme.accent, prominent: true))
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
