import AppKit
import CryptoKit
import Foundation

struct UpdateInfo: Sendable {
    let updateAvailable: Bool
    let currentVersion: String
    let latestVersion: String
    let releaseURL: URL
    let summary: String
    let assetName: String?
    let downloadURL: URL?
    let checksumsURL: URL?
}

enum SelfUpdateError: LocalizedError {
    case noDownloadAsset
    case untrustedDownloadURL
    case missingChecksums
    case checksumMismatch
    case invalidArchive
    case readOnlyDestination(String)

    var errorDescription: String? {
        switch self {
        case .noDownloadAsset: return "This release did not attach a macOS app archive."
        case .untrustedDownloadURL: return "The update URL is not from an official GitHub HTTPS host; update aborted."
        case .missingChecksums: return "This release is missing SHA256SUMS.txt; refusing to install an unverified update."
        case .checksumMismatch: return "The downloaded update failed SHA-256 verification and was discarded."
        case .invalidArchive: return "The downloaded archive did not contain a valid RouteSweep.app."
        case .readOnlyDestination(let dir): return "Cannot replace RouteSweep inside \(dir). Move RouteSweep.app into Applications first."
        }
    }
}

enum UpdateChecker {
    static let repoURL = URL(string: "https://github.com/aghamorad/routesweep")!
    static let releasesURL = URL(string: "https://github.com/aghamorad/routesweep/releases/latest")!

    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.4.1"
    }

    static func check() async -> UpdateInfo {
        let current = currentVersion
        guard let apiURL = URL(string: "https://api.github.com/repos/aghamorad/routesweep/releases/latest") else {
            return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                              releaseURL: releasesURL, summary: "Running RouteSweep v\(current).",
                              assetName: nil, downloadURL: nil, checksumsURL: nil)
        }

        var req = URLRequest(url: apiURL, timeoutInterval: 10)
        req.setValue("RouteSweep/\(current)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                if let fallbackInfo = await checkViaRedirect(current: current) {
                    return fallbackInfo
                }
                return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                                  releaseURL: releasesURL, summary: "You are running the latest version (v\(current)).",
                                  assetName: nil, downloadURL: nil, checksumsURL: nil)
            }

            let rawTag = (obj["tag_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let latest = rawTag.hasPrefix("v") || rawTag.hasPrefix("V") ? String(rawTag.dropFirst()) : rawTag
            let html = (obj["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesURL
            let name = (obj["name"] as? String) ?? "RouteSweep v\(latest) is ready."

            var universalAsset: (String, URL)?
            var armAsset: (String, URL)?
            var checksumsURL: URL?

            if let assets = obj["assets"] as? [[String: Any]] {
                for a in assets {
                    let fname = (a["name"] as? String) ?? ""
                    let url = (a["browser_download_url"] as? String).flatMap(URL.init(string:))
                    guard let url else { continue }
                    if fname == "SHA256SUMS.txt" { checksumsURL = url }
                    else if fname.hasSuffix("-universal.zip") { universalAsset = (fname, url) }
                    else if fname.hasSuffix("-arm64.zip") && !fname.contains("Windows") { armAsset = (fname, url) }
                }
            }

            #if arch(arm64)
            let chosen = armAsset ?? universalAsset
            #else
            let chosen = universalAsset
            #endif

            if !latest.isEmpty && isNewer(latest, than: current) {
                return UpdateInfo(updateAvailable: true, currentVersion: current, latestVersion: latest,
                                  releaseURL: html, summary: name,
                                  assetName: chosen?.0, downloadURL: chosen?.1, checksumsURL: checksumsURL)
            }
            return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                              releaseURL: html, summary: "You are running the latest version (v\(current)).",
                              assetName: nil, downloadURL: nil, checksumsURL: nil)
        } catch {
            if let fallbackInfo = await checkViaRedirect(current: current) {
                return fallbackInfo
            }
            return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                              releaseURL: releasesURL, summary: "Could not reach GitHub right now (v\(current)).",
                              assetName: nil, downloadURL: nil, checksumsURL: nil)
        }
    }

    /// Zero-API-quota fallback when `api.github.com` returns HTTP 403/429 (shared NAT/office/tunnel IPs).
    /// Follows `releases/latest` redirect to `/releases/tag/vX.Y.Z` and reads asset names from `SHA256SUMS.txt`.
    private static func checkViaRedirect(current: String) async -> UpdateInfo? {
        var headReq = URLRequest(url: releasesURL, timeoutInterval: 10)
        headReq.httpMethod = "HEAD"
        headReq.setValue("RouteSweep/\(current)", forHTTPHeaderField: "User-Agent")
        guard let (_, resp) = try? await URLSession.shared.data(for: headReq),
              let http = resp as? HTTPURLResponse,
              (200...399).contains(http.statusCode),
              let finalURL = http.url else { return nil }
        let comps = finalURL.pathComponents
        guard let idx = comps.firstIndex(of: "tag"), idx + 1 < comps.count else { return nil }
        let rawTag = comps[idx + 1]
        let latest = rawTag.hasPrefix("v") || rawTag.hasPrefix("V") ? String(rawTag.dropFirst()) : rawTag
        guard !latest.isEmpty else { return nil }
        guard isNewer(latest, than: current) else {
            return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                              releaseURL: finalURL, summary: "You are running the latest version (v\(current)).",
                              assetName: nil, downloadURL: nil, checksumsURL: nil)
        }
        guard let sumsURL = URL(string: "https://github.com/aghamorad/routesweep/releases/download/\(rawTag)/SHA256SUMS.txt"),
              let (sumsData, sumsResp) = try? await URLSession.shared.data(from: sumsURL),
              let sHttp = sumsResp as? HTTPURLResponse, (200..<300).contains(sHttp.statusCode),
              let sumsText = String(data: sumsData, encoding: .utf8) else { return nil }
        var universalAsset: (String, URL)?
        var armAsset: (String, URL)?
        for raw in sumsText.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") {
            let parts = raw.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            let fname = String(parts.last!).trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            guard let dl = URL(string: "https://github.com/aghamorad/routesweep/releases/download/\(rawTag)/\(fname)") else { continue }
            if fname.hasSuffix("-universal.zip") { universalAsset = (fname, dl) }
            else if fname.hasSuffix("-arm64.zip") && !fname.contains("Windows") { armAsset = (fname, dl) }
        }
        #if arch(arm64)
        let chosen = armAsset ?? universalAsset
        #else
        let chosen = universalAsset
        #endif
        guard let chosen else { return nil }
        return UpdateInfo(updateAvailable: true, currentVersion: current, latestVersion: latest,
                          releaseURL: finalURL, summary: "RouteSweep v\(latest) is ready.",
                          assetName: chosen.0, downloadURL: chosen.1, checksumsURL: sumsURL)
    }

    /// Downloads the verified macOS zip, checks SHA-256 against SHA256SUMS.txt, extracts via `ditto`,
    /// strips quarantine, swaps the running `.app` via a detached helper with rollback, and relaunches.
    static func downloadAndInstall(_ info: UpdateInfo) async throws {
        guard let downloadURL = info.downloadURL, let assetName = info.assetName else {
            throw SelfUpdateError.noDownloadAsset
        }
        guard isAllowedUpdateURL(downloadURL) else {
            throw SelfUpdateError.untrustedDownloadURL
        }
        guard let sumsURL = info.checksumsURL, isAllowedUpdateURL(sumsURL) else {
            throw SelfUpdateError.missingChecksums
        }

        let currentApp = Bundle.main.bundleURL.standardizedFileURL
        let parentDir = currentApp.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            throw SelfUpdateError.readOnlyDestination(parentDir.path)
        }

        let stageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RouteSweep-Update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)

        let zipURL = stageDir.appendingPathComponent(assetName)
        let extractDir = stageDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        var req = URLRequest(url: downloadURL, timeoutInterval: 180)
        req.setValue("RouteSweep/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (tmpFile, resp) = try await URLSession.shared.download(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SelfUpdateError.invalidArchive
        }
        try FileManager.default.moveItem(at: tmpFile, to: zipURL)

        guard let (sumData, sumResp) = try? await URLSession.shared.data(from: sumsURL),
              let sumHTTP = sumResp as? HTTPURLResponse, (200..<300).contains(sumHTTP.statusCode),
              let sumText = String(data: sumData, encoding: .utf8),
              let expected = parseExpectedSha256(sumText, assetName: assetName) else {
            try? FileManager.default.removeItem(at: stageDir)
            throw SelfUpdateError.checksumMismatch
        }
        let actual = try sha256Hex(of: zipURL)
        guard actual.lowercased() == expected.lowercased() else {
            try? FileManager.default.removeItem(at: stageDir)
            throw SelfUpdateError.checksumMismatch
        }

        let unzip = try await ProcessRunner.run("/usr/bin/ditto", ["-x", "-k", zipURL.path, extractDir.path], timeout: 60)
        guard unzip.exitCode == 0 else { throw SelfUpdateError.invalidArchive }

        let extractedApps = (try? FileManager.default.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)) ?? []
        guard let newApp = extractedApps.first(where: { $0.pathExtension == "app" }),
              FileManager.default.isExecutableFile(atPath: newApp.appendingPathComponent("Contents/MacOS/RouteSweep").path) else {
            throw SelfUpdateError.invalidArchive
        }

        _ = try? await ProcessRunner.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path], timeout: 15)

        let pid = ProcessInfo.processInfo.processIdentifier
        let backupApp = parentDir.appendingPathComponent(".RouteSweep-backup-\(UUID().uuidString).app")
        let scriptURL = stageDir.appendingPathComponent("apply-update.sh")
        let script = """
        #!/bin/sh
        PID=\(pid)
        TARGET=\(shellQuote(currentApp.path))
        BACKUP=\(shellQuote(backupApp.path))
        NEWAPP=\(shellQuote(newApp.path))
        STAGE=\(shellQuote(stageDir.path))
        i=0
        while kill -0 "$PID" 2>/dev/null && [ $i -lt 30 ]; do
          sleep 0.5
          i=$((i+1))
        done
        mv "$TARGET" "$BACKUP" || exit 1
        if mv "$NEWAPP" "$TARGET"; then
          mv "$BACKUP" "$HOME/.Trash/RouteSweep-replaced-$(date +%s).app" 2>/dev/null || true
          open "$TARGET"
        else
          mv "$BACKUP" "$TARGET"
        fi
        rm -rf "$STAGE"
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [scriptURL.path]
        launcher.standardInput = FileHandle.nullDevice
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try launcher.run()

        await MainActor.run {
            NSApp.terminate(nil)
        }
    }

    static func isAllowedUpdateURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return false
        }
        return host == "github.com"
            || host == "objects.githubusercontent.com"
            || host == "release-assets.githubusercontent.com"
    }

    private static func sha256Hex(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func parseExpectedSha256(_ text: String, assetName: String) -> String? {
        for raw in text.split(separator: "\n") {
            let parts = raw.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 2 else { continue }
            let hash = String(parts[0])
            let file = String(parts.last!).trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            if file.caseInsensitiveCompare(assetName) == .orderedSame && hash.count == 64 {
                return hash
            }
        }
        return nil
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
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
