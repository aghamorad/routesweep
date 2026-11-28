import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            RouteVibrancyBackground(material: .underWindowBackground)
                .ignoresSafeArea()
            Theme.windowGround(colorScheme)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                heroBand

                HStack(spacing: 12) {
                    Group {
                        if state.uiMode == .simple {
                            SimplePanel()
                        } else {
                            ConfigPanel()
                        }
                    }
                    .frame(width: Theme.panelWidth)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
                    .routeGlassChrome(
                        in: RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                    )
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.07), radius: 14, y: 6)

                    VStack(spacing: 0) {
                        if let banner = state.banner {
                            bannerBar(banner)
                            Divider().opacity(0.45)
                        }
                        if let error = state.engine.errorMessage {
                            bannerBar(error, tint: Theme.color(for: .failed))
                            Divider().opacity(0.45)
                        }
                        if state.uiMode == .simple {
                            SimpleResults()
                        } else {
                            ResultsPanel()
                        }
                    }
                    .frame(minWidth: 620, maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                            .fill(Theme.stageSurface(colorScheme))
                    )
                    .clipShape(RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.08), lineWidth: 0.75)
                    )
                }

                statusBar
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .frame(minWidth: 1000, minHeight: 680)
        .task { await state.loadIfNeeded() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await state.refreshAll() }
                } label: {
                    Label("Refresh status", systemImage: "arrow.clockwise")
                }
                .disabled(state.isRefreshing || state.engine.isRunning)
                .help("Re-read the client's status and server list")

                Button {
                    exportCSV()
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.down")
                }
                .disabled(state.engine.results.isEmpty)

                Button {
                    state.engine.clearResults()
                } label: {
                    Label("Clear results", systemImage: "trash")
                }
                .disabled(state.engine.results.isEmpty || state.engine.isRunning)
            }
        }
    }

    // MARK: - Floating Liquid Glass Header

    private var heroBand: some View {
        HStack(spacing: 12) {
            BrandMark(size: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text("RouteSweep")
                    .font(.system(size: 15.5, weight: .bold, design: .rounded))
                Text(state.providerManagesSystemTunnel
                     ? "Find the VPN route that actually works from here"
                     : "Direct Surfshark server check · leaves your active VPN untouched")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if state.engine.isRunning {
                runningChip
            }

            Picker("", selection: $state.uiMode) {
                ForEach(UIMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 176)
            .help("Simple picks the settings for you and explains the result. "
                  + "Advanced exposes every control.")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .routeGlassChrome(in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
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

            HStack(spacing: 5) {
                BrandMark(size: 12)
                    .opacity(0.9)
                Text("Made by Morad")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .routeGlassChrome(in: Capsule())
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
