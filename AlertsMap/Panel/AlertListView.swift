import SwiftUI

struct AlertListView: View {
    static let rowHeight: CGFloat = 46, memberHeight: CGFloat = 32
    let rows: [RowContent]
    let state: PanelState

    static func height(_ rows: [RowContent], expanded: Set<String>) -> CGFloat {
        rows.reduce(0) { $0 + rowHeight + (expanded.contains($1.id) ? CGFloat($1.members.count) * memberHeight : 0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                if row.members.isEmpty {
                    RowView(row: row, isExpanded: nil).modifier(RowHover(id: row.id, state: state))
                } else {
                    let isExpanded = state.expanded.contains(row.id)
                    Button { toggle(row.id) } label: { RowView(row: row, isExpanded: isExpanded) }
                        .buttonStyle(.plain).modifier(RowHover(id: row.id, state: state))
                    if isExpanded {
                        ForEach(row.members) { member in
                            MemberView(row: member).modifier(RowHover(id: "\(row.id)/\(member.id)", state: state))
                        }
                        .transition(.opacity)
                    }
                }
            }
        }
        .padding(.horizontal, 6)
    }

    private func toggle(_ id: String) {
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.22)) {
            if state.expanded.contains(id) { state.expanded.remove(id) } else { state.expanded.insert(id) }
        }
    }
}

private struct RowHover: ViewModifier {
    let id: String
    let state: PanelState

    func body(content: Content) -> some View {
        content
            .background(state.hoveredRow == id ? Color(Palette.tile) : .clear, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
            .onHover { isInside in
                if isInside { state.hoveredRow = id } else if state.hoveredRow == id { state.hoveredRow = nil }
            }
    }
}

private struct RowView: View {
    let row: RowContent
    let isExpanded: Bool?
    @Environment(\.l10n) private var l10n

    var body: some View {
        HStack(spacing: 12) {
            Image(row.icon).resizable().frame(width: 20, height: 20).foregroundStyle(onTile)
                .frame(width: 32, height: 32).background(tile, in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(verbatim: row.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Color(Palette.ink))
                    if row.isHome { HomeDot() }
                }
                .frame(height: 18)
                Text(verbatim: row.subtitle).font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).frame(height: 16)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if let trailing = row.trailing {
                Text(verbatim: trailing).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color(Palette.dim)).lineLimit(1).fixedSize()
            }
            if let isExpanded {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(Palette.dim))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0)).padding(.leading, -4)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: AlertListView.rowHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.title, row.isHome ? l10n("my region") : nil, row.subtitle, row.trailing.map { l10n("lasts \($0)") }].compactMap(\.self).joined(separator: ", "))
        .accessibilityValue(isExpanded.map { $0 ? l10n("Expanded") : l10n("Collapsed") } ?? "")
    }

    private var tile: Color {
        switch row.look { case .red: Color(Palette.redFill); case .amber: Color(Palette.amberFill); case .neutral: Color(Palette.tile) }
    }
    private var onTile: Color {
        switch row.look { case .red: .white; case .amber: Color(Palette.onAmber); case .neutral: Color(Palette.dim) }
    }
}

private struct MemberView: View {
    let row: RowContent

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: row.title).font(.system(size: 13)).foregroundStyle(Color(Palette.ink)).layoutPriority(1)
            if row.isHome { HomeDot() }
            if !row.isWhole {
                Text(verbatim: row.subtitle).font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if let trailing = row.trailing { Text(verbatim: trailing).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color(Palette.dim)).fixedSize() }
        }
        .lineLimit(1)
        .padding(.leading, 54).padding(.trailing, 10)
        .frame(height: AlertListView.memberHeight)
        .accessibilityElement(children: .combine)
    }
}
