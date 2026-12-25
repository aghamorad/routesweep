import SwiftUI

enum ResultSort: String, CaseIterable, Identifiable {
    case best
    case connect
    case ping
    case loss
    case fetch
    case location

    var id: String { rawValue }

    var title: String {
        switch self {
        case .best: return "Best route"
        case .connect: return "Fastest connect"
        case .ping: return "Lowest ping"
        case .loss: return "Least loss"
        case .fetch: return "Fastest fetch"
        case .location: return "Location"
        }
    }

    func apply(_ results: [SweepResult]) -> [SweepResult] {
        switch self {
        case .best: return results.sorted { $0.score < $1.score }
        case .connect: return results.sorted { $0.connectSort < $1.connectSort }
        case .ping: return results.sorted { $0.pingSort < $1.pingSort }
        case .loss: return results.sorted { $0.lossSort < $1.lossSort }
        case .fetch: return results.sorted { $0.fetchSort < $1.fetchSort }
        case .location: return results.sorted { $0.locationSort < $1.locationSort }
        }
    }
}

struct ResultsPanel: View {
    @EnvironmentObject var state: AppState
    @State private var sort: ResultSort = .best
    @State private var selection: SweepResult.ID?

    private var engine: SweepEngine { state.engine }

    var body: some View {
        VStack(spacing: 0) {
            if !engine.results.isEmpty || engine.isRunning || engine.isStopping {
                summaryStrip
                Divider().opacity(0.35)
            }
            tableArea
            if let selected = selectedResult {
                Divider().opacity(0.35)
                detailBar(selected)
            }
        }
    }

    private var selectedResult: SweepResult? {
        guard let selection else { return nil }
        return engine.results.first { $0.id == selection }
    }

    // MARK: - Summary

    private var summaryStrip: some View {
        let acct = engine.accounting
        let isDirect = !engine.results.isEmpty && engine.results.allSatisfy { $0.verificationMode == .directReachability }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 18) {
                StatTile(
                    label: "Recorded",
                    value: "\(acct.processed)/\(acct.scheduled)",
                    icon: "checklist",
                    iconTint: Theme.sky,
                    caption: acct.pending > 0 ? "\(acct.pending) remaining" : nil
                )
                StatTile(
                    label: isDirect ? "Reachable" : "Worked",
                    value: "\(acct.succeeded)",
                    icon: "checkmark.circle.fill",
                    iconTint: Theme.directSafe,
                    tint: acct.succeeded > 0 ? Theme.directSafe : .secondary,
                    caption: accountingCaption(acct)
                )
                StatTile(
                    label: "Best route",
                    value: best.map { $0.target.routeLabel.uppercased() } ?? "—",
                    icon: "trophy.fill",
                    iconTint: Theme.liveTunnel,
                    tint: best.map { Theme.color(for: $0.verdict) } ?? .secondary,
                    caption: best.map { $0.target.location.city.isEmpty ? $0.target.location.country : $0.target.location.city }
                )
                StatTile(
                    label: "Best ping",
                    value: bestPing.map { String(format: "%.0f ms", $0) } ?? "—",
                    icon: "gauge.with.dots.needle.67percent",
                    iconTint: Theme.accent,
                    caption: baselinePing.map { String(format: "no-tunnel %.0f ms", $0) }
                )
                Spacer(minLength: 0)
            }

