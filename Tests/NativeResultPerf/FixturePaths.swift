import Foundation

// Replaces (does not wrap) production AppPaths in the fixture executable.
enum AppPaths {
    static let bundleID = "test.routesweep.nativefixture"
    static let supportDirectory: URL = {
        guard let path = ProcessInfo.processInfo.environment["ROUTESWEEP_FIXTURE_ROOT"],
              URL(fileURLWithPath: path).lastPathComponent == "fixture-disk-root" else {
            fatalError("missing synthetic disk root")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }()
    static let cachedLocations = supportDirectory.appendingPathComponent("locations.json")
    static let cachedSurfsharkLocations = supportDirectory.appendingPathComponent("clusters.json")
    static let cachedExpressRegions = supportDirectory.appendingPathComponent("regions.txt")
    static let historyFile = supportDirectory.appendingPathComponent("history.json")
    static let bundledLocations: URL? = nil
    static let bundledSurfsharkLocations: URL? = nil
    static let logDirectory = supportDirectory.appendingPathComponent("logs")
    static let logFile = logDirectory.appendingPathComponent("log.md")
    static let logDirectoryDisplayPath = logDirectory.path
}
