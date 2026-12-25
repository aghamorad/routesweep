import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var tourStep: Int? = nil
    @State private var pendingUpdate: UpdateInfo? = nil
    @State private var showUpdateAlert = false
    @State private var showMoreApps = false

    private static let tourDoneKey = "routesweep.tourDone.v1"

    private var consentAlertPresented: Binding<Bool> {
        Binding(
            get: { state.pendingConsentAction != nil },
            set: { if !$0 { state.pendingConsentAction = nil } }
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let isCompact = proxy.size.width < 1000
            let showSubtitle = proxy.size.width >= 1120
            let panelWidth = isCompact
                ? 304
                : min(Theme.panelWidth, max(310, proxy.size.width * 0.32))
            RouteGlassGroup(spacing: 14) {
                HStack(spacing: 14) {
                    Group {
                        if state.uiMode == .simple {
                            SimplePanel()
                        } else {
                            ConfigPanel()
                        }
                    }
                    .frame(width: panelWidth)
                    .background {
                        RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                            .fill(Theme.windowGround(colorScheme))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
                    .routeGlassChrome(
                        in: RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.35), lineWidth: 0.75)
                    )

                    VStack(spacing: 0) {
                        integratedHeader(isCompact: isCompact, showSubtitle: showSubtitle)
                        Divider().opacity(0.35)

                        if let banner = state.banner {
                            bannerBar(banner)
                            Divider().opacity(0.35)
                        }
                        if let error = state.engine.errorMessage {
                            bannerBar(error, tint: Theme.color(for: .failed))
                            Divider().opacity(0.35)
                        }
                        if state.uiMode == .simple {
                            SimpleResults()
                        } else {
                            ResultsPanel()
                        }

                        Divider().opacity(0.35)
                        statusBar
                    }
                    .frame(minWidth: isCompact ? 0 : 520, maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                            .fill(Theme.stageSurface(colorScheme))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
                    .routeGlassChrome(
                        in: RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.35), lineWidth: 0.75)
                    )
                }
                .padding(6)
            }
        }
        .ignoresSafeArea(.all, edges: .top)
        .background(Color.clear)
        .frame(minWidth: 900, minHeight: 700)
        .overlayPreferenceValue(TourTargetPreferenceKey.self) { anchors in
            GuidedTourOverlay(anchors: anchors, stepIndex: $tourStep) {
                state.defaults.set(true, forKey: Self.tourDoneKey)
            }
        }
        .alert(
            state.activeVPNDisplayName != nil
                ? "Live tunnel sweep will switch your active VPN"
                : "Allow live tunnel switching?",
            isPresented: consentAlertPresented
        ) {
            Button("Cancel", role: .cancel) {
                state.pendingConsentAction = nil
            }
            if state.providerKind != .surfshark {
                Button("Use Surfshark Direct Check") {
                    let wasLazy = state.pendingConsentAction == .lazySweep
                    state.pendingConsentAction = nil
                    state.providerKind = .surfshark
                    Task {
                        await state.refreshAll()
                        if wasLazy {
                            state.startLazySweep()
                        }
                    }
                }
            }
            Button(state.pendingConsentAction == .lazySweep ? "Allow Live Tunnel Lazy 10m" : "Allow Live Tunnel Sweep", role: .destructive) {
                state.confirmPendingConsent()
            }
        } message: {
            let count = state.targets.count
            let activePrefix = state.activeVPNDisplayName.map {
                "\($0) is connected right now and will be disconnected while testing. "
            } ?? ""
            Text("\(activePrefix)\(state.providerKind.displayName) tests \(count) live tunnel \(count == 1 ? "route" : "routes") by connecting and disconnecting one server at a time. Surfshark Direct Check checks servers without touching your VPN.")
        }
        .alert("A new update is ready", isPresented: $showUpdateAlert, presenting: pendingUpdate) { info in
            Button("Later", role: .cancel) {}
            Button("Update Now") {
                state.banner = "Downloading and verifying RouteSweep v\(info.latestVersion)… RouteSweep will relaunch automatically."
                Task {
                    do {
                        try await UpdateChecker.downloadAndInstall(info)
                    } catch {
                        state.banner = "Automatic update failed: \(error.localizedDescription)"
                    }
                }
            }
        } message: { info in
            Text("RouteSweep v\(info.latestVersion) is ready (\(info.summary)). Clicking Update Now downloads, verifies, installs, and restarts RouteSweep automatically.")
        }
        .task {
            await state.loadIfNeeded()
            if !state.skipSystemVPNProbe && !state.defaults.bool(forKey: Self.tourDoneKey) {
                state.uiMode = .simple
                try? await Task.sleep(nanoseconds: 300_000_000)
                withAnimation(.easeOut(duration: 0.2)) {
                    tourStep = 0
                }
            }
            guard !state.skipSystemVPNProbe else { return }
            let info = await UpdateChecker.check()
            if info.updateAvailable {
                pendingUpdate = info
                showUpdateAlert = true
            }
        }
    }

    // MARK: - Integrated Liquid Glass Header

    private func integratedHeader(isCompact: Bool, showSubtitle: Bool = true) -> some View {
        let isSafeDirect = !state.providerManagesSystemTunnel
        let headerTint = isSafeDirect ? Theme.directSafe : Theme.liveTunnel
        let busy = state.engine.isRunning || state.engine.isStopping
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                SemanticIconBadge(
                    systemImage: isSafeDirect ? "checkmark.shield.fill" : "bolt.horizontal.fill",
                    tint: headerTint,
                    size: 28
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.providerKind.displayName)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if showSubtitle && !isCompact {
                        Text(isSafeDirect
                             ? "Direct check · VPN stays on"
                             : "Live tunnel · switches VPN")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .help(isSafeDirect
                  ? "Direct endpoint reachability check · your active VPN stays untouched"
                  : "Live tunnel verification · requires explicit consent before switching tunnels")

            Spacer(minLength: 6)

            if state.engine.isRunning || state.engine.isStopping {
                runningChip
            }

            Button {
                state.requestStartLazySweep()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 11, weight: .semibold))
                    Text(isCompact ? "10m" : "Lazy 10m")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.liveTunnel)
                .padding(.horizontal, isCompact ? 8 : 10)
                .frame(minWidth: 28, minHeight: 28)
                .background(Capsule().fill(Theme.liveTunnel.opacity(0.15)))
                .overlay(Capsule().strokeBorder(Theme.liveTunnel.opacity(0.42), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(busy || !state.status.isDrivable || state.locations.isEmpty)
            .opacity((busy || !state.status.isDrivable || state.locations.isEmpty) ? 0.45 : 1.0)
            .help("10-Minute Lazy Mode: automatically picks smart routes worldwide (excluding Israel) and finishes within 10 minutes")
            .accessibilityLabel("Start 10-minute Lazy Mode sweep")

            Button {
                state.uiMode = .simple
                withAnimation(.easeOut(duration: 0.2)) {
                    tourStep = 0
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "safari")
                        .font(.system(size: 11, weight: .semibold))
                    if !isCompact {
                        Text("Guide")
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, isCompact ? 8 : 10)
                .frame(minWidth: 28, minHeight: 28)
                .background(Capsule().fill(Theme.accent.opacity(0.14)))
                .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.42), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(busy)
            .help("Take the 30-second interactive guide")
            .accessibilityLabel("Open interactive guide")

            Picker("", selection: $state.uiMode) {
                ForEach(UIMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: isCompact ? 142 : 158)
            .disabled(busy)
            .tourTarget(.mode)
            .accessibilityLabel("Sweep mode")
            .help("Simple picks the settings for you and explains the result. Advanced exposes every server, protocol, port, and option.")

            Button {
                Task { await state.refreshAll() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sky)
                    .frame(width: 28, height: 28)
                    .background(Theme.sky.opacity(0.13), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(state.isRefreshing || busy)
            .opacity((state.isRefreshing || busy) ? 0.45 : 1.0)
            .help("Re-read detected VPN clients and server lists")
            .accessibilityLabel("Refresh VPN clients and server list")

            Button {
                exportCSV()
            } label: {
                let hasResults = !state.engine.results.isEmpty
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(hasResults ? Theme.directSafe : Color.secondary.opacity(0.5))
                    .frame(width: 28, height: 28)
                    .background(hasResults ? Theme.directSafe.opacity(0.13) : Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(state.engine.results.isEmpty)
            .help("Export results as CSV")
            .accessibilityLabel("Export results as CSV")

            Button {
                state.engine.clearResults()
            } label: {
                let canClear = state.engine.accounting.scheduled > 0 && !busy
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(canClear ? Theme.danger : Color.secondary.opacity(0.5))
                    .frame(width: 28, height: 28)
                    .background(canClear ? Theme.danger.opacity(0.13) : Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(state.engine.accounting.scheduled == 0 || busy)
            .help("Clear results")
            .accessibilityLabel("Clear sweep results")

            Button {
                NSApp.keyWindow?.toggleFullScreen(nil)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Toggle Full Screen")
            .accessibilityLabel("Toggle full screen")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var runningChip: some View {
        let tint = state.engine.isStopping ? Theme.liveTunnel : Theme.accent
        return HStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.6)
                .frame(width: 12, height: 12)
            Text(state.engine.isStopping
                 ? "Stopping…"
                 : "\(state.engine.completedCount)/\(state.engine.totalCount)")
                .font(Theme.metric(11, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(tint.opacity(0.16)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 0.6))
        .fixedSize()
    }

    // MARK: - Banner

    private func bannerBar(_ text: String, tint: Color = Theme.accent) -> some View {
        HStack(spacing: 8) {
            Image(systemName: tint == Theme.color(for: .failed) ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                state.banner = nil
                state.engine.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss notice")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10))
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(state.status.isDrivable ? Theme.directSafe : Color.secondary.opacity(0.5))
                .frame(width: 7, height: 7)
            Text(state.providerKind.displayName)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
            Text(statusSummary)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            if state.engine.isRunning || state.engine.isStopping {
                Text("·").foregroundStyle(.tertiary)
                Text(state.engine.activity)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if state.catalogMetadata.totalServers > 0 || state.catalogMetadata.state.isFailure {
                Text("·").foregroundStyle(.tertiary)
                Text(state.catalogMetadata.summaryLine)
                    .font(.system(size: 10, weight: state.catalogMetadata.state.isFailure ? .semibold : .regular))
                    .foregroundStyle(state.catalogMetadata.state.isFailure ? Theme.danger : Color.secondary.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            Button("More Apps") {
                showMoreApps.toggle()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .fixedSize()
            .popover(isPresented: $showMoreApps, arrowEdge: .top) {
                moreAppsPopover
            }

            Text("·").foregroundStyle(.tertiary)

            HStack(spacing: 3.5) {
                if let url = Bundle.main.url(forResource: "benign-monster-octopus", withExtension: "png"),
                   let raw = NSImage(contentsOf: url) {
                    let mark: NSImage = {
                        let copy = (raw.copy() as? NSImage) ?? raw
                        copy.isTemplate = true
                        return copy
                    }()
                    Image(nsImage: mark)
                        .renderingMode(.template)
                        .interpolation(.high)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(height: 9)
                        .accessibilityHidden(true)
                }
                Text("Made by Morad")
                    .font(.system(size: 7.5, weight: .regular))
            }
            .foregroundStyle(.secondary.opacity(0.30))
            .fixedSize()
            .help("Benign Monster")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Made by Morad, Benign Monster")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var moreAppsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("More Apps by Morad")
                .font(.system(size: 13, weight: .bold, design: .rounded))
            moreAppLink("Housekeeper (macOS)", subtitle: "Safe Mac cleaner, uninstaller & VPN toolkit", url: "https://github.com/aghamorad/Housekeeper")
            moreAppLink("Housekeeper for Windows", subtitle: "Safe quarantine cleaner, Clean VPN & DNS helper", url: "https://github.com/aghamorad/Housekeeper-Windows")
            moreAppLink("Bookbind", subtitle: "Combine loose audio tracks into chaptered M4B audiobooks", url: "https://github.com/aghamorad/bookbind")
            moreAppLink("Virastar", subtitle: "Persian writing, voice dictation & editing studio", url: "https://github.com/aghamorad/virastar")
        }
        .padding(14)
        .frame(width: 300)
    }

    private func moreAppLink(_ title: String, subtitle: String, url: String) -> some View {
        Button {
            if let u = URL(string: url) { NSWorkspace.shared.open(u) }
            showMoreApps = false
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.primary)
                    Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.accent)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }

    private var statusSummary: String {
        if !state.providerManagesSystemTunnel {
            return "direct check"
        }
        switch state.status.cliState {
        case .untrustedPathRejected: return "CLI blocked"
        case .incompatible: return "CLI incompatible"
        case .stale: return "CLI moved/missing"
        case .missing:
            return state.status.installed ? "CLI missing" : "not installed"
        case .verified, .recoveredAfterMove:
            guard state.status.installed else { return "not installed" }
            return state.status.loggedIn ? "ready" : "signed out"
        }
    }

    // MARK: - Export

    private func exportCSV() {
        let run = state.currentRun()
        guard !run.results.isEmpty else {
            state.banner = "Nothing to export yet."
            return
        }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = RunHistory.suggestedFileName(for: run)
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try RunHistory.csv(for: run).write(to: url, atomically: true, encoding: .utf8)
            RunHistory.append(run)
            state.banner = "Saved \(url.lastPathComponent)"
        } catch {
            state.banner = "Could not write the file: \(error.localizedDescription)"
        }
    }
}
