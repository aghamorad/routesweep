import Foundation

struct UpdateInfo: Sendable {
    let updateAvailable: Bool
    let currentVersion: String
    let latestVersion: String
    let releaseURL: URL
    let summary: String
}

enum UpdateChecker {
    static let repoURL = URL(string: "https://github.com/aghamorad/routesweep")!
    static let releasesURL = URL(string: "https://github.com/aghamorad/routesweep/releases/latest")!

    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.4.0"
    }

    static func check() async -> UpdateInfo {
        let current = currentVersion
        guard let apiURL = URL(string: "https://api.github.com/repos/aghamorad/routesweep/releases/latest") else {
            return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                              releaseURL: releasesURL, summary: "Running RouteSweep v\(current).")
        }

        var req = URLRequest(url: apiURL, timeoutInterval: 8)
        req.setValue("RouteSweep/\(current)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                                  releaseURL: releasesURL, summary: "You are running the latest version (v\(current)).")
            }

            let rawTag = (obj["tag_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let latest = rawTag.hasPrefix("v") || rawTag.hasPrefix("V") ? String(rawTag.dropFirst()) : rawTag
            let html = (obj["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesURL
            let name = (obj["name"] as? String) ?? "RouteSweep v\(latest) is ready."

            if !latest.isEmpty && isNewer(latest, than: current) {
                return UpdateInfo(updateAvailable: true, currentVersion: current, latestVersion: latest,
                                  releaseURL: html, summary: name)
            }
            return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                              releaseURL: html, summary: "You are running the latest version (v\(current)).")
        } catch {
            return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                              releaseURL: releasesURL, summary: "Could not reach GitHub right now (v\(current)).")
        }
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = parseSemver(candidate)
        let b = parseSemver(current)
        for i in 0..<3 {
            if a[i] > b[i] { return true }
            if a[i] < b[i] { return false }
        }
        return false
    }

    private static func parseSemver(_ raw: String) -> [Int] {
        let stripped = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            .split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
        let parts = stripped.split(separator: ".").compactMap { Int($0) }
        return [
            parts.indices.contains(0) ? parts[0] : 0,
            parts.indices.contains(1) ? parts[1] : 0,
            parts.indices.contains(2) ? parts[2] : 0,
        ]
    }
}
