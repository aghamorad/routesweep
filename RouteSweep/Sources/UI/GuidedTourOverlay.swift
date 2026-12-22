import SwiftUI

enum TourTargetID: String, CaseIterable, Hashable {
    case clients
    case countries
    case depth
    case run
    case mode
}

struct TourTargetPreferenceKey: PreferenceKey {
    static var defaultValue: [TourTargetID: Anchor<CGRect>] = [:]
    static func reduce(value: inout [TourTargetID: Anchor<CGRect>], nextValue: () -> [TourTargetID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func tourTarget(_ id: TourTargetID) -> some View {
        anchorPreference(key: TourTargetPreferenceKey.self, value: .bounds) { [id: $0] }
    }
}

struct GuidedTourStep {
    let target: TourTargetID
    let title: String
    let body: String

    static let all: [GuidedTourStep] = [
        GuidedTourStep(
            target: .clients,
            title: "1. Pick your VPN app",
            body: "Choose Surfshark, Windscribe, or ExpressVPN right here. Surfshark checks servers directly without disconnecting your active VPN."
        ),
        GuidedTourStep(
            target: .countries,
            title: "2. Pick 2 or 3 countries",
            body: "Tap Nearby for fast neighboring countries, Europe & US for major hubs, or tap any country pills you want to test."
        ),
        GuidedTourStep(
            target: .depth,
            title: "3. Choose how deep to look",
            body: "Quick checks one server per city in seconds. Thorough checks every datacenter. Careful adds full protocol/port checks and page fetches on live tunnels."
        ),
        GuidedTourStep(
            target: .run,
            title: "4. Start your check",
            body: "Press the start button below and let RouteSweep test every picked route for you. Live tunnel checks always ask first, and you can press Stop anytime."
        ),
        GuidedTourStep(
            target: .mode,
            title: "5. Simple answer or full numbers",
            body: "Your winning route appears right below with plain setup steps. Switch to Advanced anytime for full tables, custom ports, and CSV export."
        ),
    ]
}

struct GuidedTourOverlay: View {
    let anchors: [TourTargetID: Anchor<CGRect>]
    @Binding var stepIndex: Int?
    let onFinish: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let idx = stepIndex, GuidedTourStep.all.indices.contains(idx) {
            let step = GuidedTourStep.all[idx]
            GeometryReader { geo in
                let rawRect: CGRect = anchors[step.target].map { geo[$0] } ?? CGRect(x: 40, y: 120, width: 320, height: 80)
                let spot = rawRect.insetBy(dx: -8, dy: -8)
                let placement = computePlacement(spot: spot, bounds: geo.size)

                ZStack(alignment: .topLeading) {
                    // Dimmed scrim with live spotlight cutout
                    SpotlightCutoutShape(cutout: spot, radius: 18)
                        .fill(Color.black.opacity(0.64), style: FillStyle(eoFill: true))
                        .ignoresSafeArea()
                        .onTapGesture {
                            advance(from: idx)
                        }

                    // Glowing jewel-teal spotlight ring
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 2.5)
                        .shadow(color: Theme.accent.opacity(0.55), radius: 14)
                        .frame(width: spot.width, height: spot.height)
                        .position(x: spot.midX, y: spot.midY)
                        .allowsHitTesting(false)

                    // Curved dashed SVG-style arrow from speech bubble to target
                    CurvedArrowView(
                        start: placement.arrowStart,
                        control: placement.arrowControl,
                        end: placement.arrowEnd
                    )
                    .allowsHitTesting(false)

                    // Frosted Liquid Glass Speech-Bubble Callout
                    speechBubble(step: step, index: idx)
                        .frame(width: placement.bubbleSize.width)
                        .position(x: placement.bubbleOrigin.x + placement.bubbleSize.width / 2,
                                  y: placement.bubbleOrigin.y + placement.bubbleSize.height / 2)
                }
            }
            .transition(.opacity)
        }
    }

