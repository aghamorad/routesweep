import SwiftUI

// MARK: - Left panel

/// The beginner's half of the app. Three questions, each with an explanation,
/// driving the same engine the advanced panel drives.
struct SimplePanel: View {
    @EnvironmentObject var state: AppState
    @State private var showLiveTunnelWarning = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    intro
                    whereSection
                }
                .padding(.horizontal, 14)
                .padding(.top, 38)
                .padding(.bottom, 14)
            }

            Divider().opacity(0.35)
            runBar
        }
        .alert("Your VPN is currently connected", isPresented: $showLiveTunnelWarning) {
            Button("Keep Current VPN (Cancel)", role: .cancel) {}
            if state.providerKind != .surfshark {
                Button("Switch to Surfshark Direct Check") {
                    state.providerKind = .surfshark
                }
            }
            Button("Continue Live Tunnel Sweep", role: .destructive) {
                state.startSweep()
            }
        } message: {
            let activeName = state.activeConnectedVPN?.kind.displayName ?? "Your VPN"
            Text("\(activeName) is connected right now. Sweeping live tunnels on \(state.providerKind.displayName) will temporarily disconnect it. Surfshark Direct Check tests servers without touching your active VPN.")
        }
    }

    // MARK: Intro

    private var intro: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                BrandMark(size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("RouteSweep")
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    if state.detectedClientsCount > 0 {
                        Text("\(state.detectedClientsCount) VPN clients detected")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.color(for: .excellent))
                    }
                }
                Spacer()
            }

            DetectedClientsPicker()
                .tourTarget(.clients)

            if let active = state.activeConnectedVPN {
                if !state.providerManagesSystemTunnel {
                    Label("\(active.kind.displayName) stays connected during direct checks.", systemImage: "checkmark.shield.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.color(for: .excellent))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("\(active.kind.displayName) is active — live tunnel sweeps ask before switching.", systemImage: "exclamationmark.shield.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.color(for: .usable))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(
                    state.providerManagesSystemTunnel
                        ? "Tries each server and protocol one by one and keeps the best."
                        : "Probes Surfshark clusters directly without disconnecting your active VPN."
                )
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Step 1 — where

    private var whereSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            StepBadge(
                number: 1,
                title: "Where should your traffic come out?",
                trailing: state.simpleCountries.isEmpty
                    ? "none picked" : "\(state.simpleCountries.count) picked"
            )

            Hint(
                "Two or three countries is plenty — every one you add makes the sweep longer."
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

            Text(pickedSummary)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            countryList
        }
        .tourTarget(.countries)
    }

    private var countryList: some View {
        let choices = state.countryChoices
        return ScrollView {
            if choices.isEmpty {
                Text(state.locations.isEmpty
                     ? "No server list loaded yet."
                     : "This client reported no countries.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(8)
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
        .frame(height: 118)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6)
        )
    }

    /// Names the picks, because the ones that matter are usually scrolled out
    /// of sight in an alphabetical list of two hundred.
    private var pickedSummary: String {
        let names = state.simpleCountries.sorted()
        guard !names.isEmpty else {
            return "Nothing picked yet — choose at least one country, or press Nearby."
        }
        let shown = names.prefix(6).joined(separator: ", ")
        let extra = names.count - min(names.count, 6)
        return extra > 0
            ? "Looking in: \(shown), and \(extra) more."
            : "Looking in: \(shown)."
    }

    private func toggle(_ name: String) {
        if state.simpleCountries.contains(name) {
            state.simpleCountries.remove(name)
        } else {
            state.simpleCountries.insert(name)
        }
    }

    private func pick(_ names: [String]) {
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
        .disabled(!enabled)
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
            StepBadge(number: 2, title: "How hard should it look?")

            Picker("", selection: $state.simpleDepth) {
                ForEach(SimpleDepth.allCases) { depth in
                    Text(depth.title).tag(depth)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(state.simpleDepth.blurb)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tourTarget(.depth)
    }

    // MARK: Step 3 — run

    private var runBar: some View {
        VStack(alignment: .leading, spacing: 9) {
            howHardSection

            StepBadge(number: 3, title: "Run it")

            if state.engine.isRunning {
                runningSummary
            }

            HStack(spacing: 6) {
                Text(routeCountText)
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Text(estimateText)
                    .font(Theme.metric(11))
                    .foregroundStyle(.secondary)
            }

            KeepLogQuestion()

            if state.engine.isRunning {
                Button(role: .destructive) {
                    state.stopSweep()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RouteCapsuleButtonStyle(tint: Theme.color(for: .failed), prominent: true))
            } else {
                let runTint: Color = state.providerManagesSystemTunnel ? Theme.liveTunnel : Theme.directSafe
                Button {
                    if state.providerManagesSystemTunnel && state.activeConnectedVPN != nil {
                        showLiveTunnelWarning = true
                    } else {
                        state.startSweep()
                    }
                } label: {
                    Label(
                        "Find my best route",
                        systemImage: state.providerManagesSystemTunnel ? "bolt.fill" : "checkmark.shield.fill"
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
                Text("\(state.engine.completedCount) of \(state.engine.totalCount) tested")
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                Text(plainPhase(state.engine.phase))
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

    private var routeCountText: String {
        let count = state.targets.count
        return count == 1 ? "1 route to try" : "\(count) routes to try"
    }

    private var estimateText: String {
        let seconds = state.estimatedSeconds
        guard seconds >= 1 else { return "" }
        if seconds < 90 { return "about \(Int(seconds.rounded()))s" }
        let minutes = Int((seconds / 60).rounded())
        return minutes < 60 ? "about \(minutes) min" : "about \(minutes / 60)h \(minutes % 60)m"
    }

    /// What to say under the button: why it is dead, what will happen, or what
    /// to fix afterwards.
    private var idleHint: String {
        if !state.status.installed {
            return "\(state.providerKind.displayName) is not installed on this Mac. "
                + "Install its app first, then come back."
        }
        if !state.status.loggedIn {
            return "You are not signed in to \(state.providerKind.displayName). "
                + "Sign in from its own app, then press Refresh."
        }
        if state.simpleCountries.isEmpty {
            return "Choose at least one country above."
        }
        if state.targets.isEmpty {
            return "This client offers nothing to try with the current settings. "
                + "Press Refresh, or switch to Advanced to see what it reported."
        }
        if !state.providerManagesSystemTunnel {
            return "Checks Surfshark server clusters directly (\(estimateText)) without disconnecting your active VPN."
        }
        if state.estimatedSeconds > 900 {
            return "This is a long sweep and your VPN will reconnect throughout it. "
                + "If you would rather start smaller, pick fewer countries."
        }
        return "Your VPN will connect and disconnect repeatedly for the next "
            + "\(estimateText). That is the sweep working, not a fault."
    }

    private var idleHintIcon: String {
        if !state.status.isDrivable || state.simpleCountries.isEmpty { return "exclamationmark.triangle" }
        return "info.circle"
    }
}

// MARK: - Right side

/// Results for someone who does not want a table. The winner first, in words.
struct SimpleResults: View {
    @EnvironmentObject var state: AppState

    private var engine: SweepEngine { state.engine }

    private var ranked: [SweepResult] {
        engine.results.sorted { $0.score < $1.score }
    }

    private var winner: SweepResult? {
        engine.results.filter { $0.verdict != .failed }.min { $0.score < $1.score }
    }

    var body: some View {
        Group {
            if engine.results.isEmpty {
                if engine.isRunning {
                    sweepInProgress
                } else {
                    beforeYouStart
                }
            } else if let winner {
                withWinner(winner)
            } else {
                allFailed
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Before

    private var beforeYouStart: some View {
        let isSafeDirect = !state.providerManagesSystemTunnel
        let canLaunchDirectly = isSafeDirect || state.activeConnectedVPN == nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    SemanticIconBadge(
                        systemImage: isSafeDirect ? "checkmark.shield.fill" : "bolt.horizontal.fill",
                        tint: isSafeDirect ? Theme.directSafe : Theme.liveTunnel,
                        size: 38
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Find your fastest working route")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                        Text(isSafeDirect
                             ? "Start a 1-click check below or pick countries on the left. Your active VPN stays on."
                             : "Pick a preset below or choose countries on the left, then press Find my best route.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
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
                        state.applyQuickStart(countries: SimplePanel.nearbyCountries)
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
                    }
                }

                Divider().opacity(0.35)

                VStack(alignment: .leading, spacing: 10) {
                    quickFactRow(
                        icon: "sparkles",
                        tint: Theme.accent,
                        title: "Protocol & port matter more than country",
                        detail: "RouteSweep tests Dausos, WireGuard, TCP and UDP to find what actually gets through."
                    )
                    quickFactRow(
                        icon: isSafeDirect ? "checkmark.shield.fill" : "arrow.triangle.2.circlepath",
                        tint: isSafeDirect ? Theme.directSafe : Theme.liveTunnel,
                        title: isSafeDirect ? "Active VPN stays untouched" : "Tests one live tunnel at a time",
                        detail: isSafeDirect
                            ? "Surfshark direct checks probe DNS, TCP 443/1443 and ping in seconds without dropping your VPN."
                            : "Live sweeps connect, measure real page loads, and disconnect cleanly after each route."
                    )
                    quickFactRow(
                        icon: "trophy.fill",
                        tint: Theme.liveTunnel,
                        title: "Only routes that carry real traffic win",
                        detail: "Ranked by speed, latency, and packet loss — pick the green winner in your VPN app."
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
            Text(plainPhase(engine.phase))
                .font(.system(size: 15, weight: .semibold))
            if let target = engine.currentTarget {
                Text(target.displayLabel)
                    .font(Theme.metric(12))
                    .foregroundStyle(.secondary)
            }
            Text("\(engine.completedCount) of \(engine.totalCount) tested")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            ProgressView(
                value: Double(engine.completedCount),
                total: Double(max(engine.totalCount, 1))
            )
            .frame(width: 260)
            Text(state.providerManagesSystemTunnel
                 ? "Leave the app open and let the VPN flicker. Closing it mid-sweep leaves your connection on whichever route it reached last."
                 : "Probing Surfshark server clusters directly. Your current VPN stays connected the whole time.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .padding(30)
    }

    // MARK: Winner

    private func withWinner(_ winner: SweepResult) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                winnerCard(winner)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Everything else it tried")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Best first. Anything marked Failed never came back with usable traffic.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    VStack(spacing: 0) {
                        ForEach(Array(ranked.enumerated()), id: \.element.id) { index, result in
                            resultRow(result, isWinner: result.id == winner.id)
                            if index < ranked.count - 1 { Divider() }
                        }
                    }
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
                    Label("Show me the full numbers", systemImage: "tablecells")
                }
                .controlSize(.small)
                .help("Opens the same run in the advanced view, with every measurement")
            }
            .padding(26)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func winnerCard(_ winner: SweepResult) -> some View {
        let target = winner.target
        let tint = Theme.color(for: winner.verdict)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                if let flag = target.location.flag {
                    Text(flag).font(.system(size: 30))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(target.location.city.isEmpty
                         ? target.location.country : target.location.city)
                        .font(.system(size: 21, weight: .bold))
                    Text(routeWords(target))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                VerdictPill(verdict: winner.verdict)
            }

            Text(plainReason(winner))
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 18) {
                PlainStat(label: "Took to connect", value: seconds(winner.connectSeconds))
                PlainStat(label: "Round trip", value: milliseconds(winner.pingMs))
                PlainStat(label: "Loaded a page", value: seconds(winner.fetchSeconds))
            }

            if let exit = winner.exitCountry, !exit.isEmpty {
                Text("Your traffic left from \(exit)\(winner.exitIP.map { " (\($0))" } ?? "").")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("To use it")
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
                    .foregroundStyle(Theme.color(for: result.verdict).opacity(0.6))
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
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            Text(result.target.routeLabel.uppercased())
                .font(Theme.metric(10))
                .foregroundStyle(.secondary)

            VerdictPill(verdict: result.verdict, compact: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
    }

    // MARK: All failed

    private var allFailed: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.color(for: .poor))
                    Text("Not one route came back")
                        .font(.system(size: 17, weight: .semibold))
                }

                Text("Every route that was tested either refused to connect or connected without "
                     + "carrying anything. That is a real answer, and it usually has one of a few causes.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ExplainRow(
                    number: 1,
                    title: "Try the next depth up",
                    text: "Quick only tries one server per city over TCP 443. Switch to Thorough "
                    + "and it will try every datacenter over UDP as well, which is often the "
                    + "difference.")
                ExplainRow(
                    number: 2,
                    title: "Try a different set of countries",
                    text: "Some countries are blocked from your line at particular hours. "
                    + "Pick a different handful rather than the same ones again.")
                ExplainRow(
                    number: 3,
                    title: "Check the client itself",
                    text: "Open \(state.providerKind.displayName) and connect to anything manually. "
                    + "If that fails too, the problem is upstream of this app.")

                VStack(spacing: 0) {
                    ForEach(Array(ranked.enumerated()), id: \.element.id) { index, result in
                        resultRow(result, isWinner: false)
                        if index < ranked.count - 1 { Divider() }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                )

                Button {
                    state.uiMode = .advanced
                } label: {
                    Label("Show me the full numbers", systemImage: "tablecells")
                }
                .controlSize(.small)
            }
            .padding(26)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Copy helpers

/// The phase in words somebody outside this app would use.
func plainPhase(_ phase: SweepPhase) -> String {
    switch phase {
    case .idle: return "Getting ready"
    case .connecting: return "Connecting to the server"
    case .measuring: return "Checking how well it works"
    case .disconnecting: return "Disconnecting"
    case .cooling: return "Letting the client settle"
    }
}

private func routeWords(_ target: RouteTarget) -> String {
    let base = target.location.country.isEmpty
        ? target.location.node
        : target.location.country
    guard let port = target.port else { return "\(base) · via \(target.proto.uppercased())" }
    return "\(base) · via \(target.proto.uppercased()) on port \(port)"
}

private func plainReason(_ result: SweepResult) -> String {
    guard let ping = result.pingMs else {
        return "It connected, but no measurement came back."
    }
    switch result.verdict {
    case .excellent:
        return "Connected quickly and answers in \(Int(ping.rounded())) ms — about as good as a "
            + "route from here gets."
    case .good:
        return "Connected without fuss and answers in \(Int(ping.rounded())) ms. Comfortable for "
            + "browsing and calls."
    case .usable:
        return "It works, at \(Int(ping.rounded())) ms. Fine for reading and mail, likely rough "
            + "for video calls."
    case .poor:
        return "It connected, but \(Int(ping.rounded())) ms is slow enough to be annoying. "
            + "Worth avoiding if anything else came back."
    case .failed:
        return "Did not come back with usable traffic."
    }
}

private func useInstructions(_ target: RouteTarget) -> String {
    if target.provider == .surfshark {
        let place = target.location.city.isEmpty ? target.location.country : "\(target.location.city), \(target.location.country)"
        return "Open Surfshark, pick \(place), and set Protocol to \(target.proto.uppercased()) in Settings → VPN Settings."
    }
    var line = "In \(target.provider.displayName), connect to “\(target.identifier)”."
    if let port = target.port {
        line += " Then set the protocol to \(target.proto.uppercased()) on port \(port) — "
            + "that combination is the one that tested best, and the client will not pick it for you."
    } else {
        line += " This client has no port setting, so the protocol is the only choice: "
            + "\(target.proto.uppercased())."
    }
    return line
}

private func seconds(_ value: Double?) -> String {
    guard let value else { return "—" }
    return String(format: "%.1f s", value)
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
