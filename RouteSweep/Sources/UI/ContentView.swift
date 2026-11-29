import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        RouteGlassGroup(spacing: 14) {
            HStack(spacing: 14) {
                Group {
                    if state.uiMode == .simple {
                        SimplePanel()
                    } else {
                        ConfigPanel()
                    }
                }
                .frame(width: Theme.panelWidth)
                .background {
                    RouteVibrancyBackground(material: .sidebar)
                    Theme.windowGround(colorScheme)
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
                .routeGlassChrome(
                    in: RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.35), lineWidth: 0.75)
                )

                VStack(spacing: 0) {
                    integratedHeader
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
                .frame(minWidth: 620, maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    RouteVibrancyBackground(material: .underWindowBackground)
                    Theme.stageSurface(colorScheme)
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
                .routeGlassChrome(
                    in: RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.35), lineWidth: 0.75)
                )
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .ignoresSafeArea(.all, edges: .top)
        .background(Color.clear)
        .frame(minWidth: 1020, minHeight: 740)
        .task { await state.loadIfNeeded() }
    }

    // MARK: - Integrated Liquid Glass Header

    private var integratedHeader: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(state.providerKind.displayName)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Text(state.providerManagesSystemTunnel
                     ? "Find the VPN route that carries real traffic"
                     : "Direct cluster check · active VPN untouched")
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
            .frame(width: 164)
            .help("Simple picks the settings for you and explains the result. "
                  + "Advanced exposes every control.")

            Button {
                Task { await state.refreshAll() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(state.isRefreshing || state.engine.isRunning)
            .help("Re-read detected VPN clients and server lists")

            Button {
                exportCSV()
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(state.engine.results.isEmpty)
            .help("Export results as CSV")

            Button {
                state.engine.clearResults()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(state.engine.results.isEmpty || state.engine.isRunning)
            .help("Clear results")

            Button {
                NSApp.keyWindow?.toggleFullScreen(nil)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11.5, weight: .semibold))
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

            HStack(spacing: 5) {
                BrandMark(size: 12)
                    .opacity(0.9)
                Text("Made by Morad")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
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
