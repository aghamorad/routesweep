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
    @State private var showLazyLiveTunnelWarning = false

    private static let tourDoneKey = "routesweep.tourDone.v1"

    var body: some View {
        GeometryReader { proxy in
            let isCompact = proxy.size.width < 1000
            let panelWidth = isCompact
                ? 300
                : min(Theme.panelWidth, max(300, proxy.size.width * 0.32))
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
                    integratedHeader(isCompact: isCompact)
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
                UserDefaults.standard.set(true, forKey: Self.tourDoneKey)
            }
        }
        .alert("Your VPN is currently connected", isPresented: $showLazyLiveTunnelWarning) {
            Button("Keep Current VPN (Cancel)", role: .cancel) {}
            if state.providerKind != .surfshark {
                Button("Switch to Surfshark Lazy 10m") {
                    state.providerKind = .surfshark
                    Task {
                        await state.refreshAll()
                        state.startLazySweep()
                    }
                }
            }
            Button("Run Live Tunnel Lazy 10m", role: .destructive) {
                state.startLazySweep()
            }
        } message: {
            let activeName = state.activeConnectedVPN?.kind.displayName ?? "Your VPN"
            Text("\(activeName) is connected right now. Running a live tunnel Lazy Mode sweep on \(state.providerKind.displayName) will temporarily disconnect it. Surfshark Direct Check tests servers worldwide without touching your active VPN.")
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
            if !UserDefaults.standard.bool(forKey: Self.tourDoneKey) {
                state.uiMode = .simple
                try? await Task.sleep(nanoseconds: 300_000_000)
                withAnimation(.easeOut(duration: 0.2)) {
                    tourStep = 0
                }
            }
            let info = await UpdateChecker.check()
            if info.updateAvailable {
                pendingUpdate = info
                showUpdateAlert = true
            }
        }
    }

    // MARK: - Integrated Liquid Glass Header

    private func integratedHeader(isCompact: Bool) -> some View {
        let isSafeDirect = !state.providerManagesSystemTunnel
        let headerTint = isSafeDirect ? Theme.directSafe : Theme.liveTunnel
        return HStack(spacing: 10) {
            HStack(spacing: 9) {
                SemanticIconBadge(
                    systemImage: isSafeDirect ? "checkmark.shield.fill" : "bolt.horizontal.fill",
                    tint: headerTint,
                    size: 28
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.providerKind.displayName)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    if !isCompact {
                        Text(isSafeDirect
                             ? "Direct cluster check · active VPN untouched"
                             : "Live tunnel check · finds working routes")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .help(isSafeDirect
                  ? "Direct cluster check · active VPN untouched"
                  : "Find the VPN route that carries real traffic")

            Spacer(minLength: 8)

            if state.engine.isRunning {
                runningChip
            }

            Button {
                if state.providerManagesSystemTunnel && state.activeConnectedVPN != nil {
                    state.applyLazyMode()
                    showLazyLiveTunnelWarning = true
                } else {
                    state.startLazySweep()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 11, weight: .semibold))
                    Text(isCompact ? "10m" : "Lazy 10m")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Theme.liveTunnel)
                .padding(.horizontal, isCompact ? 8 : 10)
                .frame(minWidth: 28, minHeight: 28)
                .background(Capsule().fill(Theme.liveTunnel.opacity(0.15)))
                .overlay(Capsule().strokeBorder(Theme.liveTunnel.opacity(0.42), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .disabled(state.engine.isRunning || !state.status.isDrivable || state.locations.isEmpty)
            .help("10-Minute Lazy Mode: automatically picks smart routes worldwide (excluding Israel) and finishes within 10 minutes")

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
                    }
                }
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, isCompact ? 8 : 10)
                .frame(minWidth: 28, minHeight: 28)
                .background(Capsule().fill(Theme.accent.opacity(0.14)))
                .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.42), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .help("Take the 30-second interactive guide")

            Picker("", selection: $state.uiMode) {
                ForEach(UIMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: isCompact ? 146 : 164)
            .tourTarget(.mode)
            .help("Simple picks the settings for you and explains the result. "
                  + "Advanced exposes every control.")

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
            .disabled(state.isRefreshing || state.engine.isRunning)
            .help("Re-read detected VPN clients and server lists")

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

            Button {
                state.engine.clearResults()
            } label: {
                let canClear = !state.engine.results.isEmpty && !state.engine.isRunning
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(canClear ? Theme.danger : Color.secondary.opacity(0.5))
                    .frame(width: 28, height: 28)
                    .background(canClear ? Theme.danger.opacity(0.13) : Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(state.engine.results.isEmpty || state.engine.isRunning)
            .help("Clear results")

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
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var runningChip: some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.6)
                .frame(width: 12, height: 12)
            Text("\(state.engine.completedCount)/\(state.engine.totalCount)")
                .font(Theme.metric(11, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(Theme.accent.opacity(0.16)))
        .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.35), lineWidth: 0.6))
    }

    // MARK: - Banner

    private func bannerBar(_ text: String, tint: Color = Theme.accent) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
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
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10))
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(state.status.isDrivable ? Theme.accent : Color.secondary.opacity(0.5))
                .frame(width: 7, height: 7)
            Text(state.providerKind.displayName)
                .font(.system(size: 10.5, weight: .semibold))
            Text(statusSummary)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            if let ip = state.status.publicIP, !ip.isEmpty {
                Text("·").foregroundStyle(.tertiary)
                Text(ip)
                    .font(Theme.metric(10.5))
                    .foregroundStyle(.secondary)
            }
            if state.engine.isRunning {
                Text("·").foregroundStyle(.tertiary)
                Text(state.engine.activity)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button("More Apps") {
                showMoreApps.toggle()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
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
            return "direct check · active VPN untouched"
        }
        guard state.status.installed else { return "not installed" }
        return state.status.loggedIn ? "ready" : "signed out"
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
