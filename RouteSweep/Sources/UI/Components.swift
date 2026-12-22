import SwiftUI

struct SearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(Theme.cardFill())
        )
        .overlay(
            Capsule()
                .strokeBorder(Theme.cardStroke(), lineWidth: 0.6)
        )
    }
}

/// One selectable location, with clear datacenter / static-IP / city-count labels.
struct LocationRowView: View {
    let row: LocationRow
    let isSelected: Bool
    let granularity: Granularity
    let onToggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isSelected ? Theme.accent : Color.secondary.opacity(0.6))

                if let flag = row.flag {
                    Text(flag).font(.system(size: 12))
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(row.representative.city.isEmpty
                             ? row.representative.country
                             : row.representative.city)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if granularity == .datacenter && row.representative.isStatic {
                            Text("Static IP")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Theme.violet)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Theme.violet.opacity(0.14)))
                                .fixedSize()
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 2)

                if granularity == .city, row.isMultiNode {
                    let staticCount = row.members.filter(\.isStatic).count
                    Text(staticCount > 0 ? "\(row.nodeCount) (\(staticCount) static)" : "\(row.nodeCount)")
                        .font(Theme.metric(9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .fixedSize()
                        .help("\(row.nodeCount) servers behind \(row.representative.city) — city mode probes the standard cluster")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Theme.accent.opacity(0.14)
                          : (hovering ? Color.primary.opacity(0.055) : Color.clear))
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(granularity == .datacenter && !row.representative.node.isEmpty
              ? "\(row.representative.city) — \(row.representative.node)"
              : "\(row.representative.city), \(row.representative.country)")
        .accessibilityLabel(isSelected ? "Selected: \(row.representative.label)" : row.representative.label)
    }

    private var subtitle: String {
        switch granularity {
        case .datacenter:
            // The node is the actual server hostname or datacenter name.
            return row.representative.node.isEmpty
                ? row.representative.country
                : "\(row.representative.country) · \(row.representative.node)"
        case .city:
            return row.representative.country
        }
    }
}

/// A port the sweep can be pinned to. Selected ports on a protocol that does
/// not offer them are simply never generated.
struct PortChip: View {
    let port: Int
    let isSelected: Bool
    let isCommon: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            Text("\(port)")
                .font(Theme.metric(11, weight: isSelected ? .semibold : .regular))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(isSelected ? Theme.accent.opacity(0.20) : Color.primary.opacity(0.06))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isSelected ? Theme.accent.opacity(0.7) : Color.primary.opacity(0.09),
                            lineWidth: isSelected ? 1 : 0.6
                        )
                )
                .foregroundStyle(isSelected ? Theme.accent : Color.primary.opacity(0.8))
        }
        .buttonStyle(.plain)
        .help(isCommon ? "Port \(port) — available on most protocols" : "Port \(port)")
    }
}

/// One protocol card: shows transport, availability honesty badge, description, and ports.
struct ProtocolCard: View {
    let option: ProtocolOption
    let isSelected: Bool
    @Binding var selectedPorts: Set<Int>
    let onToggle: () -> Void

    private var isTestable: Bool { option.availability.isTestable }

    private var badgeTint: Color {
        switch option.availability {
        case .directReachable: return Theme.directSafe
        case .liveTunnel: return Theme.liveTunnel
        case .requiresTunnel, .unavailable: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                guard isTestable else { return }
                onToggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: !isTestable ? "slash.circle" : (isSelected ? "checkmark.square.fill" : "square"))
                        .font(.system(size: 12))
                        .foregroundStyle(!isTestable ? Color.secondary.opacity(0.45) : (isSelected ? Theme.accent : Color.secondary.opacity(0.6)))
                    Text(option.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isTestable ? Color.primary : Color.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(option.availability.badgeLabel)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(badgeTint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(badgeTint.opacity(0.14)))
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isTestable)

            if !option.note.isEmpty {
                Text(option.note)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isTestable, isSelected, !option.ports.isEmpty {
                FlowRow(spacing: 4) {
                    ForEach(option.ports, id: \.self) { port in
                        PortChip(
                            port: port,
                            isSelected: selectedPorts.contains(port),
                            isCommon: option.ports.count >= 5,
                            onToggle: { toggle(port) }
                        )
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                .fill(isTestable ? Theme.cardFill(isSelected) : Color.primary.opacity(0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                .strokeBorder(isTestable ? Theme.cardStroke(isSelected) : Color.primary.opacity(0.06), lineWidth: isSelected && isTestable ? 0.75 : 0.5)
        )
        .opacity(isTestable ? 1.0 : 0.72)
    }

    private func toggle(_ port: Int) {
        if selectedPorts.contains(port) {
            selectedPorts.remove(port)
        } else {
            selectedPorts.insert(port)
        }
    }
}

/// Wraps chips onto as many lines as they need. SwiftUI has no flow layout
/// before macOS 14, and this app targets 13.
struct FlowRow: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + lineHeight)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

/// The question the app asks before a sweep: should this one leave a written
/// record behind? Answering yes appends to a markdown file the user can keep.
struct KeepLogQuestion: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $state.keepLog) {
                Text("Keep a log of results")
                    .font(.system(size: 11, weight: .medium))
            }
            .toggleStyle(.checkbox)
            .help("Appends a dated Markdown summary to \(AppPaths.logDirectoryDisplayPath)/route-log.md.")

            if state.keepLog {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.accent)
                    Text(AppPaths.logDirectoryDisplayPath + "/route-log.md")
                        .font(Theme.metric(10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 2)
                    Button("Show folder") { state.openLogFolder() }
                        .buttonStyle(.link)
                        .font(.system(size: 10))
                }
            }
        }
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 9) {
            BrandMark(size: 40, glyph: icon)
                .opacity(0.9)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}
