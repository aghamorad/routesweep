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

    static var cachedSurfsharkLocations: URL {
        supportDirectory.appendingPathComponent("surfshark_clusters.json")
    }

    static var cachedExpressRegions: URL {
        supportDirectory.appendingPathComponent("expressvpn_regions.txt")
    }

    static var historyFile: URL {
        supportDirectory.appendingPathComponent("history.json")
    }

    /// The copy shipped inside the .app, used when no refresh has been run.
    static var bundledLocations: URL? {
        Bundle.main.url(forResource: "locations", withExtension: "json")
    }

    static var bundledSurfsharkLocations: URL? {
        Bundle.main.url(forResource: "surfshark_clusters", withExtension: "json")
    }

    /// ~/Documents/RouteSweep — kept out of Application Support on purpose, so
    /// the log is somewhere the user would actually think to look for it.
    static var logDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory())
        return base.appendingPathComponent("RouteSweep", isDirectory: true)
    }

    /// One markdown file, appended to. Not one file per sweep: the point is to
    /// be able to read a month of results in one place.
    static var logFile: URL {
        logDirectory.appendingPathComponent("route-log.md")
    }

    static var logDirectoryDisplayPath: String {
        (logDirectory.path as NSString).abbreviatingWithTildeInPath
    }
}
