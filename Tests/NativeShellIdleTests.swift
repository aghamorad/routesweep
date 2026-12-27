import AppKit
import Darwin
import SwiftUI

private final class FixtureCounters: @unchecked Sendable {
    private let lock = NSLock(); private var calls = 0
    func hit() { lock.lock(); defer { lock.unlock() }; calls += 1 }
    func snapshot() -> Int { lock.lock(); defer { lock.unlock() }; return calls }
}
private struct ShellProvider: VPNProvider {
    let kind: ProviderKind; let count: FixtureCounters
    var displayName: String { "Synthetic \(kind.rawValue)" }
    var managesSystemTunnel: Bool { false }
    func probeStatus() async -> ProviderStatus {
        count.hit(); return ProviderStatus(cliPath:nil, installed:true,loggedIn:true,detail:"Synthetic fixture",tunnel:.disconnected,publicIP:nil,advisory:nil,appVersion:"fixture",appPath:nil,cliState:.verified)
    }
    func loadLocations() async -> [VPNLocation] {
        count.hit(); return (0..<384).map { i in VPNLocation(id:"fixture-\(i)",city:"City \(i / 4)",node:"Node \(i)",country:"Fixture",countryCode:"XX",continent:"EU",isPremium:false) }
    }
    func protocolOptions() async -> [ProtocolOption] { count.hit(); return [ProtocolOption(id:"dausos",title:"Fake TCP",note:"",ports:[443],transport:.tcp,availability:.directReachable)] }
    func beginConnect(_ target: RouteTarget) async throws { fatalError("No live tunnel in shell fixture") }
    func disconnect() async { fatalError("No live tunnel in shell fixture") }
    func tunnelState() async -> TunnelState { fatalError("No live tunnel inspection in shell fixture") }
}
@main struct NativeShellIdleTests {
    static func cpu() -> Double { var r=rusage(); getrusage(RUSAGE_SELF,&r); return Double(r.ru_utime.tv_sec+r.ru_stime.tv_sec)+Double(r.ru_utime.tv_usec+r.ru_stime.tv_usec)/1e6 }
    static func footprint() -> (Double,Double) {
        var info=task_vm_info_data_t(); var n=mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<integer_t>.size)
        let rc=withUnsafeMutablePointer(to:&info){$0.withMemoryRebound(to:integer_t.self,capacity:Int(n)){task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&n)}}
        precondition(rc==KERN_SUCCESS); return (Double(info.phys_footprint)/1048576,Double(info.ledger_phys_footprint_peak)/1048576)
    }
    @MainActor static func idle(_ label:String) async throws {
        let start=ProcessInfo.processInfo.systemUptime, used=cpu(); try await Task.sleep(nanoseconds:5_000_000_000)
        let elapsed=ProcessInfo.processInfo.systemUptime-start, f=footprint()
        print(String(format:"SHELL %@ %.3f%% CPU over %.3fs physical %.2f MiB peak %.2f MiB",label,100*(cpu()-used)/elapsed,elapsed,f.0,f.1))
    }
    @MainActor static func main() async throws {
        let root=URL(fileURLWithPath:ProcessInfo.processInfo.environment["ROUTESWEEP_QA_ROOT"]!).resolvingSymlinksInPath()
        precondition(AppPaths.supportDirectory.path.hasPrefix(root.path+"/") && AppPaths.logDirectory.path.hasPrefix(root.path+"/"))
        _=NSApplication.shared; NSApp.setActivationPolicy(.prohibited)
        let suite="com.routesweep.synthetic.shell."+UUID().uuidString; let prefs=UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let count=FixtureCounters(); let map:[ProviderKind:any VPNProvider]=Dictionary(uniqueKeysWithValues:ProviderKind.allCases.map{($0,ShellProvider(kind:$0,count:count) as any VPNProvider)})
        let state=AppState(defaults:prefs,providerOverrides:map,skipSystemVPNProbe:true)
        let start=ProcessInfo.processInfo.systemUptime; await state.loadIfNeeded(); precondition(state.locations.count==384); let gathered=count.snapshot()
        print("SHELL fake catalog load ms",(ProcessInfo.processInfo.systemUptime-start)*1000,"calls",gathered)
        for cycle in 1...3 {
            let start=ProcessInfo.processInfo.systemUptime
            let host=NSHostingView(rootView:ContentView().environmentObject(state).frame(width:1100,height:760))
            let w=NSWindow(contentRect:NSRect(x:0,y:0,width:1100,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
            w.isReleasedWhenClosed=false; w.contentView=host
            host.layoutSubtreeIfNeeded(); if let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds){host.cacheDisplay(in:host.bounds,to:rep)}
            precondition(!w.isVisible && !w.isKeyWindow)
            print("SHELL cycle",cycle,"mount ms",(ProcessInfo.processInfo.systemUptime-start)*1000,"physical",footprint().0)
            if cycle==3 { try await idle("open") }
            w.contentView=nil;w.close();try await Task.sleep(nanoseconds:250_000_000)
        }
        try await idle("closed")
        precondition(count.snapshot()==gathered,"No background discovery even after repeated UI hosts")
        precondition(!state.engine.isRunning && !state.engine.isStopping)
        print("PASS: three hidden shell cycles, no additional provider calls")
    }
}