    private func speechBubble(step: GuidedTourStep, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                GuideBotBadge()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Step \(index + 1) of \(GuidedTourStep.all.count)")
                        .font(Theme.metric(11, weight: .bold))
                        .foregroundStyle(Theme.accent)
                    Text(step.title)
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                }
                Spacer(minLength: 0)
            }

            Text(step.body)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(0..<GuidedTourStep.all.count, id: \.self) { i in
                        Capsule()
                            .fill(i == index ? Theme.accent : Color.primary.opacity(0.18))
                            .frame(width: i == index ? 16 : 6, height: 6)
                    }
                }
                Spacer(minLength: 4)
                Button("Skip") {
                    stepIndex = nil
                    onFinish()
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)

                if index > 0 {
                    Button("Back") {
                        withAnimation(.easeOut(duration: 0.18)) {
                            stepIndex = index - 1
                        }
                    }
                    .buttonStyle(RouteCapsuleButtonStyle(tint: Theme.accent, prominent: false))
                }

                Button(index == GuidedTourStep.all.count - 1 ? "Got it!" : "Next") {
                    advance(from: index)
                }
                .buttonStyle(RouteCapsuleButtonStyle(tint: Theme.accent, prominent: true))
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(colorScheme == .dark
                      ? Color(red: 0.095, green: 0.11, blue: 0.15).opacity(0.96)
                      : Color.white.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.accent.opacity(0.65), lineWidth: 1.4)
        )
        .shadow(color: Color.black.opacity(0.38), radius: 28, y: 12)
    }

    private func advance(from idx: Int) {
        if idx + 1 >= GuidedTourStep.all.count {
            withAnimation(.easeOut(duration: 0.18)) {
                stepIndex = nil
            }
            onFinish()
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                stepIndex = idx + 1
            }
        }
    }

    private struct BubblePlacement {
        let bubbleOrigin: CGPoint
        let bubbleSize: CGSize
        let arrowStart: CGPoint
        let arrowControl: CGPoint
        let arrowEnd: CGPoint
    }

    private func computePlacement(spot: CGRect, bounds: CGSize) -> BubblePlacement {
        let bw: CGFloat = 344
        let bh: CGFloat = 196
        let gap: CGFloat = 46

        if spot.maxX + gap + bw < bounds.width - 18 {
            let bx = spot.maxX + gap
            let by = max(18, min(bounds.height - bh - 18, spot.midY - bh / 2))
            let start = CGPoint(x: bx - 4, y: by + min(bh - 34, max(34, spot.midY - by)))
            let end = CGPoint(x: spot.maxX + 6, y: spot.midY)
            let ctrl = CGPoint(x: (start.x + end.x) / 2, y: min(start.y, end.y) - 24)
            return BubblePlacement(bubbleOrigin: CGPoint(x: bx, y: by), bubbleSize: CGSize(width: bw, height: bh),
                                   arrowStart: start, arrowControl: ctrl, arrowEnd: end)
        } else if spot.maxY + gap + bh < bounds.height - 18 {
            let bx = max(18, min(bounds.width - bw - 18, spot.maxX - bw))
            let by = spot.maxY + gap
            let start = CGPoint(x: bx + bw * 0.68, y: by - 4)
            let end = CGPoint(x: spot.midX, y: spot.maxY + 6)
            let ctrl = CGPoint(x: max(start.x, end.x) + 22, y: (start.y + end.y) / 2)
            return BubblePlacement(bubbleOrigin: CGPoint(x: bx, y: by), bubbleSize: CGSize(width: bw, height: bh),
                                   arrowStart: start, arrowControl: ctrl, arrowEnd: end)
        } else {
            let bx = max(18, min(bounds.width - bw - 18, spot.minX))
            let by = max(18, spot.minY - bh - gap)
            let start = CGPoint(x: bx + bw * 0.45, y: by + bh + 4)
            let end = CGPoint(x: spot.midX, y: spot.minY - 6)
            let ctrl = CGPoint(x: start.x - 22, y: (start.y + end.y) / 2)
            return BubblePlacement(bubbleOrigin: CGPoint(x: bx, y: by), bubbleSize: CGSize(width: bw, height: bh),
                                   arrowStart: start, arrowControl: ctrl, arrowEnd: end)
        }
    }
}

private struct SpotlightCutoutShape: Shape {
    let cutout: CGRect
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRoundedRect(in: cutout, cornerSize: CGSize(width: radius, height: radius))
        return path
    }
}

private struct CurvedArrowView: View {
    let start: CGPoint
    let control: CGPoint
    let end: CGPoint

    var body: some View {
        Canvas { ctx, _ in
            var line = Path()
            line.move(to: start)
            line.addQuadCurve(to: end, control: control)
            ctx.stroke(
                line,
                with: .color(Theme.accent),
                style: StrokeStyle(lineWidth: 2.8, lineCap: .round, dash: [7, 5])
            )

            // Tangent at end of quadratic bezier is (end - control)
            let dx = end.x - control.x
            let dy = end.y - control.y
            let angle = atan2(dy, dx)
            let headLen: CGFloat = 11
            let spread: CGFloat = 0.48

            var head = Path()
            head.move(to: end)
            head.addLine(to: CGPoint(
                x: end.x - headLen * cos(angle - spread),
                y: end.y - headLen * sin(angle - spread)
            ))
            head.addLine(to: CGPoint(
                x: end.x - headLen * cos(angle + spread),
                y: end.y - headLen * sin(angle + spread)
            ))
            head.closeSubpath()
            ctx.fill(head, with: .color(Theme.accent))
        }
    }
}

private struct GuideBotBadge: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Theme.brandGradient)
            .frame(width: 36, height: 36)
            .overlay {
                Canvas { ctx, size in
                    let w = size.width
                    let h = size.height
                    let stroke = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)

                    var antenna = Path()
                    antenna.move(to: CGPoint(x: w * 0.5, y: h * 0.22))
                    antenna.addLine(to: CGPoint(x: w * 0.5, y: h * 0.31))
                    ctx.stroke(antenna, with: .color(.white), style: stroke)
                    ctx.fill(Path(ellipseIn: CGRect(x: w * 0.45, y: h * 0.14, width: w * 0.10, height: w * 0.10)), with: .color(.white))

                    let headRect = CGRect(x: w * 0.22, y: h * 0.32, width: w * 0.56, height: h * 0.44)
                    ctx.stroke(Path(roundedRect: headRect, cornerRadius: 5), with: .color(.white), style: stroke)

                    ctx.fill(Path(ellipseIn: CGRect(x: w * 0.35, y: h * 0.46, width: w * 0.09, height: w * 0.09)), with: .color(.white))
                    ctx.fill(Path(ellipseIn: CGRect(x: w * 0.56, y: h * 0.46, width: w * 0.09, height: w * 0.09)), with: .color(.white))

                    var smile = Path()
                    smile.move(to: CGPoint(x: w * 0.39, y: h * 0.62))
                    smile.addQuadCurve(to: CGPoint(x: w * 0.61, y: h * 0.62), control: CGPoint(x: w * 0.5, y: h * 0.68))
                    ctx.stroke(smile, with: .color(.white), style: stroke)
                }
            }
            .shadow(color: Theme.accent.opacity(0.35), radius: 6, y: 2)
    }
}
