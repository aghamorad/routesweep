import SwiftUI

enum Theme {

    static let accent = Color(red: 0.16, green: 0.62, blue: 0.55)
    static let panelWidth: CGFloat = 330
    static let corner: CGFloat = 10

    static func color(for verdict: RouteVerdict) -> Color {
        switch verdict {
        case .excellent: return Color(red: 0.18, green: 0.72, blue: 0.42)
        case .good: return Color(red: 0.22, green: 0.60, blue: 0.85)
        case .usable: return Color(red: 0.90, green: 0.68, blue: 0.20)
        case .poor: return Color(red: 0.92, green: 0.48, blue: 0.18)
        case .failed: return Color(red: 0.80, green: 0.26, blue: 0.26)
        }
    }

    /// Numbers are compared down a column, so they get fixed-width digits.
    static func metric(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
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
                Capsule().fill(Theme.color(for: verdict).opacity(0.16))
            )
            .overlay(
                Capsule().strokeBorder(Theme.color(for: verdict).opacity(0.45), lineWidth: 0.5)
            )
            .foregroundStyle(Theme.color(for: verdict))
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
            }
        }
        .frame(minWidth: 68, alignment: .leading)
    }
}
