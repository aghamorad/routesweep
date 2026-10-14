import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ConfigPanel()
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
                    ResultsPanel()
                }
                .frame(minWidth: 620, maxWidth: .infinity)
            }
            Divider()
            statusBar
        }
        .frame(minWidth: 980, minHeight: 620)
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

            Text("Made by Morad")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.03))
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
