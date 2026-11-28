import AppKit
import SwiftUI

/// Sleek Liquid Glass palette & geometry tokens for RouteSweep 0.2+.
/// Deep obsidian-glass dark ground, alabaster light ground, floating 22pt panels,
/// generous 18pt continuous squircles, and jewel teal-blue accents.
enum Theme {

    static let accent = Color(red: 0.12, green: 0.72, blue: 0.64)
    static let accentDeep = Color(red: 0.16, green: 0.46, blue: 0.86)
    static let accentWarm = Color(red: 0.98, green: 0.63, blue: 0.25)

    static let panelWidth: CGFloat = 348
    static let corner: CGFloat = 18
    static let panelCorner: CGFloat = 22
    static let controlCorner: CGFloat = 12

    static let brandGradient = LinearGradient(
        colors: [accent, accentDeep],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func color(for verdict: RouteVerdict) -> Color {
        switch verdict {
        case .excellent: return Color(red: 0.18, green: 0.80, blue: 0.48)
        case .good: return Color(red: 0.24, green: 0.66, blue: 0.94)
        case .usable: return Color(red: 0.95, green: 0.72, blue: 0.22)
        case .poor: return Color(red: 0.95, green: 0.52, blue: 0.20)
        case .failed: return Color(red: 0.90, green: 0.30, blue: 0.34)
        }
    }

    /// Numbers are compared down a column, so they get fixed-width digits.
    static func metric(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }

    // MARK: - Surfaces

    static func windowGround(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.075, green: 0.080, blue: 0.095).opacity(0.84)
            : Color(red: 0.955, green: 0.962, blue: 0.975).opacity(0.86)
    }

    static func stageSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.115, green: 0.122, blue: 0.142).opacity(0.76)
            : Color.white.opacity(0.74)
    }

    static func cardFill(_ selected: Bool = false) -> Color {
        selected ? accent.opacity(0.16) : Color.primary.opacity(0.045)
    }

    static func cardStroke(_ selected: Bool = false) -> Color {
        selected ? accent.opacity(0.55) : Color.primary.opacity(0.10)
    }
}

// MARK: - Behind-Window Vibrancy (Zero Idle CPU)

struct RouteVibrancyBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
    }
}

// MARK: - macOS 26/27 Liquid Glass Helpers (macOS 13–15 Fallback)

extension View {
    @ViewBuilder
    func routeGlassChrome<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            if let tint {
                self.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: shape
                )
            } else {
                self.glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: shape
                )
            }
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    if let tint {
                        shape.fill(tint.opacity(0.10))
                    }
                }
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
                }
        }
    }
}

struct RouteGlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

struct RouteCapsuleButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    var prominent: Bool = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background {
                if prominent {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.95), tint.opacity(0.78)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                } else {
                    Capsule()
                        .fill(Color.primary.opacity(0.06))
                }
            }
            .routeGlassChrome(
                in: Capsule(),
                tint: prominent ? tint.opacity(0.45) : nil,
                interactive: true
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Small shared pieces

struct VerdictPill: View {
    let verdict: RouteVerdict
    var compact: Bool = false

    var body: some View {
        Text(verdict.title)
            .font(.system(size: compact ? 10 : 11, weight: .semibold))
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 3 : 4)
            .background(
                Capsule().fill(Theme.color(for: verdict).opacity(0.18))
            )
            .overlay(
                Capsule().strokeBorder(Theme.color(for: verdict).opacity(0.45), lineWidth: 0.6)
            )
            .foregroundStyle(Theme.color(for: verdict))
    }
}

struct BrandMark: View {
    var size: CGFloat = 24
    var glyph: String = "point.topleft.down.to.point.bottomright.curvepath"

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
            .fill(Theme.brandGradient)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: glyph)
                    .font(.system(size: size * 0.48, weight: .bold))
                    .foregroundStyle(.white)
            )
            .shadow(color: Theme.accent.opacity(0.32), radius: 6, y: 2)
    }
}

struct Hint: View {
    let text: String
    var icon: String = "info.circle"

    init(_ text: String, icon: String = "info.circle") {
        self.text = text
        self.icon = icon
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.accent)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: AnyView?

    init(_ title: String) {
        self.title = title
        self.trailing = nil
    }

    init<T: View>(_ title: String, @ViewBuilder trailing: () -> T) {
        self.title = title
        self.trailing = AnyView(trailing())
    }

    var body: some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(Theme.brandGradient)
                .frame(width: 3.5, height: 12)
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            trailing
        }
    }
}

struct StatTile: View {
    let label: String
    let value: String
    var tint: Color = .primary
    var caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
            Text(value)
                .font(Theme.metric(18, weight: .semibold))
                .foregroundStyle(tint)
            if let caption {
                Text(caption)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(minWidth: 102, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 0.6)
        )
    }
}
