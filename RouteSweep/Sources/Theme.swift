import SwiftUI

/// One palette for the whole app. The window is mostly neutral on purpose —
/// colour is spent where it carries meaning: the brand mark, the run button,
/// and the verdict of a measured route.
enum Theme {

    static let accent = Color(red: 0.15, green: 0.68, blue: 0.60)
    static let accentDeep = Color(red: 0.17, green: 0.44, blue: 0.82)
    static let accentWarm = Color(red: 0.98, green: 0.63, blue: 0.25)

    static let panelWidth: CGFloat = 340
    static let corner: CGFloat = 10

    /// The two-colour identity used by the brand mark, section ticks and the
    /// primary action, so the app looks like one thing rather than a set of
    /// grey boxes that happen to share a window.
    static let brandGradient = LinearGradient(
        colors: [accent, accentDeep],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func color(for verdict: RouteVerdict) -> Color {
        switch verdict {
        case .excellent: return Color(red: 0.20, green: 0.76, blue: 0.45)
        case .good: return Color(red: 0.24, green: 0.63, blue: 0.90)
        case .usable: return Color(red: 0.94, green: 0.71, blue: 0.22)
        case .poor: return Color(red: 0.95, green: 0.52, blue: 0.20)
        case .failed: return Color(red: 0.84, green: 0.30, blue: 0.32)
        }
    }

    /// Numbers are compared down a column, so they get fixed-width digits.
    static func metric(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }

    // MARK: - Surfaces

    /// A faint wash of the brand colours over the system background, so the
    /// window reads as this app instead of as a stock panel.
    static var canvas: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            brandGradient.opacity(0.07)
        }
    }

    static func cardFill(_ selected: Bool = false) -> Color {
        selected ? accent.opacity(0.13) : Color.primary.opacity(0.05)
    }

    static func cardStroke(_ selected: Bool = false) -> Color {
        selected ? accent.opacity(0.45) : Color.primary.opacity(0.09)
    }
}

// MARK: - Small shared pieces

struct VerdictPill: View {
    let verdict: RouteVerdict
    var compact: Bool = false

    var body: some View {
        Text(verdict.title)
            .font(.system(size: compact ? 10 : 11, weight: .semibold))
            .padding(.horizontal, compact ? 6 : 8)
            .padding(.vertical, compact ? 2 : 3)
            .background(
                Capsule().fill(Theme.color(for: verdict).opacity(0.18))
            )
            .overlay(
                Capsule().strokeBorder(Theme.color(for: verdict).opacity(0.45), lineWidth: 0.5)
            )
            .foregroundStyle(Theme.color(for: verdict))
    }
}

/// The app's own mark. Used at the top of the window and nowhere else, so it
/// stays an identity rather than decoration.
struct BrandMark: View {
    var size: CGFloat = 24
    var glyph: String = "point.topleft.down.to.point.bottomright.curvepath"

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(Theme.brandGradient)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: glyph)
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.white)
            )
            .shadow(color: Theme.accent.opacity(0.35), radius: 5, y: 1)
    }
}

/// One line of explanation under a control. The app is expected to tell the
/// user how to go about it, not to leave the method to be inferred.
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
                .font(.system(size: 10))
                .foregroundStyle(Theme.accent)
                .padding(.top, 0.5)
            Text(text)
                .font(.system(size: 10.5))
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
                .frame(width: 3, height: 11)
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            trailing
        }
    }
}

/// A labelled number, used in the summary strip above the results table.
struct StatTile: View {
    let label: String
    let value: String
    var tint: Color = .primary
    var caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
            Text(value)
                .font(Theme.metric(17, weight: .semibold))
                .foregroundStyle(tint)
            if let caption {
                Text(caption)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(minWidth: 92, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tint.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 0.5)
        )
    }
}
