import AppKit
import SwiftUI
import Vision

private struct FixtureProvider: VPNProvider {
    let kind = ProviderKind.surfshark, displayName = "Fixture", managesSystemTunnel = false
    func probeStatus() async -> ProviderStatus { .unavailable }
    func loadLocations() async -> [VPNLocation] { [] }
    func protocolOptions() async -> [ProtocolOption] { [] }
    func beginConnect(_ target: RouteTarget) async throws { fatalError("no tunnel") }
    func disconnect() async {}
    func tunnelState() async -> TunnelState { .disconnected }
}

@main
struct ResultPresentationTests {
    /// Mount actual SwiftUI panels in an unseen window. Read painted pixels via on-device Vision.
    @MainActor static func painted<V: View>(_ view: V) throws -> String {
        let host = NSHostingView(rootView: view.frame(width: 560, height: 640).background(Color.white).environment(\.colorScheme, .light))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 640), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = host
        defer { win.contentView = nil; win.close() }
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw Failure() }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let cg = rep.cgImage else { throw Failure() }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: cg).perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | ")
    }
    struct Failure: Error {}
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let suite = "qa.routesweep.disposable." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let provider = FixtureProvider()
        let state = AppState(defaults: defaults, providerOverrides: [.surfshark: provider], skipSystemVPNProbe: true)
        let targets = ["a","b"].map { id in
            let loc = VPNLocation(id: id, city: "Fixture", node: id, country: "Fixture", countryCode: "XX", continent: "", isPremium: false)
            return RouteTarget(provider: .surfshark, location: loc, identifier: id, proto: "tcp", port: 443)
        }
        guard state.engine.start(provider: provider, targets: targets, options: SweepOptions(), probeHost: "", probeURL: "") else { throw Failure() }
        // Synchronous cancellation before the first result: 2 scheduled, 2 canceled, 0 tested.
        state.engine.stop()
        guard state.engine.accounting.canceled == 2, state.engine.results.isEmpty else { throw Failure() }
        let simple = try painted(SimpleResults().environmentObject(state))
        let advanced = try painted(ResultsPanel().environmentObject(state))
        print("Simple: \(simple)\nAdvanced: \(advanced)")
        guard [simple, advanced].allSatisfy({ $0.localizedCaseInsensitiveContains("Stopped by user") && $0.localizedCaseInsensitiveContains("2 canceled") && !$0.localizedCaseInsensitiveContains("1-click preset") }) else { exit(1) }
        print("PASS: both native result panes retain a zero-sample cancellation.")
    }
}
