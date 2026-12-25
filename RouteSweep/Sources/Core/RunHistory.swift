import Foundation

struct SweepRun: Codable, Identifiable, Sendable {
    var id: UUID = UUID()
    var startedAt: Date = Date()
    var provider: ProviderKind
    var baseline: BaselineSample?
    var results: [SweepResult]

    var best: SweepResult? {
        results.filter { $0.verdict != .failed }.min { $0.score < $1.score }
    }
}

enum RunHistory {

    private static let maxRuns = 60

    static func load() -> [SweepRun] {
        guard let data = try? Data(contentsOf: AppPaths.historyFile),
              let runs = try? JSONDecoder().decode([SweepRun].self, from: data)
        else { return [] }
        return runs
    }

    static func append(_ run: SweepRun) {
        var runs = load()
        runs.append(run)
        if runs.count > maxRuns { runs.removeFirst(runs.count - maxRuns) }
        guard let data = try? JSONEncoder().encode(runs) else { return }
        try? data.write(to: AppPaths.historyFile, options: .atomic)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: AppPaths.historyFile)
    }

    // MARK: - Export

    static func csv(for run: SweepRun) -> String {
        var rows = [[
            "provider", "location", "node", "country", "protocol", "port",
            "verification_mode", "outcome", "connect_s", "ping_ms", "jitter_ms", "packet_loss_pct",
            "fetch_s", "fetch_ok", "endpoint_or_exit_ip", "exit_country", "verdict", "note",
        ]]

        for r in run.results {
            rows.append([
                run.provider.displayName,
                r.target.location.city,
                r.target.location.node,
                r.target.location.country,
                r.target.proto,
                r.target.port.map(String.init) ?? "",
                r.verificationMode.rawValue,
                r.outcome.rawValue,
                num(r.connectSeconds, 2),
                num(r.pingMs, 1),
                num(r.jitterMs, 1),
                num(r.packetLoss.map { $0 * 100 }, 1),
                num(r.fetchSeconds, 2),
                r.verificationMode == .directReachability ? "n/a" : (r.fetchSucceeded ? "yes" : "no"),
                r.exitIP ?? "",
                r.exitCountry ?? "",
                r.verdict.title,
                r.failureReason ?? "",
            ])
        }
        return rows.map { $0.map(escape).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    private static func num(_ value: Double?, _ places: Int) -> String {
        guard let value else { return "" }
        return String(format: "%.\(places)f", value)
    }

    /// Keep provider-controlled labels literal when this CSV is opened in a spreadsheet.
    /// Quote for CSV separately: quoting alone does not turn a formula into text.
    private static func escape(_ field: String) -> String {
        let first = field.trimmingCharacters(in: .whitespacesAndNewlines).first
        let literal = first.map { "=+-@＝＋－＠".contains($0) } == true ? "'" + field : field
        guard literal.rangeOfCharacter(from: CharacterSet(charactersIn: ",\"\r\n")) != nil else { return literal }
        return "\"" + literal.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func suggestedFileName(for run: SweepRun) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return "RouteSweep-\(run.provider.rawValue)-\(f.string(from: run.startedAt)).csv"
    }
}
