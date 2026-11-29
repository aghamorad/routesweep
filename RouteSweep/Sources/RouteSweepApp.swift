import SwiftUI

@main
struct RouteSweepApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("RouteSweep: find the VPN route that survives") {
            ContentView()
                .environmentObject(state)
                .background(HoveringGlassWindowAccessor())
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Run Sweep") { state.startSweep() }
                    .keyboardShortcut("r", modifiers: [.command])
                    .disabled(state.engine.isRunning || state.targets.isEmpty)
                Button("Stop Sweep") { state.stopSweep() }
                    .keyboardShortcut(".", modifiers: [.command])
                    .disabled(!state.engine.isRunning)
            }
        }
    }
}
