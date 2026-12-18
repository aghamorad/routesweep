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

/// One selectable location, with the node count that the current granularity
/// would expand it into.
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

                VStack(alignment: .leading, spacing: 0) {
                    Text(row.representative.city.isEmpty
                         ? row.representative.country
                         : row.representative.city)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                if granularity == .city, row.isMultiNode {
                    Text("\(row.nodeCount)")
                        .font(Theme.metric(10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .help("\(row.nodeCount) datacenters behind this city")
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
            // The node is the actual machine name. Showing the literal word
            // "node" made every datacenter in a city look identical.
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

/// One protocol card: picks it, and lists the ports it supports.
struct ProtocolCard: View {
    let option: ProtocolOption
    let isSelected: Bool
    @Binding var selectedPorts: Set<Int>
    let onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: onToggle) {
                HStack(spacing: 7) {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 12))
                        .foregroundStyle(isSelected ? Theme.accent : Color.secondary.opacity(0.6))
                    Text(option.title)
                        .font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 2)
                    if !option.ports.isEmpty {
                        Text(option.ports.count == 1 ? "1 port" : "\(option.ports.count) ports")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !option.note.isEmpty {
                Text(option.note)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isSelected, !option.ports.isEmpty {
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
                .padding(.top, 1)
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Theme.cardFill(isSelected))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(Theme.cardStroke(isSelected), lineWidth: isSelected ? 0.75 : 0.5)
        )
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
/// record behind? Answering yes writes a markdown file the user can keep.
struct KeepLogQuestion: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: $state.keepLog) {
                Text("Keep a log of what worked?")
                    .font(.system(size: 11, weight: .medium))
            }
            .toggleStyle(.checkbox)
            .help("Writes a markdown file listing the date, the time, and every route tried.")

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
                Text("One section per sweep, added to the same file: the date and time, then "
                     + "every route that carried traffic, by country and protocol, best first.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
