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
            summaryStrip
            Divider().opacity(0.35)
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
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 22) {
                StatTile(
                    label: "Tested",
                    value: "\(engine.completedCount)/\(engine.totalCount)",
                    icon: "checklist",
                    iconTint: Theme.sky
                )
                StatTile(
                    label: "Reachable",
                    value: "\(reachableCount)",
                    icon: "checkmark.circle.fill",
                    iconTint: Theme.directSafe,
                    tint: reachableCount > 0 ? Theme.directSafe : .secondary,
                    caption: engine.completedCount > 0
                        ? "\(Int(reachableShare * 100))% of tested" : nil
                )
                StatTile(
                    label: "Best route",
                    value: best.map { $0.target.routeLabel.uppercased() } ?? "—",
                    icon: "trophy.fill",
                    iconTint: Theme.liveTunnel,
                    tint: best.map { Theme.color(for: $0.verdict) } ?? .secondary,
                    caption: best.map { "\($0.target.location.city)" }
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

            if engine.isRunning {
                runningBar
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var runningBar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.65)
                Text(engine.phase.title)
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
        guard engine.completedCount > 0 else { return 0 }
        return Double(reachableCount) / Double(engine.completedCount)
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
            if engine.results.isEmpty {
                quickStartEmptyStage
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(engine.results.count == 1 ? "1 route" : "\(engine.results.count) routes")
                            .font(.system(size: 11, weight: .medium))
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
                        .frame(width: 150)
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
                    Text(r.target.location.city)
                        .lineLimit(1)
                    if !r.target.location.node.isEmpty {
                        Text(r.target.location.node)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .width(min: 150, ideal: 190)

            TableColumn("Country") { (r: SweepResult) in
                Text(r.target.location.country).lineLimit(1)
            }
            .width(min: 80, ideal: 100)

            TableColumn("Route") { (r: SweepResult) in
                Text(r.target.routeLabel)
                    .font(Theme.metric(11))
                    .lineLimit(1)
            }
            .width(min: 70, ideal: 90)

            TableColumn("Connect") { (r: SweepResult) in
                metric(r.connectSeconds, "%.1f", "s")
            }
            .width(min: 58, ideal: 66)

            TableColumn("Ping") { (r: SweepResult) in
                metric(r.pingMs, "%.0f", "ms")
            }
            .width(min: 58, ideal: 66)

            TableColumn("Loss") { (r: SweepResult) in
                metric(r.packetLoss.map { $0 * 100 }, "%.0f", "%")
            }
            .width(min: 50, ideal: 58)

            TableColumn("Fetch") { (r: SweepResult) in
                metric(r.fetchSeconds, "%.2f", "s")
            }
            .width(min: 54, ideal: 62)

            TableColumn("Verdict") { (r: SweepResult) in
                VerdictPill(verdict: r.verdict, compact: true)
            }
            .width(min: 74, ideal: 84)

            TableColumn("Note") { (r: SweepResult) in
                Text(r.failureReason ?? "")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(r.failureReason ?? "")
            }
            .width(min: 100, ideal: 160)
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
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let flag = target.location.flag {
                    Text(flag)
                }
                Text(target.displayLabel)
                    .font(.system(size: 12, weight: .semibold))
                VerdictPill(verdict: result.verdict, compact: true)
                Spacer(minLength: 4)
                Text("handed the client: “\(target.identifier)”")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 16) {
                pair("Connect", result.connectSeconds.map { String(format: "%.2f s", $0) })
                pair("Ping", result.pingMs.map { String(format: "%.1f ms", $0) })
                pair("Jitter", result.jitterMs.map { String(format: "%.1f ms", $0) })
                pair("Loss", result.packetLoss.map { String(format: "%.1f%%", $0 * 100) })
                pair("Fetch", result.fetchSeconds.map { String(format: "%.2f s", $0) })
                pair("Exit", exitText(result))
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

    // MARK: - 1-Click Quick Start Empty Stage

    private var quickStartEmptyStage: some View {
        let isSafeDirect = !state.providerManagesSystemTunnel
        let canLaunchDirectly = !state.providerManagesSystemTunnel || state.activeConnectedVPN == nil
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    SemanticIconBadge(
                        systemImage: isSafeDirect ? "checkmark.shield.fill" : "point.topleft.down.to.point.bottomright.curvepath",
                        tint: isSafeDirect ? Theme.directSafe : Theme.accent,
                        size: 36
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ready to find your fastest route")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        Text(isSafeDirect
                             ? "Pick servers on the left or launch a 1-click check below — your active VPN stays connected."
                             : "Pick servers on the left or choose a preset below to populate your sweep.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            VStack(spacing: 8) {
                QuickStartRow(
                    title: "Lazy Mode (10 Min Auto)",
                    subtitle: "Decides on its own worldwide · finishes in 10 min · excludes Israel",
                    icon: "wand.and.stars",
                    tint: Theme.liveTunnel,
                    badge: canLaunchDirectly ? "10m Auto" : "Plan 10m"
                ) {
                    if canLaunchDirectly && state.status.isDrivable {
                        state.startLazySweep()
                    } else {
                        state.applyLazyMode()
                    }
                }

                QuickStartRow(
                    title: "Sweep Nearby Countries",
                    subtitle: "Turkey, UAE, Armenia, Georgia, Qatar",
                    icon: "location.fill",
                    tint: Theme.directSafe,
                    badge: canLaunchDirectly ? "1-Click Run" : "Pick 5"
                ) {
                    state.applyQuickStart(countries: ["Turkey", "United Arab Emirates", "Armenia", "Georgia", "Qatar"])
                    if canLaunchDirectly && !state.targets.isEmpty && state.status.isDrivable {
                        state.startSweep()
                    }
                }

                QuickStartRow(
                    title: "Sweep Major Europe Hubs",
                    subtitle: "Germany, Netherlands, France, UK, Sweden",
                    icon: "globe.europe.africa.fill",
                    tint: Theme.sky,
                    badge: canLaunchDirectly ? "1-Click Run" : "Pick 5"
                ) {
                    state.applyQuickStart(countries: ["Germany", "Netherlands", "France", "United Kingdom", "Sweden"])
                    if canLaunchDirectly && !state.targets.isEmpty && state.status.isDrivable {
                        state.startSweep()
                    }
                }

                if state.providerKind == .surfshark {
                    QuickStartRow(
                        title: "Quick Dausos Post-Quantum Check",
                        subtitle: "Dausos TLS 443 · Turkey, Germany, Netherlands",
                        icon: "sparkles",
                        tint: Theme.accent,
                        badge: "~6s"
                    ) {
                        state.applyQuickStart(
                            countries: ["Turkey", "Germany", "Netherlands"],
                            preferProtocolIDs: ["dausos"]
                        )
                        if !state.targets.isEmpty && state.status.isDrivable {
                            state.startSweep()
                        }
                    }
                } else {
                    QuickStartRow(
                        title: "Quick 3-Country Test",
                        subtitle: "Fast starter check on Turkey, Germany & Netherlands",
                        icon: "bolt.fill",
                        tint: Theme.violet,
                        badge: canLaunchDirectly ? "1-Click Run" : "Pick 3"
                    ) {
                        state.applyQuickStart(countries: ["Turkey", "Germany", "Netherlands"])
                        if canLaunchDirectly && !state.targets.isEmpty && state.status.isDrivable {
                            state.startSweep()
                        }
                    }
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
