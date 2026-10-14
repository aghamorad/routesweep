import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            heroBand
            Divider()

            HStack(spacing: 0) {
                if state.uiMode == .simple {
                    SimplePanel()
                } else {
                    ConfigPanel()
                }

                Divider()

                VStack(spacing: 0) {
                    if let banner = state.banner {
                        bannerBar(banner)
                        Divider()
                    }
                    if let error = state.engine.errorMessage {
                        bannerBar(error, tint: Theme.color(for: .failed))
                        Divider()
                    }
                    if state.uiMode == .simple {
                        SimpleResults()
                    } else {
                        ResultsPanel()
                    }
                }
                .frame(minWidth: 620, maxWidth: .infinity)
            }

            Divider()
            statusBar
        }
        .frame(minWidth: 980, minHeight: 660)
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

    // MARK: - Hero band

    /// The one piece of chrome that is always on screen. It says what the app
    /// is for, which of the two interfaces is up, and switches between them.
    private var heroBand: some View {
        HStack(spacing: 11) {
            BrandMark(size: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text("RouteSweep")
                    .font(.system(size: 15, weight: .bold))
                Text("Find the VPN route that actually works from here")
                    .font(.system(size: 10.5))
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
            .frame(width: 172)
            .help("Simple picks the settings for you and explains the result. "
                  + "Advanced exposes every control.")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.brandGradient)
                .frame(height: 2)
                .opacity(0.8)
        }
    }

    private var runningChip: some View {
        HStack(spacing: 5) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.55)
                .frame(width: 11, height: 11)
            Text("\(state.engine.completedCount)/\(state.engine.totalCount)")
                .font(Theme.metric(10, weight: .medium))
                .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Theme.accent.opacity(0.14)))
        .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.30), lineWidth: 0.5))
    }

    // MARK: - Banner

    private func bannerBar(_ text: String, tint: Color = Theme.accent) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                state.banner = nil
                state.engine.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10))
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(state.status.isDrivable ? Theme.accent : Color.secondary.opacity(0.5))
                .frame(width: 6, height: 6)
            Text(state.providerKind.displayName)
                .font(.system(size: 10, weight: .medium))
            Text(state.status.installed
                 ? (state.status.loggedIn ? "ready" : "signed out")
                 : "not installed")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            if let ip = state.status.publicIP, !ip.isEmpty {
                Text("·").foregroundStyle(.tertiary)
                Text(ip)
                    .font(Theme.metric(10))
                    .foregroundStyle(.secondary)
            }
            if state.engine.isRunning {
                Text("·").foregroundStyle(.tertiary)
                Text(state.engine.activity)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                BrandMark(size: 11)
                    .opacity(0.85)
                Text("Made by Morad")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(
            LinearGradient(
                colors: [Theme.accent.opacity(0.11), Theme.accentDeep.opacity(0.07)],
                startPoint: .leading,
                endPoint: .trailing
            )
        )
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
