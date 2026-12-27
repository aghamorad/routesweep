import Foundation
@main struct AppPathIsolationTests {
    static func main() throws {
        let raw = ProcessInfo.processInfo.environment["ROUTESWEEP_QA_ROOT"]!
        let root = URL(fileURLWithPath: raw).resolvingSymlinksInPath().standardizedFileURL
        let values = [AppPaths.supportDirectory, AppPaths.cachedLocations, AppPaths.cachedSurfsharkLocations,
                      AppPaths.cachedExpressRegions, AppPaths.historyFile, AppPaths.logDirectory, AppPaths.logFile]
        for path in values {
            precondition(path.path.hasPrefix(root.path + "/"), "App path escaped disposable fixture")
        }
        precondition(FileManager.default.fileExists(atPath: AppPaths.supportDirectory.path))
        try Data("fixture only".utf8).write(to: AppPaths.historyFile)
        precondition((try? String(contentsOf: AppPaths.historyFile, encoding: .utf8)) == "fixture only")
        print("PASS: all seven application paths isolated; synthetic write")
    }
}
