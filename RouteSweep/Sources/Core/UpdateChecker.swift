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

    static func check(session: URLSession = .shared) async -> UpdateInfo {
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
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                if let fallbackInfo = await checkViaRedirect(current: current, session: session) {
                    return fallbackInfo
                }
                return unchecked(current)
            }

            let rawTag = (obj["tag_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let latest = rawTag.hasPrefix("v") || rawTag.hasPrefix("V") ? String(rawTag.dropFirst()) : rawTag
            guard stableParts(rawTag) != nil else { return unchecked(current) }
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
                    else if fname == "RouteSweep-\(latest)-universal.zip" { universalAsset = (fname, url) }
                    else if fname == "RouteSweep-\(latest)-arm64.zip" { armAsset = (fname, url) }
                }
            }

            #if arch(arm64)
            let chosen = armAsset ?? universalAsset
            #else
            let chosen = universalAsset
            #endif

            if isNewer(latest, than: current) {
                guard chosen != nil, checksumsURL != nil else { return unchecked(current, reason: "A newer release exists, but the verified Mac download is not ready.") }
                return UpdateInfo(updateAvailable: true, currentVersion: current, latestVersion: latest,
                                  releaseURL: html, summary: name,
                                  assetName: chosen?.0, downloadURL: chosen?.1, checksumsURL: checksumsURL)
            }
            return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                              releaseURL: html, summary: "You are running the latest version (v\(current)).",
                              assetName: nil, downloadURL: nil, checksumsURL: nil)
        } catch {
            if let fallbackInfo = await checkViaRedirect(current: current, session: session) {
                return fallbackInfo
            }
            return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                              releaseURL: releasesURL, summary: "Could not reach GitHub right now (v\(current)).",
                              assetName: nil, downloadURL: nil, checksumsURL: nil)
        }
    }

    /// Zero-API-quota fallback when `api.github.com` returns HTTP 403/429 (shared NAT/office/tunnel IPs).
    /// Follows `releases/latest` redirect to `/releases/tag/vX.Y.Z` and reads asset names from `SHA256SUMS.txt`.
    private static func checkViaRedirect(current: String, session: URLSession) async -> UpdateInfo? {
        var headReq = URLRequest(url: releasesURL, timeoutInterval: 10)
        headReq.httpMethod = "HEAD"
        headReq.setValue("RouteSweep/\(current)", forHTTPHeaderField: "User-Agent")
        guard let (_, resp) = try? await session.data(for: headReq),
              let http = resp as? HTTPURLResponse,
              (200...399).contains(http.statusCode),
              let finalURL = http.url else { return nil }
        guard let rawTag = officialReleaseTag(finalURL) else { return nil }
        let latest = rawTag.hasPrefix("v") || rawTag.hasPrefix("V") ? String(rawTag.dropFirst()) : rawTag
        guard !latest.isEmpty else { return nil }
        guard isNewer(latest, than: current) else {
            return UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                              releaseURL: finalURL, summary: "You are running the latest version (v\(current)).",
                              assetName: nil, downloadURL: nil, checksumsURL: nil)
        }
        guard let sumsURL = URL(string: "https://github.com/aghamorad/routesweep/releases/download/\(rawTag)/SHA256SUMS.txt"),
              let (sumsData, sumsResp) = try? await session.data(from: sumsURL),
              let sHttp = sumsResp as? HTTPURLResponse, (200..<300).contains(sHttp.statusCode),
              let sumsText = String(data: sumsData, encoding: .utf8) else { return nil }
        var universalAsset: (String, URL)?
        var armAsset: (String, URL)?
        for raw in sumsText.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") {
            let parts = raw.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            let fname = String(parts.last!).trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            guard let dl = URL(string: "https://github.com/aghamorad/routesweep/releases/download/\(rawTag)/\(fname)") else { continue }
            if fname == "RouteSweep-\(latest)-universal.zip" { universalAsset = (fname, dl) }
            else if fname == "RouteSweep-\(latest)-arm64.zip" { armAsset = (fname, dl) }
        }
        #if arch(arm64)
        let chosen = armAsset ?? universalAsset
        #else
        let chosen = universalAsset
        #endif
        guard let chosen, parseExpectedSha256(sumsText, assetName: chosen.0) != nil else { return nil }
        return UpdateInfo(updateAvailable: true, currentVersion: current, latestVersion: latest,
                          releaseURL: finalURL, summary: "RouteSweep v\(latest) is ready.",
                          assetName: chosen.0, downloadURL: chosen.1, checksumsURL: sumsURL)
    }

    /// Downloads the verified macOS zip, checks SHA-256 against SHA256SUMS.txt, extracts via `ditto`,
    /// checks the signature, swaps the running `.app` via a detached helper with rollback, and relaunches.
    static func downloadAndInstall(_ info: UpdateInfo) async throws {
        guard info.updateAvailable, isNewer(info.latestVersion, than: currentVersion) else {
            throw SelfUpdateError.invalidArchive
        }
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

        var handedOff = false
        defer { if !handedOff { try? FileManager.default.removeItem(at: stageDir) } }
        let zipURL = stageDir.appendingPathComponent("payload.zip")
        let extractDir = stageDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        var req = URLRequest(url: downloadURL, timeoutInterval: 180)
        req.setValue("RouteSweep/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (tmpFile, resp) = try await URLSession.shared.download(for: req)
        guard let http = resp as? HTTPURLResponse, let finalURL = http.url, Self.isAllowedUpdateURL(finalURL), (200..<300).contains(http.statusCode) else {
            throw SelfUpdateError.invalidArchive
        }
        try FileManager.default.moveItem(at: tmpFile, to: zipURL)

        guard let (sumData, sumResp) = try? await URLSession.shared.data(from: sumsURL),
              let sumHTTP = sumResp as? HTTPURLResponse, let sumFinal = sumHTTP.url, Self.isAllowedUpdateURL(sumFinal), (200..<300).contains(sumHTTP.statusCode),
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
        #if arch(arm64)
        let hostArch = NSBundleExecutableArchitectureARM64
        #else
        let hostArch = NSBundleExecutableArchitectureX86_64
        #endif
        let apps = extractedApps.filter { $0.pathExtension == "app" }
        guard apps.count == 1, let newApp = apps.first, let candidate = Bundle(url: newApp),
              candidate.bundleIdentifier == Bundle.main.bundleIdentifier,
              candidate.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == info.latestVersion,
              candidate.executableArchitectures?.contains(NSNumber(value: hostArch)) == true,
              FileManager.default.isExecutableFile(atPath: newApp.appendingPathComponent("Contents/MacOS/RouteSweep").path) else {
            throw SelfUpdateError.invalidArchive
        }

        let signature = try await ProcessRunner.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path], timeout: 60)
        guard signature.exitCode == 0 else { throw SelfUpdateError.invalidArchive }

        let pid = ProcessInfo.processInfo.processIdentifier
        let backupApp = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash/RouteSweep-replaced-\(UUID().uuidString).app")
        let scriptURL = stageDir.appendingPathComponent("apply-update.sh")
        let script = """
        #!/bin/sh
        set -u
        PID="$1"; NEW="$2"; DEST="$3"; KEEP="$4"; STAGE="$5"
        i=0
        while kill -0 "$PID" 2>/dev/null; do
          [ "$i" -lt 120 ] || exit 1
          i=$((i+1))
          sleep 0.5
        done
        [ -d "$DEST" ] && [ -d "$NEW" ] && [ ! -e "$KEEP" ] || exit 1
        /bin/mkdir -p "$(/usr/bin/dirname "$KEEP")" || exit 1
        # The replacement is prepared on the destination volume before touching the original.
        W=$(/usr/bin/mktemp -d "$(/usr/bin/dirname "$DEST")/.app-update.XXXXXX") || exit 1
        /usr/bin/ditto "$NEW" "$W/next.app" || { /bin/rm -rf "$W"; exit 1; }
        /bin/mv "$DEST" "$W/prior.app" || { /bin/rm -rf "$W"; exit 1; }
        if /bin/mv "$W/next.app" "$DEST"; then
          if /usr/bin/open "$DEST"; then
            # Keep the prior app, even if archiving it elsewhere is unavailable.
            /bin/mv "$W/prior.app" "$KEEP" && /bin/rmdir "$W"
            /bin/rm -rf "$STAGE"
            exit 0
          fi
          /bin/mv "$DEST" "$W/rejected.app" || exit 1
        fi
        if /bin/mv "$W/prior.app" "$DEST"; then
          /usr/bin/open "$DEST" || true
          /bin/rm -rf "$W" "$STAGE"
        fi
        exit 1
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [scriptURL.path, String(pid), newApp.path, currentApp.path, backupApp.path, stageDir.path]
        launcher.standardInput = FileHandle.nullDevice
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try launcher.run()
        handedOff = true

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
        var found: String?
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard let last = parts.last else { continue }
            let name = last.first == "*" ? String(last.dropFirst()) : String(last)
            guard name == assetName else { continue }
            let hash = String(parts[0]).lowercased()
            guard parts.count == 2, hash.utf8.count == 64,
                  hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  found == nil || found == hash else { return nil }
            found = hash
        }
        return found
    }

    // Only numeric production tags; a malformed/prerelease tag is not evidence of currency.
    static func stableParts(_ version: String) -> [Int]? {
        let text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = text.first == "v" || text.first == "V" ? String(text.dropFirst()) : text
        let fields = clean.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count),
              fields.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy({ (48...57).contains($0) }) && Int($0) != nil }) else { return nil }
        return fields.compactMap { Int($0) } + Array(repeating: 0, count: 3 - fields.count)
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = stableParts(candidate), let b = stableParts(current) else { return false }
        return b.lexicographicallyPrecedes(a)
    }

    private static func unchecked(_ current: String, reason: String = "Could not verify the latest release. Try checking again later.") -> UpdateInfo {
        UpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current, releaseURL: releasesURL,
                   summary: reason, assetName: nil, downloadURL: nil, checksumsURL: nil)
    }

    private static func officialReleaseTag(_ redirectURL: URL) -> String? {
        let comps = redirectURL.pathComponents
        guard redirectURL.scheme == "https", redirectURL.host?.lowercased() == "github.com",
              comps.count == 6, comps[1].lowercased() == "aghamorad",
              comps[2].lowercased() == "routesweep", comps[3] == "releases", comps[4] == "tag",
              stableParts(comps[5]) != nil else { return nil }
        return comps[5]
    }
}
