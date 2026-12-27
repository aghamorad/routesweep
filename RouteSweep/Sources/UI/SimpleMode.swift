import SwiftUI

// MARK: - Left panel

/// The beginner's half of the app: 3 clean steps driving the same engine as Advanced.
struct SimplePanel: View {
    @EnvironmentObject var state: AppState
    @State private var countryFilter = ""

    private var filteredCountryChoices: [(name: String, flag: String?)] {
        let q = countryFilter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return state.countryChoices }
        return state.countryChoices.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    intro
                    whereSection
                    howHardSection
                }
                .padding(.horizontal, 14)
                .padding(.top, 38)
                .padding(.bottom, 14)
            }

            Divider().opacity(0.35)
            runBar
        }
    }

    // MARK: Intro

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                BrandMark(size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("RouteSweep")
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    if state.detectedClientsCount > 0 {
                        Text("\(state.detectedClientsCount) VPN \(state.detectedClientsCount == 1 ? "client" : "clients") installed")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.directSafe)
                    }
                }
                Spacer()
            }

            DetectedClientsPicker()
                .tourTarget(.clients)

            if let activeName = state.activeVPNDisplayName {
                if !state.providerManagesSystemTunnel {
                    Label("\(activeName) stays connected during direct checks.", systemImage: "checkmark.shield.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.directSafe)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("\(activeName) is connected — live tunnel checks ask before switching.", systemImage: "exclamationmark.shield.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.liveTunnel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(
                    state.providerManagesSystemTunnel
                        ? "Connects your VPN one server at a time and loads a real test page. Asks first; press Stop anytime."
                        : "Fast endpoint check (TCP handshake + ping). Leaves your VPN on; does not test full VPN tunnels or web pages."
                )
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Step 1 — where

    private var whereSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            StepBadge(
                number: 1,
                title: "Where should traffic go?",
                trailing: state.simpleCountries.isEmpty
                    ? "none picked" : "\(state.simpleCountries.count) picked"
            )

            HStack(spacing: 6) {
                simplePresetButton("Nearby", icon: "location.fill", tint: Theme.directSafe, help: "Nearby regional countries.") {
                    pick(SimplePanel.nearbyCountries)
                }
                simplePresetButton("Europe & US", icon: "globe.europe.africa.fill", tint: Theme.sky, help: "Popular European and North American hubs.") {
                    pick(SimplePanel.popularCountries)
                }
                simplePresetButton("Clear", icon: "xmark", tint: Theme.danger, enabled: !state.simpleCountries.isEmpty, help: "Clear picked countries.") {
                    state.simpleCountries.removeAll()
                }
            }

            SearchField(placeholder: "Filter countries…", text: $countryFilter)

            Text(pickedSummary)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            countryList
        }
        .tourTarget(.countries)
    }

    private var countryList: some View {
        let choices = filteredCountryChoices
        return ScrollView {
            if choices.isEmpty {
                Text(state.locations.isEmpty
                     ? (state.catalogMetadata.note ?? "No server list loaded yet.")
                     : "No countries match “\(countryFilter)”.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity)
            } else {
                FlowRow(spacing: 5) {
                    ForEach(choices, id: \.name) { choice in
                        CountryChip(
                            name: choice.name,
                            flag: choice.flag,
                            isOn: state.simpleCountries.contains(choice.name)
                        ) {
                            toggle(choice.name)
                        }
                    }
                }
                .padding(7)
            }
        }
        .frame(height: 152)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6)
        )
    }

    private var pickedSummary: String {
        let names = state.simpleCountries.sorted()
        guard !names.isEmpty else {
            return "Choose at least one country, or tap Nearby."
        }
        let shown = names.prefix(5).joined(separator: ", ")
        let extra = names.count - min(names.count, 5)
        return extra > 0
            ? "Picked: \(shown), +\(extra) more"
            : "Picked: \(shown)"
    }

    private func toggle(_ name: String) {
        guard !state.engine.isRunning else { return }
        if state.simpleCountries.contains(name) {
            state.simpleCountries.remove(name)
        } else {
            state.simpleCountries.insert(name)
        }
    }

    private func pick(_ names: [String]) {
        guard !state.engine.isRunning else { return }
        let known = Set(state.countries)
        state.simpleCountries = Set(names.filter(known.contains))
    }

    private func simplePresetButton(
        _ title: String,
        icon: String,
        tint: Color,
        enabled: Bool = true,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(enabled ? tint : Color.secondary.opacity(0.45))
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(Capsule().fill(enabled ? tint.opacity(0.12) : Color.primary.opacity(0.04)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled || state.engine.isRunning)
        .help(help)
    }

    static let nearbyCountries = [
        "Turkey", "United Arab Emirates", "Armenia", "Georgia", "Qatar",
    ]
    static let popularCountries = [
        "Germany", "Netherlands", "France", "United Kingdom", "United States", "Canada",
    ]

    // MARK: Step 2 — how hard

    private var howHardSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            StepBadge(number: 2, title: "How thorough?")

            Picker("", selection: $state.simpleDepth) {
                ForEach(SimpleDepth.allCases) { depth in
                    Text(depth.title).tag(depth)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(state.engine.isRunning)

            Text(state.simpleDepth.blurb)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                state.uiMode = .advanced
            } label: {
                Text("Want ports, individual servers, or custom timeouts? Switch to Advanced.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.plain)
            .disabled(state.engine.isRunning || state.engine.isStopping)
            .accessibilityLabel("Switch to Advanced mode for ports, individual servers, and custom timeouts")
        }
        .tourTarget(.depth)
    }

    // MARK: Step 3 — run

    private var runBar: some View {
        let isSafeDirect = !state.providerManagesSystemTunnel
        let runTint: Color = isSafeDirect ? Theme.directSafe : Theme.liveTunnel
        return VStack(alignment: .leading, spacing: 8) {
            if state.engine.isRunning || state.engine.isStopping {
                runningSummary
            }

            HStack(spacing: 6) {
                Text(state.routeCountBreakdownText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if !estimateText.isEmpty {
                    Text(estimateText)
                        .font(Theme.metric(11))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }

            KeepLogQuestion()

            if state.engine.isStopping {
                Label("Stopping…", systemImage: "hourglass")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(Capsule().fill(Theme.liveTunnel.opacity(0.75)))
                    .accessibilityLabel("Stopping sweep")
            } else if state.engine.isRunning {
                Button(role: .destructive) {
                    state.stopSweep()
                } label: {
                    Label("Stop Sweep", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RouteCapsuleButtonStyle(tint: Theme.danger, prominent: true))
            } else {
                Button {
                    state.requestStartSweep()
                } label: {
                    Label(
                        isSafeDirect ? "Find Best Direct Route" : "Find My Best Route",
                        systemImage: isSafeDirect ? "checkmark.shield.fill" : "bolt.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(RouteCapsuleButtonStyle(tint: runTint, prominent: true))
                .disabled(state.targets.isEmpty || !state.status.isDrivable)
                .tourTarget(.run)
            }

            Hint(idleHint, icon: idleHintIcon)
        }
        .padding(14)
    }

    private var runningSummary: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("\(state.engine.completedCount) of \(state.engine.totalCount) recorded")
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                Text(state.engine.isStopping ? "Stopping" : plainPhase(state.engine.phase))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            ProgressView(
                value: Double(state.engine.completedCount),
                total: Double(max(state.engine.totalCount, 1))
            )
            .controlSize(.small)
            if let target = state.engine.currentTarget {
                Text(target.displayLabel)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var estimateText: String {
        let seconds = state.estimatedSeconds
        guard seconds >= 1 else { return "" }
        if seconds < 90 { return "≈\(Int(seconds.rounded()))s" }
        let minutes = Int((seconds / 60).rounded())
        return minutes < 60 ? "≈\(minutes) min" : "≈\(minutes / 60)h \(minutes % 60)m"
    }

    private var idleHint: String {
        if state.providerManagesSystemTunnel {
            switch state.status.cliState {
            case .untrustedPathRejected, .incompatible, .stale:
                return state.status.advisory ?? state.status.detail
            case .missing where state.status.installed:
                return state.status.advisory ?? state.status.detail
            default:
                break
            }
        }
        if !state.status.installed {
            return "\(state.providerKind.displayName) is not installed on this Mac."
        }
        if !state.status.loggedIn {
            return state.status.advisory ?? "Sign in inside the \(state.providerKind.displayName) app, then press Refresh."
        }
        if state.catalogMetadata.state.isFailure {
            return state.catalogMetadata.state.failureReason ?? "Server list unavailable. Press Refresh to try again."
        }
        if state.simpleCountries.isEmpty {
            return "Choose at least one country above."
        }
        if state.targets.isEmpty {
            return "No testable routes matched. Switch to Advanced to inspect protocols and ports."
        }
        if !state.providerManagesSystemTunnel {
            return "Direct TCP/TLS reachability + ping (\(estimateText)). Your active VPN stays untouched."
        }
        return "Asks confirmation first, then tests live tunnels one by one (\(estimateText))."
    }

    private var idleHintIcon: String {
        if !state.status.isDrivable || state.simpleCountries.isEmpty { return "exclamationmark.triangle" }
        return "info.circle"
    }
}

// MARK: - Right side

/// Results for someone who does not want a table. The winner first, in honest words.
struct SimpleResults: View {
    @EnvironmentObject var state: AppState

    private var engine: SweepEngine { state.engine }

    var body: some View {
        Group {
            if engine.isRunning || engine.isStopping {
                sweepInProgress
            } else if engine.accounting.scheduled > 0 && engine.accounting.tested == 0 {
                UntestedRunNotice(reason: engine.stopReason, counts: engine.accounting)
            } else if engine.results.isEmpty {
                beforeYouStart
            } else {
                // Sorting belongs to the data pass, never to an individual row.
                let ranked = engine.results.sorted { $0.score < $1.score }
                if let winner = ranked.first(where: { $0.verdict != .failed }) {
                    withWinner(winner, ranked: ranked)
                } else {
                    allFailed(ranked: ranked)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Before

    private var beforeYouStart: some View {
        let isSafeDirect = !state.providerManagesSystemTunnel
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    SemanticIconBadge(
                        systemImage: isSafeDirect ? "checkmark.shield.fill" : "bolt.horizontal.fill",
                        tint: isSafeDirect ? Theme.directSafe : Theme.liveTunnel,
                        size: 38
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isSafeDirect ? "Direct server reachability check" : "Find your fastest working tunnel")
                            .font(.system(size: 16.5, weight: .bold, design: .rounded))
                        Text(isSafeDirect
                             ? "Pick a 1-click preset below or choose countries on the left. Your active VPN stays connected."
                             : "Pick a preset below or choose countries on the left. You will confirm before any tunnel changes.")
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
                        state.applyQuickStart(countries: SimplePanel.nearbyCountries)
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

                    if state.providerKind == .surfshark {
                        QuickStartRow(
                            title: "Quick TCP 443 Endpoint Check",
                            subtitle: "TCP 443 handshake + ping · Turkey, Germany, Netherlands",
                            icon: "sparkles",
                            tint: Theme.accent,
                            badge: "~6s"
                        ) {
                            state.applyQuickStart(
                                countries: ["Turkey", "Germany", "Netherlands"],
                                preferProtocolIDs: ["dausos"]
                            )
                            state.requestStartSweep()
                        }
                    }
                }

                Divider().opacity(0.35)

                VStack(alignment: .leading, spacing: 10) {
                    quickFactRow(
                        icon: isSafeDirect ? "checkmark.shield.fill" : "arrow.triangle.2.circlepath",
                        tint: isSafeDirect ? Theme.directSafe : Theme.liveTunnel,
                        title: isSafeDirect ? "Direct reachability vs. full tunnel" : "Tests one real tunnel at a time",
                        detail: isSafeDirect
                            ? "Surfshark direct checks measure DNS, TCP 443/1443 handshake, and ping without disconnecting your VPN. Connect inside Surfshark to verify full tunnel traffic."
                            : "Live sweeps connect, load a real test page through the tunnel, and disconnect cleanly after each route."
                    )
                    quickFactRow(
                        icon: "trophy.fill",
                        tint: Theme.accent,
                        title: "Clear accounting, zero guesswork",
                        detail: "Every scheduled route is recorded as reachable/working, failed, skipped, or canceled, with the exact reason if a run stops early."
                    )
                }
            }
            .padding(24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func quickFactRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            SemanticIconBadge(systemImage: icon, tint: tint, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sweepInProgress: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text(engine.isStopping ? "Stopping cleanly…" : plainPhase(engine.phase))
                .font(.system(size: 15, weight: .semibold))
            if let target = engine.currentTarget {
                Text(target.displayLabel)
                    .font(Theme.metric(12))
                    .foregroundStyle(.secondary)
            }
            Text("\(engine.completedCount) of \(engine.totalCount) recorded")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            ProgressView(
                value: Double(engine.completedCount),
                total: Double(max(engine.totalCount, 1))
            )
            .frame(width: 260)
            Text(state.providerManagesSystemTunnel
                 ? "Testing live VPN tunnels one at a time. Press Stop anytime to disconnect cleanly and keep results tested so far."
                 : "Probing Surfshark endpoints directly. Your current VPN stays connected the whole time.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .padding(30)
    }

    // MARK: Winner

    private func withWinner(_ winner: SweepResult, ranked: [SweepResult]) -> some View {
        let acct = engine.accounting
        let isDirect = winner.verificationMode == .directReachability
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let reason = engine.stopReason, reason != .completed {
                    stopReasonBanner(reason)
                }

                winnerCard(winner)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(isDirect ? "Endpoint results" : "Route results")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text(accountingSummary(acct, isDirect: isDirect))
                            .font(Theme.metric(10.5))
                            .foregroundStyle(.secondary)
                    }

                    resultList(ranked, winnerID: winner.id)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                            .fill(Color.primary.opacity(0.035))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    )
                }

                Button {
                    state.uiMode = .advanced
                } label: {
                    Label("Inspect full table in Advanced", systemImage: "tablecells")
                }
                .controlSize(.small)
                .help("Opens the same run in the advanced table view")
            }
            .padding(24)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func resultList(_ ranked: [SweepResult], winnerID: SweepResult.ID?) -> some View {
        let lastID = ranked.last?.id
        return LazyVStack(spacing: 0) {
            ForEach(ranked) { result in
                VStack(spacing: 0) {
                    resultRow(result, isWinner: result.id == winnerID)
                    if result.id != lastID { Divider() }
                }
            }
        }
    }

    private func stopReasonBanner(_ reason: SweepStopReason) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Theme.liveTunnel)
            VStack(alignment: .leading, spacing: 1) {
                Text(reason.title)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(reason.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.liveTunnel.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.liveTunnel.opacity(0.32), lineWidth: 0.6))
    }

    private func winnerCard(_ winner: SweepResult) -> some View {
        let target = winner.target
        let tint = Theme.color(for: winner.verdict)
        let isDirect = winner.verificationMode == .directReachability

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                if let flag = target.location.flag {
                    Text(flag).font(.system(size: 30))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.location.city.isEmpty
                         ? target.location.country : target.location.city)
                        .font(.system(size: 20, weight: .bold))
                    Text(routeWords(target))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 4) {
                    VerdictPill(verdict: winner.verdict)
                    Text(winner.verificationMode.label)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            Text(plainReason(winner))
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 18) {
                if isDirect {
                    PlainStat(label: "TCP handshake", value: seconds(winner.connectSeconds))
                    PlainStat(label: "Round trip", value: milliseconds(winner.pingMs))
                    PlainStat(label: "Packet loss", value: winner.packetLoss.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
                } else {
                    PlainStat(label: "Tunnel connect", value: seconds(winner.connectSeconds))
                    PlainStat(label: "Round trip", value: milliseconds(winner.pingMs))
                    PlainStat(label: "Page load", value: seconds(winner.fetchSeconds))
                }
            }

            if isDirect {
                if let ip = winner.exitIP {
                    Text("Resolved server endpoint: \(ip) (direct reachability check — no VPN tunnel was opened).")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            } else if let exit = winner.exitCountry, !exit.isEmpty {
                Text("Verified tunnel exit: \(exit)\(winner.exitIP.map { " (\($0))" } ?? "").")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("NEXT STEP")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Text(useInstructions(target))
                    .font(.system(size: 11.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(tint.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(tint.opacity(0.38), lineWidth: 0.8)
        )
    }

    private func resultRow(_ result: SweepResult, isWinner: Bool) -> some View {
        HStack(spacing: 9) {
            if isWinner {
                Image(systemName: "star.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.color(for: .excellent))
            } else {
                Image(systemName: "circle.fill")
                    .font(.system(size: 6))
                    .foregroundStyle(outcomeTint(result).opacity(0.75))
            }

            if let flag = result.target.location.flag {
                Text(flag).font(.system(size: 12))
            }

            VStack(alignment: .leading, spacing: 0) {
                Text(result.target.location.city.isEmpty
                     ? result.target.location.country
                     : result.target.location.city)
                    .font(.system(size: 12, weight: isWinner ? .semibold : .regular))
                    .lineLimit(1)
                if let failure = result.failureReason, result.verdict == .failed {
                    Text(failure)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            Text(result.target.routeLabel.uppercased())
                .font(Theme.metric(10))
                .foregroundStyle(.secondary)

            if result.outcome == .skipped || result.outcome == .canceled {
                Text(result.outcome == .canceled ? "Canceled" : "Skipped")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            } else {
                VerdictPill(verdict: result.verdict, compact: true)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
    }

    private func outcomeTint(_ result: SweepResult) -> Color {
        if result.outcome == .skipped || result.outcome == .canceled { return .secondary }
        return Theme.color(for: result.verdict)
    }

    // MARK: All failed

    private func allFailed(ranked: [SweepResult]) -> some View {
        let isDirect = engine.results.allSatisfy { $0.verificationMode == .directReachability }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let reason = engine.stopReason, reason != .completed {
                    stopReasonBanner(reason)
                }

                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.color(for: .poor))
                    Text(isDirect ? "No endpoints responded directly" : "Not one route carried traffic")
                        .font(.system(size: 17, weight: .semibold))
                }

                Text(isDirect
                     ? "None of the checked endpoints answered TCP/TLS handshake probes from this network."
                     : "Every tested route either refused to connect or connected without carrying traffic.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ExplainRow(
                    number: 1,
                    title: "Try a different set of countries",
                    text: "Some routes are filtered from your ISP at particular hours. Try nearby hubs or Northern Europe.")
                ExplainRow(
                    number: 2,
                    title: "Switch to Advanced to test more protocols",
                    text: "Open Protocols & Ports in Advanced mode to compare TCP 443, Stealth, WStunnel, or Lightway TCP.")
                ExplainRow(
                    number: 3,
                    title: "Check the client directly",
                    text: "Open \(state.providerKind.displayName) and verify it is signed in and able to connect manually.")

                resultList(ranked, winnerID: nil)
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                )

                Button {
                    state.uiMode = .advanced
                } label: {
                    Label("Inspect full table in Advanced", systemImage: "tablecells")
                }
                .controlSize(.small)
            }
            .padding(24)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func accountingSummary(_ acct: SweepAccounting, isDirect: Bool) -> String {
        var parts = ["\(acct.succeeded) \(isDirect ? "reachable" : "worked")"]
        if acct.failed > 0 { parts.append("\(acct.failed) failed") }
        if acct.skipped > 0 { parts.append("\(acct.skipped) skipped") }
        if acct.canceled > 0 { parts.append("\(acct.canceled) canceled") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Copy helpers

func plainPhase(_ phase: SweepPhase) -> String {
    switch phase {
    case .idle: return "Getting ready"
    case .connecting: return "Connecting to server"
    case .measuring: return "Measuring route"
    case .disconnecting: return "Disconnecting"
    case .cooling: return "Settling client"
    }
}

private func plainRouteLabel(_ target: RouteTarget) -> String {
    if target.provider == .surfshark {
        switch target.proto {
        case "dausos": return "TCP 443 Direct Check"
        case "openvpntcp": return "TCP 1443/443 Direct Check"
        default: break
        }
    }
    guard let port = target.port else { return target.proto.uppercased() }
    return "\(target.proto.uppercased()) on port \(port)"
}

private func routeWords(_ target: RouteTarget) -> String {
    let base = target.location.country.isEmpty
        ? target.location.node
        : target.location.country
    return "\(base) · \(plainRouteLabel(target))"
}

private func plainReason(_ result: SweepResult) -> String {
    guard let ping = result.pingMs else {
        return "Completed without latency data."
    }
    if result.verificationMode == .directReachability {
        switch result.verdict {
        case .excellent:
            return "Direct TCP/TLS handshake succeeded and ping averaged \(Int(ping.rounded())) ms — strong endpoint reachability."
        case .good:
            return "Direct TCP/TLS endpoint responded cleanly at \(Int(ping.rounded())) ms."
        case .usable:
            return "Endpoint answered directly at \(Int(ping.rounded())) ms. Usable, though higher latency."
        case .poor:
            return "Endpoint responded slowly at \(Int(ping.rounded())) ms."
        case .failed:
            return "Endpoint did not respond to direct TCP/TLS check."
        }
    }
    switch result.verdict {
    case .excellent:
        return "Connected quickly, loaded the test page, and averaged \(Int(ping.rounded())) ms."
    case .good:
        return "Connected cleanly, carried real traffic, and averaged \(Int(ping.rounded())) ms."
    case .usable:
        return "Carried traffic at \(Int(ping.rounded())) ms. Fine for browsing, likely slower for calls."
    case .poor:
        return "Connected and carried traffic, but \(Int(ping.rounded())) ms is high latency."
    case .failed:
        return "Did not carry usable traffic."
    }
}

private func useInstructions(_ target: RouteTarget) -> String {
    if target.provider == .surfshark {
        let place = target.location.city.isEmpty ? target.location.country : "\(target.location.city), \(target.location.country)"
        return "Open Surfshark and connect to \(place). Direct checks only verify endpoint reachability — test browsing once connected in Surfshark."
    }
    var line = "In \(target.provider.displayName), connect to “\(target.identifier)”."
    if let port = target.port {
        line += " Set protocol to \(target.proto.uppercased()) on port \(port)."
    } else {
        line += " Set protocol to \(target.proto.uppercased())."
    }
    return line
}

private func seconds(_ value: Double?) -> String {
    guard let value else { return "—" }
    return String(format: "%.2f s", value)
}

private func milliseconds(_ value: Double?) -> String {
    guard let value else { return "—" }
    return String(format: "%.0f ms", value)
}

// MARK: - Small pieces

private struct StepBadge: View {
    let number: Int
    let title: String
    var trailing: String?

    var body: some View {
        HStack(spacing: 7) {
            Text("\(number)")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 17, height: 17)
                .background(Circle().fill(Theme.brandGradient))
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing)
                    .font(Theme.metric(10))
                    .foregroundStyle(Theme.accent)
                    .fixedSize()
            }
        }
    }
}

private struct CountryChip: View {
    let name: String
    let flag: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let flag {
                    Text(flag).font(.system(size: 11))
                }
                Text(name)
                    .font(.system(size: 11, weight: isOn ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(Theme.cardFill(isOn))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Theme.cardStroke(isOn), lineWidth: isOn ? 1 : 0.6)
            )
            .foregroundStyle(isOn ? Theme.accent : Color.primary.opacity(0.85))
        }
        .buttonStyle(.plain)
    }
}

private struct PlainStat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
            Text(value)
                .font(Theme.metric(14, weight: .semibold))
        }
    }
}

private struct ExplainRow: View {
    let number: Int
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.brandGradient))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A stopped or skipped check is not a failed connection, nor is it a fresh empty screen.
struct UntestedRunNotice: View {
    let reason: SweepStopReason?
    let counts: SweepAccounting
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(reason?.title ?? "No routes tested", systemImage: "info.circle")
                .font(.headline)
            Text("No routes were tested.")
            Text("\(counts.scheduled) scheduled · \(counts.skipped) skipped · \(counts.canceled) canceled")
                .foregroundStyle(.secondary)
            if let reason, reason != .completed { Text(reason.detail).font(.callout) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}
