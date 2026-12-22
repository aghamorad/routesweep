import Foundation

/// The written record of a sweep: what worked, what did not, and where.
enum SweepLog {

    @discardableResult
    static func append(_ run: SweepRun) throws -> URL {
        let url = AppPaths.logFile
        try FileManager.default.createDirectory(
            at: AppPaths.logDirectory,
            withIntermediateDirectories: true
        )

        let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        var text = existing.isEmpty ? preamble : existing
        if !text.hasSuffix("\n") { text += "\n" }
        text += section(for: run)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static let preamble = """
    # RouteSweep log

    One section per sweep, oldest first. Direct checks record endpoint reachability
    and latency (no tunnel traffic); live tunnel sweeps record verified tunnel traffic.

    ---

    """

    static func section(for run: SweepRun) -> String {
        let worked = run.results
            .filter { $0.verdict != .failed }
            .sorted { $0.score < $1.score }
        let failed = run.results
            .filter { $0.verdict == .failed }
            .sorted {
                ($0.target.location.country, $0.target.location.city)
                    < ($1.target.location.country, $1.target.location.city)
            }
        let isDirectOnly = !run.results.isEmpty && run.results.allSatisfy { $0.verificationMode == .directReachability }

        var out = "## \(stamp(run.startedAt)) — \(run.provider.displayName)\n\n"
        out += "**Verification mode:** \(isDirectOnly ? "Direct endpoint reachability (active VPN untouched)" : "Authenticated live tunnel")\n\n"

        if let best = worked.first {
            out += "**Best route:** \(describe(best))\n\n"
            out += isDirectOnly
                ? "**\(worked.count) of \(run.results.count)** endpoints were directly reachable.\n\n"
                : "**\(worked.count) of \(run.results.count)** routes carried verified traffic.\n\n"
        } else if run.results.isEmpty {
            out += "**No routes were tested.**\n\n"
        } else {
            out += "**No working routes found.** Tested \(run.results.count) route(s).\n\n"
        }

        if let baseline = run.baseline, let ping = baseline.pingMs {
            out += "With the tunnel off, ping was \(Int(ping.rounded())) ms"
            if let seconds = baseline.fetchSeconds {
                out += " and a test page came back in \(String(format: "%.2f", seconds)) s"
            }
            out += ".\n\n"
        }

        if !worked.isEmpty {
            out += "### Worked\n\n"
            out += "| Time | Country | City | Node | Route | Mode | Connect | Ping | Jitter | Loss | Fetch | Endpoint/Exit |\n"
            out += "|---|---|---|---|---|---|---|---|---|---|---|---|\n"
            for r in worked {
                let l = r.target.location
                out += "| \(clock(r.testedAt)) | \(cell(l.country)) | \(cell(l.city)) "
                out += "| \(cell(l.node)) | `\(r.target.routeLabel)` | \(cell(r.verificationMode.label)) "
                out += "| \(seconds(r.connectSeconds)) | \(ms(r.pingMs)) | \(ms(r.jitterMs)) "
                out += "| \(percent(r.packetLoss)) | \(r.verificationMode == .directReachability ? "N/A (direct)" : seconds(r.fetchSeconds)) "
                out += "| \(cell(exit(r))) |\n"
            }
            out += "\n"
        }

        if !failed.isEmpty {
            out += "### Did not work\n\n"
            out += "| Time | Country | City | Node | Route | Why |\n"
            out += "|---|---|---|---|---|---|\n"
            for r in failed {
                let l = r.target.location
                out += "| \(clock(r.testedAt)) | \(cell(l.country)) | \(cell(l.city)) "
                out += "| \(cell(l.node)) | `\(r.target.routeLabel)` "
                out += "| \(cell(r.failureReason ?? "failed verification")) |\n"
            }
            out += "\n"
        }

        return out
    }

    private static func describe(_ r: SweepResult) -> String {
        let l = r.target.location
        var parts = [l.city, l.country].filter { !$0.isEmpty }
        if !l.node.isEmpty { parts.append(l.node) }
        var line = "\(parts.joined(separator: ", ")) — `\(r.target.routeLabel)`"
        if let ping = r.pingMs { line += ", ping \(Int(ping.rounded())) ms" }
        if let fetch = r.fetchSeconds { line += ", page in \(String(format: "%.2f", fetch)) s" }
        return line
    }

    private static func exit(_ r: SweepResult) -> String {
        guard let ip = r.exitIP else { return "" }
        guard let country = r.exitCountry, !country.isEmpty else { return ip }
        return "\(ip) · \(country)"
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static func stamp(_ date: Date) -> String { stampFormatter.string(from: date) }
    private static func clock(_ date: Date) -> String { clockFormatter.string(from: date) }

    private static func seconds(_ value: Double?) -> String {
        value.map { String(format: "%.2f s", $0) } ?? "—"
    }

    private static func ms(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded())) ms" } ?? "—"
    }

    private static func percent(_ value: Double?) -> String {
        value.map { String(format: "%.0f%%", $0 * 100) } ?? "—"
    }

    private static func cell(_ value: String) -> String {
        let flat = value
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "|", with: "/")
            .trimmingCharacters(in: .whitespaces)
        return flat.isEmpty ? "—" : flat
    }
}
