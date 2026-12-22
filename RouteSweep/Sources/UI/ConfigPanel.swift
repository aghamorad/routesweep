import SwiftUI

struct ConfigPanel: View {
    @EnvironmentObject var state: AppState
    @State private var showSelectedOnly = false
    @State private var activeTab: ConfigTab = .servers

    private enum ConfigTab: String, CaseIterable, Identifiable {
        case servers = "Servers"
        case protocols = "Protocols"
        case options = "Options"

        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                providerSection

                Picker("", selection: $activeTab) {
                    ForEach(ConfigTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                switch activeTab {
                case .servers:
                    compactProtocolRow
                    locationsHeader
                    serverList
                case .protocols:
                    ScrollView {
                        protocolsSection
                            .padding(.bottom, 6)
                    }
                case .options:
                    ScrollView {
                        optionsSection
                            .padding(.bottom, 6)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 38)
            .padding(.bottom, 10)
            .frame(maxHeight: .infinity, alignment: .top)

            Divider().opacity(0.35)
            runBar
        }
    }

    // MARK: - Provider

    private var providerSection: some View {
        let isSafeDirect = !state.providerManagesSystemTunnel
        let statusTint = isSafeDirect ? Theme.directSafe : Theme.liveTunnel
        return VStack(alignment: .leading, spacing: 5) {
            DetectedClientsPicker()

            HStack(spacing: 6) {
                Circle()
                    .fill(state.status.isDrivable ? statusTint : Color.secondary.opacity(0.45))
                    .frame(width: 6, height: 6)
                Text(
                    isSafeDirect
                        ? "Direct endpoint check · VPN stays on"
                        : (state.status.loggedIn
                            ? "Live tunnel · asks before switching VPN"
                            : state.status.detail)
                )
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - Compact Protocols Row (always visible above servers)

    @ViewBuilder
    private var compactProtocolRow: some View {
        if !state.protocols.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text("Protocols")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if state.providerKind.supportsPorts && !state.selectedPorts.isEmpty {
                        Button("\(state.selectedPorts.count) \(state.selectedPorts.count == 1 ? "port" : "ports")") {
                            activeTab = .protocols
                        }
                        .buttonStyle(.plain)
                        .font(Theme.metric(10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .help("Open Protocols & Ports tab")
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(state.protocols) { option in
                            let testable = option.availability.isTestable
                            let on = testable && state.selectedProtocols.contains(option.id)
                            let vis = Theme.protocolVisual(for: option.id, title: option.title)
                            Button {
                                guard testable else { return }
                                toggleProtocol(option.id)
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: testable ? vis.icon : "slash.circle")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(!testable ? Color.secondary.opacity(0.82) : (on ? Color.white : vis.tint))
                                    Text(vis.shortLabel)
                                        .font(.system(size: 10.5, weight: on ? .semibold : .medium))
                                        .foregroundStyle(!testable ? Color.secondary.opacity(0.88) : (on ? Color.white : Color.primary.opacity(0.88)))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 7.5)
                                .frame(height: 25)
                                .background(
                                    Capsule().fill(!testable ? Color.primary.opacity(0.06) : (on ? vis.tint : vis.tint.opacity(0.12)))
                                )
                                .overlay(
                                    Capsule().strokeBorder(!testable ? Color.primary.opacity(0.16) : vis.tint.opacity(on ? 0.0 : 0.28), lineWidth: 0.65)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(!testable || state.engine.isRunning)
                            .help(testable
                                  ? "\(option.title) (\(option.availability.badgeLabel)) — \(option.note)"
                                  : "\(option.title) (\(option.availability.badgeLabel)) — \(option.note)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Locations

    private var locationsHeader: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "server.rack")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.sky)
                Text("Servers")
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                Text("\(state.selectedKeys.count) picked")
                    .font(Theme.metric(10.5, weight: .medium))
                    .foregroundStyle(state.selectedKeys.isEmpty ? Color.secondary : Theme.directSafe)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 4)
                if !state.selectedKeys.isEmpty {
                    Button("Clear") {
                        state.clearSelection()
                        showSelectedOnly = false
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.danger)
                    .fixedSize()
                }
                Picker("", selection: $state.granularity) {
                    Text("City").tag(Granularity.city)
                    Text("Node").tag(Granularity.datacenter)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 88)
                .controlSize(.small)
                .disabled(state.engine.isRunning)
                .help("City shows one standard server per city. Node shows every individual server and static IP.")
            }

            if state.catalogMetadata.totalServers > 0 || state.catalogMetadata.state.isFailure {
                Text(state.catalogMetadata.summaryLine)
                    .font(.system(size: 9.5, weight: state.catalogMetadata.state.isFailure ? .semibold : .regular))
                    .foregroundStyle(state.catalogMetadata.state.isFailure ? Theme.danger : Color.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            FlowRow(spacing: 4) {
                ForEach(QuickRegionFilter.allCases) { region in
                    let active = state.regionFilter == region
                    Button {
                        state.regionFilter = region
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: icon(for: region))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(active ? Color.white : tint(for: region))
                            Text(region.shortTitle)
                                .font(.system(size: 10, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? Color.white : Color.primary.opacity(0.78))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .frame(height: 24)
                        .background(Capsule().fill(active ? tint(for: region) : Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 6) {
                SearchField(placeholder: "Search city, country, or host", text: $state.searchText)
                Menu {
                    Button("Select all shown (\(state.rows.count))") { state.selectAllVisible() }
                    Button("One per country") { state.selectOnePerVisibleCountry() }
                    Button(showSelectedOnly ? "Show all servers" : "Show picked only") {
                        showSelectedOnly.toggle()
                    }
                    Divider()
                    Button("Refresh server list") {
                        state.refreshProviderLocations()
                    }
                    .disabled(state.isRefreshing || state.engine.isRunning)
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
                .help("Selection and catalog refresh actions")
            }
        }
    }

    private func icon(for region: QuickRegionFilter) -> String {
        switch region {
        case .all: return "globe"
        case .nearby: return "location.fill"
        case .europe: return "globe.europe.africa.fill"
        case .americas: return "globe.americas.fill"
        case .asia: return "globe.asia.australia.fill"
        }
    }

    private func tint(for region: QuickRegionFilter) -> Color {
        switch region {
        case .all: return Theme.accent
        case .nearby: return Theme.directSafe
        case .europe: return Theme.sky
        case .americas: return Theme.violet
        case .asia: return Theme.warmOrange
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
                         ? (state.catalogMetadata.note ?? "No server list loaded.")
                         : (showSelectedOnly
                            ? "Nothing picked yet."
                            : "Nothing matches “\(state.searchText)”."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 16)
                        .padding(.horizontal, 10)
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
        guard !state.engine.isRunning else { return }
        if state.selectedKeys.contains(row.id) {
            state.selectedKeys.remove(row.id)
        } else {
            state.selectedKeys.insert(row.id)
        }
    }

    // MARK: - Protocols

    private var protocolsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Protocols & Ports") {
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
                Hint(state.providerManagesSystemTunnel
                     ? "Each selected protocol (and port on Windscribe) multiplies the route plan. Port 443 is usually the hardest to block."
                     : "Surfshark direct mode checks TCP/TLS control endpoints only. UDP protocols require an authenticated tunnel and are honestly marked non-testable here.")

                ForEach(state.protocols) { option in
                    ProtocolCard(
                        option: option,
                        isSelected: state.selectedProtocols.contains(option.id),
                        selectedPorts: $state.selectedPorts,
                        onToggle: { toggleProtocol(option.id) }
                    )
                }

                if !state.availablePorts.isEmpty {
                    FlowRow(spacing: 6) {
                        Button("Common ports") { selectPorts(state.commonPorts) }
                        Button("All ports") { selectPorts(state.availablePorts) }
                        Button("Clear ports") { state.selectedPorts.removeAll() }
                    }
                    .controlSize(.small)
                    .font(.system(size: 11))
                }
            }
        }
    }

    private func toggleProtocol(_ id: String) {
        guard let option = state.protocols.first(where: { $0.id == id }),
              option.availability.isTestable else { return }
        if state.selectedProtocols.contains(id) {
            state.selectedProtocols.remove(id)
        } else {
            state.selectedProtocols.insert(id)
            if !option.ports.isEmpty,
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
        VStack(alignment: .leading, spacing: 9) {
            SectionHeader("Sweep Options")

            Toggle("Fetch real page after tunnel connect", isOn: $state.options.runFetchProbe)
                .help("Verifies a live tunnel actually carries web traffic (applies to Windscribe and ExpressVPN).")
                .disabled(!state.providerManagesSystemTunnel || state.engine.isRunning)
            Toggle("Randomise route order", isOn: $state.options.randomizeOrder)
                .disabled(state.engine.isRunning)

            Stepper(value: $state.options.connectTimeout, in: 10...120, step: 5) {
                optionRow("Connect timeout", "\(Int(state.options.connectTimeout))s")
            }
            .disabled(state.engine.isRunning)

            Stepper(value: $state.options.pingCount, in: 1...20) {
                optionRow("Ping count", "\(state.options.pingCount)")
            }
            .disabled(state.engine.isRunning)

            Stepper(value: $state.options.settleSeconds, in: 0...5, step: 0.5) {
                optionRow("Settle", String(format: "%.1fs", state.options.settleSeconds))
            }
            .disabled(state.engine.isRunning)

            Stepper(value: $state.options.cooldownSeconds, in: 0...5, step: 0.25) {
                optionRow("Cooldown", String(format: "%.2fs", state.options.cooldownSeconds))
            }
            .disabled(state.engine.isRunning)

            VStack(alignment: .leading, spacing: 5) {
                optionRow("Ping host", "")
                TextField("", text: $state.probeHost)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .disabled(state.engine.isRunning)
                optionRow("Fetch URL", "")
                TextField("", text: $state.probeURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .disabled(state.engine.isRunning)
            }
            .padding(.top, 2)

            HStack(spacing: 8) {
                Button("Measure baseline") { state.measureBaseline() }
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .disabled(state.engine.isRunning || state.engine.isStopping)
                Button("Refresh server list") { state.refreshProviderLocations() }
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .disabled(state.isRefreshing || state.engine.isRunning || state.engine.isStopping)
            }
            .padding(.top, 2)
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
        let isSafeDirect = !state.providerManagesSystemTunnel
        let modeTint = isSafeDirect ? Theme.directSafe : Theme.liveTunnel
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(state.routeCountBreakdownText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if !estimateText.isEmpty {
                    Text(estimateText)
                        .font(Theme.metric(11))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }

            KeepLogQuestion()

            if state.engine.isStopping {
                Label("Stopping…", systemImage: "hourglass")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(Capsule().fill(Theme.liveTunnel.opacity(0.75)))
                    .accessibilityLabel("Stopping sweep")
            } else if state.engine.isRunning {
                Button(role: .destructive) {
                    state.stopSweep()
                } label: {
                    Label("Stop Sweep", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RouteCapsuleButtonStyle(tint: Theme.danger, prominent: true))
            } else {
                Button {
                    state.requestStartSweep()
                } label: {
                    Label(
                        isSafeDirect ? "Start Direct Check" : "Start Live Tunnel Sweep",
                        systemImage: isSafeDirect ? "checkmark.shield.fill" : "bolt.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(RouteCapsuleButtonStyle(tint: modeTint, prominent: true))
                .disabled(state.targets.isEmpty || !state.status.isDrivable)
            }
        }
        .padding(14)
    }

    private var estimateText: String {
        let seconds = state.estimatedSeconds
        guard seconds >= 1 else { return "" }
        if seconds < 90 { return "≈\(Int(seconds.rounded()))s" }
        let minutes = Int((seconds / 60).rounded())
        return "≈\(minutes) min"
    }
}