            if let reason = engine.stopReason, reason != .completed, !engine.isRunning {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.liveTunnel)
                    Text("\(reason.title): \(reason.detail)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            if engine.isRunning || engine.isStopping {
                runningBar
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func accountingCaption(_ acct: SweepAccounting) -> String? {
        var parts: [String] = []
        if acct.failed > 0 { parts.append("\(acct.failed) failed") }
        if acct.skipped > 0 { parts.append("\(acct.skipped) skipped") }
        if acct.canceled > 0 { parts.append("\(acct.canceled) canceled") }
        if parts.isEmpty {
            return acct.processed > 0 ? "\(Int(reachableShare * 100))% ok" : nil
        }
        return parts.joined(separator: " · ")
    }

    private var runningBar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.65)
                Text(engine.isStopping ? "Stopping" : engine.phase.title)
                    .font(.system(size: 11, weight: .semibold))
                if let target = engine.currentTarget {
                    Text(target.displayLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(engine.activity)
                    .font(Theme.metric(11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ProgressView(
                value: Double(engine.completedCount),
                total: Double(max(engine.totalCount, 1))
            )
            .controlSize(.small)
        }
    }

    private var reachableCount: Int {
        engine.results.filter { $0.verdict != .failed }.count
    }

    private var reachableShare: Double {
        guard engine.testedCount > 0 else { return 0 }
        return Double(reachableCount) / Double(engine.testedCount)
    }

    private var best: SweepResult? {
        engine.results.filter { $0.verdict != .failed }.min { $0.score < $1.score }
    }

    private var bestPing: Double? {
        engine.results.compactMap(\.pingMs).min()
    }

    private var baselinePing: Double? {
        engine.baseline?.pingMs
    }

    // MARK: - Table

    private var tableArea: some View {
        Group {
            if !engine.isRunning && !engine.isStopping && engine.accounting.scheduled > 0 && engine.accounting.tested == 0 {
                UntestedRunNotice(reason: engine.stopReason, counts: engine.accounting)
            } else if engine.results.isEmpty && (engine.isRunning || engine.isStopping) {
                Spacer()
            } else if engine.results.isEmpty {
                quickStartEmptyStage
            } else {
                let isDirect = engine.results.allSatisfy { $0.verificationMode == .directReachability }
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(engine.results.count == 1 ? "1 route" : "\(engine.results.count) routes")
                            .font(.system(size: 11, weight: .medium))
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(isDirect ? "Direct reachability" : "Tunnel verified")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Text("Sort")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $sort) {
                            ForEach(ResultSort.allCases) { key in
                                Text(key.title).tag(key)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 145)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)

                    table
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var table: some View {
        let rows = sort.apply(engine.results)
        let bestID = best?.id

        return Table(rows, selection: $selection) {
            TableColumn("Location") { (r: SweepResult) in
                HStack(spacing: 5) {
                    if r.id == bestID {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(Theme.color(for: .excellent))
                            .help("Best route in this sweep")
                    }
                    if let flag = r.target.location.flag {
                        Text(flag).font(.system(size: 10))
                    }
                    Text(r.target.location.city.isEmpty ? r.target.location.country : r.target.location.city)
                        .lineLimit(1)
                    if !r.target.location.node.isEmpty {
                        Text(r.target.location.node)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .width(min: 112, ideal: 165)

            TableColumn("Country") { (r: SweepResult) in
                Text(r.target.location.country).lineLimit(1)
            }
            .width(min: 62, ideal: 88)

            TableColumn("Route") { (r: SweepResult) in
                Text(r.target.routeLabel)
                    .font(Theme.metric(11))
                    .lineLimit(1)
            }
            .width(min: 54, ideal: 76)

            TableColumn("Connect") { (r: SweepResult) in
                metric(r.connectSeconds, "%.2f", "s")
            }
            .width(min: 48, ideal: 58)

            TableColumn("Ping") { (r: SweepResult) in
                metric(r.pingMs, "%.0f", "ms")
            }
            .width(min: 44, ideal: 56)

            TableColumn("Loss") { (r: SweepResult) in
                metric(r.packetLoss.map { $0 * 100 }, "%.0f", "%")
            }
            .width(min: 38, ideal: 48)

            TableColumn("Fetch") { (r: SweepResult) in
                if r.verificationMode == .directReachability {
                    Text("Direct")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                } else {
                    metric(r.fetchSeconds, "%.2f", "s")
                }
            }
            .width(min: 42, ideal: 54)

            TableColumn("Verdict") { (r: SweepResult) in
                if r.outcome == .skipped || r.outcome == .canceled {
                    Text(r.outcome == .canceled ? "Canceled" : "Skipped")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                } else {
                    VerdictPill(verdict: r.verdict, compact: true)
                }
            }
            .width(min: 66, ideal: 78)

            TableColumn("Note") { (r: SweepResult) in
                Text(r.failureReason ?? "")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(r.failureReason ?? "")
            }
            .width(min: 72, ideal: 130)
        }
        .font(.system(size: 11))
    }

    private func metric(_ value: Double?, _ format: String, _ unit: String) -> some View {
        Group {
            if let value {
                Text(String(format: format, value) + " " + unit)
                    .font(Theme.metric(11))
            } else {
                Text("—")
                    .font(Theme.metric(11))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Detail

    private func detailBar(_ result: SweepResult) -> some View {
        let target = result.target
        let isDirect = result.verificationMode == .directReachability
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let flag = target.location.flag {
                    Text(flag)
                }
                Text(target.displayLabel)
                    .font(.system(size: 12, weight: .semibold))
                VerdictPill(verdict: result.verdict, compact: true)
                Text(result.verificationMode.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("target: “\(target.identifier)”")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 16) {
                pair(isDirect ? "Handshake" : "Connect", result.connectSeconds.map { String(format: "%.2f s", $0) })
                pair("Ping", result.pingMs.map { String(format: "%.1f ms", $0) })
                pair("Jitter", result.jitterMs.map { String(format: "%.1f ms", $0) })
                pair("Loss", result.packetLoss.map { String(format: "%.1f%%", $0 * 100) })
                pair("Fetch", isDirect ? "N/A (direct)" : result.fetchSeconds.map { String(format: "%.2f s", $0) })
                pair(isDirect ? "Resolved IP" : "Exit", exitText(result))
                Spacer(minLength: 0)
            }

            if let reason = result.failureReason {
                Text(reason)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.color(for: .failed))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035))
    }

    // MARK: - Advanced Empty Stage

    private var quickStartEmptyStage: some View {
        let isSafeDirect = !state.providerManagesSystemTunnel
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                SemanticIconBadge(
                    systemImage: isSafeDirect ? "checkmark.shield.fill" : "point.topleft.down.to.point.bottomright.curvepath",
                    tint: isSafeDirect ? Theme.directSafe : Theme.accent,
                    size: 36
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Advanced sweep workspace")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text(isSafeDirect
                         ? "Select cities, individual clusters, or static IPs on the left — or start a quick preset below."
                         : "Pick servers, protocols, and ports on the left — or launch a preset below (confirms before switching VPN).")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 8) {
                QuickStartRow(
                    title: "Lazy Mode (10 Min Auto)",
                    subtitle: "Worldwide auto-sweep · 10 min · excludes Israel",
                    icon: "wand.and.stars",
                    tint: Theme.liveTunnel,
                    badge: isSafeDirect ? "10m Auto" : "Confirm 10m"
                ) {
                    state.requestStartLazySweep()
                }

                QuickStartRow(
                    title: "Sweep Nearby Countries",
                    subtitle: "Turkey, UAE, Armenia, Georgia, Qatar",
                    icon: "location.fill",
                    tint: Theme.directSafe,
                    badge: isSafeDirect ? "1-Click" : "Confirm"
                ) {
                    state.applyQuickStart(countries: ["Turkey", "United Arab Emirates", "Armenia", "Georgia", "Qatar"])
                    state.requestStartSweep()
                }

                QuickStartRow(
                    title: "Sweep Major Europe Hubs",
                    subtitle: "Germany, Netherlands, France, UK, Sweden",
                    icon: "globe.europe.africa.fill",
                    tint: Theme.sky,
                    badge: isSafeDirect ? "1-Click" : "Confirm"
                ) {
                    state.applyQuickStart(countries: ["Germany", "Netherlands", "France", "United Kingdom", "Sweden"])
                    state.requestStartSweep()
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func exitText(_ result: SweepResult) -> String? {
        guard let ip = result.exitIP else { return nil }
        guard let country = result.exitCountry, !country.isEmpty else { return ip }
        return "\(ip) · \(country)"
    }

    private func pair(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
            Text(value ?? "—")
                .font(Theme.metric(12))
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
        }
    }
}
