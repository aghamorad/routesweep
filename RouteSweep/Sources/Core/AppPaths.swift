import Foundation

enum AppPaths {

    static let bundleID = "com.routesweep.app"

    /// ~/Library/Application Support/RouteSweep
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory())
        let dir = base.appendingPathComponent("RouteSweep", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A location list the user has refreshed, layered over the bundled one.
    static var cachedLocations: URL {
        supportDirectory.appendingPathComponent("locations.json")
    }

    static var historyFile: URL {
        supportDirectory.appendingPathComponent("history.json")
    }

    /// The copy shipped inside the .app, used when no refresh has been run.
    static var bundledLocations: URL? {
        Bundle.main.url(forResource: "locations", withExtension: "json")
    }
}
