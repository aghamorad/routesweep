import AppKit
import Darwin
import SwiftUI
import Vision

private struct NeverProvider: VPNProvider {
    let kind: ProviderKind
    var displayName: String { "Fixture" }
    var managesSystemTunnel: Bool { false }
    func probeStatus() async -> ProviderStatus { fatalError("discovery is forbidden") }
    func loadLocations() async -> [VPNLocation] { fatalError("catalog is forbidden") }
    func protocolOptions() async -> [ProtocolOption] { fatalError("unexpected provider access") }
    func beginConnect(_ target: RouteTarget) async throws { fatalError("connections are forbidden") }
    func disconnect() async { fatalError("disconnect is forbidden") }
    func tunnelState() async -> TunnelState { fatalError("tunnel inspection is forbidden") }
}
@main
struct NativeProbe {
    static func footprintMB() -> Double {
        var info = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V2, $0)
            }
        }
        precondition(status == 0)
        return Double(info.ri_phys_footprint) / 1048576
    }
    static func cpuSeconds() -> Double {
        var r = rusage()
        precondition(getrusage(RUSAGE_SELF, &r) == 0)
        return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) +
            Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6
    }
    static func now() -> Double { ProcessInfo.processInfo.systemUptime }
    @MainActor static func drain(_ seconds: Double) {
        let until = Date(timeIntervalSinceNow: seconds)
        repeat { autoreleasepool { _ = RunLoop.main.run(mode: .default, before: until) } } while Date() < until
    }
    @MainActor static func idle(_ n: Double) -> Double {
        let c = cpuSeconds(), t = now()
        drain(n)
        return 100 * (cpuSeconds() - c) / (now() - t)
    }
    @MainActor static func tableIn(_ v: NSView) -> NSTableView? {
        if let t = v as? NSTableView { return t }
        for child in v.subviews { if let t = tableIn(child) { return t } }
        return nil
    }
    @MainActor static func paint(_ v: NSView) {
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { fatalError("no picture") }
        v.cacheDisplay(in: v.bounds, to: rep)
        precondition(rep.pixelsWide > 0 && rep.pixelsHigh > 0)
    }
    @MainActor static func scrollIn(_ v: NSView) -> NSScrollView? {
        if let scroll = v as? NSScrollView { return scroll }
        for child in v.subviews { if let s = scrollIn(child) { return s } }
        return nil
    }
    /// Walk actual viewport increments instead of jumping to the last row: lazy
    /// lists may allocate while scrolling even when mounting the first page is cheap.
    @MainActor static func traverse(_ host: NSView) -> (pages: Int, elapsed: Double, peak: Double) {
        guard let scroll = scrollIn(host), let doc = scroll.documentView else { fatalError("no scroll view") }
        var pages = 0, peak = footprintMB(), prior = -Double.infinity
        let start = now()
        while pages < 400 {
            let frame = scroll.contentView.bounds
            let end = max(0,doc.bounds.height - frame.height)
            let current = doc.isFlipped ? frame.minY : end - frame.minY
            if (current >= end - 1) || current <= prior + 0.1 { break }
            prior = current
            let next = min(end,current + frame.height * 0.8)
            scroll.contentView.scroll(to: NSPoint(x:0,y:doc.isFlipped ? next : end-next))
            scroll.reflectScrolledClipView(scroll.contentView)
            drain(0.012)
            autoreleasepool { paint(host) }
            peak = max(peak,footprintMB())
            pages += 1
        }
        precondition(pages > 0 && pages < 400)
        let bounds = scroll.contentView.bounds
        precondition(abs((doc.isFlipped ? doc.bounds.maxY - bounds.maxY : bounds.minY)) < 2)
        return (pages, 1000*(now()-start),peak)
    }
    @MainActor static func paintedText(_ host: NSView) -> String {
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        try! VNImageRequestHandler(cgImage: rep.cgImage!).perform([req])
        let text = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | ")
        print("painted:",text)
        return text.lowercased()
    }
    @MainActor static func proof(_ host: NSView, state: AppState, mode: String) {
        let ranked = state.engine.results.sorted { $0.score < $1.score }
        if mode == "advanced" {
            let table = tableIn(host)!
            let index = ranked.count / 2
            table.selectRowIndexes(IndexSet(integer:index), byExtendingSelection: false)
            drain(0.2)
            let text = paintedText(host)
            precondition(text.contains("target:") && text.contains(ranked[index].target.identifier), "selected row detail not painted")
        } else {
            let top = paintedText(host)
            if mode == "failed" {
                precondition(top.contains("no endpoints responded"), "failure notice missing")
            } else {
                precondition(top.contains(ranked[0].target.identifier), "winner missing")
            }
            guard let scroll = scrollIn(host), let doc = scroll.documentView else { fatalError("no scroll view") }
            for _ in 0..<4 {
                host.layoutSubtreeIfNeeded()
                let y = doc.isFlipped ? max(0,doc.bounds.maxY - scroll.contentView.bounds.height) : 0
                scroll.contentView.scroll(to: NSPoint(x:0,y:y))
                scroll.reflectScrolledClipView(scroll.contentView)
                drain(0.08)
            }
            let tail = paintedText(host)
            precondition(tail.contains(ranked.last!.target.identifier) && tail.contains("advanced"), "last ranked row or final action missing")
        }
        print("PASS native painted content",mode)
    }
    @MainActor static func main() {
        let args = CommandLine.arguments
        let verify = args[1].hasPrefix("proof-"), scroll = args[1].hasPrefix("scroll-")
        let mode = args[1].replacingOccurrences(of:"proof-",with:"").replacingOccurrences(of:"scroll-",with:""), count = Int(args[2])!, cycles = Int(args[3])!, secs = Double(args[4])!
        precondition(["simple","advanced","failed"].contains(mode) && (8...1024).contains(count) && (1...12).contains(cycles) && (0.25...30).contains(secs))
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        precondition(NSApp.activationPolicy() == .prohibited)
        let suite = "qa.routesweep.synthetic." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let providers: [ProviderKind: any VPNProvider] = Dictionary(uniqueKeysWithValues:
            ProviderKind.allCases.map { ($0, NeverProvider(kind: $0)) })
        let state = AppState(defaults: defaults, providerOverrides: providers, skipSystemVPNProbe: true)
        state.engine.seedForNativeResultFixture((0..<count).map { i in
            let id = String(format: "fixture-%04d", i)
            let loc = VPNLocation(id: id, city: id, node: "", country: "Fixture", countryCode: "XX", continent: "", isPremium: false)
            let target = RouteTarget(provider: .surfshark, location: loc, identifier: id, proto: "tcp", port: 443)
            var r = SweepResult(target: target, verificationMode: .directReachability)
            r.directReachable = i % 9 != 0 && mode != "failed"
            r.outcome = r.directReachable ? .succeeded : .failed
            r.pingMs = Double((i * 197 + 113) % 491)
            r.connectSeconds = Double((i * 17) % 19 + 1) / 100
            r.packetLoss = 0
            return r
        })
        print("mode=\(mode) rows=\(count) cycles=\(cycles) baseline_closed_MiB=\(footprintMB())")
        for i in 1...cycles {
            var openCPU = 0.0, openMB = 0.0, renderMS = 0.0, selectionMs = [Double]()
            weak var oldHost: NSView?
            autoreleasepool {
                let t = now()
                let panel = mode == "advanced" ? AnyView(ResultsPanel().environmentObject(state)) : AnyView(SimpleResults().environmentObject(state))
                let host = NSHostingView(rootView: panel.frame(width: 960, height: 640))
                oldHost = host
                let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 960, height: 640), styleMask: [.borderless], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.isRestorable = false
                w.contentView = host
                precondition(!w.isVisible && !w.isKeyWindow)
                autoreleasepool { paint(host) }
                renderMS = 1000 * (now() - t)
                if mode == "advanced" {
                    guard let table = tableIn(host) else { fatalError("no native table") }
                    precondition(table.numberOfRows == count)
                    for index in [count / 2, count - 1, 0, count / 3, 1, count - 2] {
                        let t = now()
                        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                        autoreleasepool { paint(host) }
                        precondition(table.selectedRow == index)
                        selectionMs.append((now() - t) * 1000)
                    }
                }
                if scroll {
                    let before = footprintMB()
                    let walk = traverse(host)
                    print(String(format: "scroll_steps=%d scroll_ms=%.2f before_MiB=%.2f sampled_scroll_peak_MiB=%.2f", walk.pages, walk.elapsed, before,walk.peak))
                }
                if verify { proof(host,state:state,mode:mode) }
                drain(0.12)
                openCPU = idle(secs); openMB = footprintMB()
                w.contentView = nil; w.close()
            }
            drain(0.15)
            let closedCPU = idle(secs)
            precondition(oldHost == nil, "hosting view was retained after teardown")
            print(String(format: "cycle=%d mount_paint_ms=%.2f open_MiB=%.2f closed_MiB=%.2f open_idle_cpu_pct=%.3f closed_idle_cpu_pct=%.3f", i, renderMS, openMB, footprintMB(), openCPU, closedCPU), "selection_paint_ms=" + selectionMs.map { String(format:"%.2f",$0) }.joined(separator:","))
            fflush(stdout)
        }
    }
}
