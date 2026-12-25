import SwiftUI

/// A rounded group of rows on a page.
struct PageGroup<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let title {
                Text(verbatim: title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(Palette.dim)).padding(.leading, 12)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(Palette.group)).clipShape(.rect(cornerRadius: 12))
        }
        .padding(.horizontal, 8)
    }
}

/// A row: what it is about, the words, and something to press.
struct PageRow<Tile: View, Trailing: View>: View {
    let title: String
    var detail: String?
    /// For a problem that needs attention. Red and yellow belong to alerts.
    var isWarning = false
    var isTop = false
    @ViewBuilder var tile: Tile
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: isTop ? .top : .center, spacing: 12) {
            tile
            VStack(alignment: .leading, spacing: isTop ? 2 : 0) {
                Text(verbatim: title).font(.system(size: 13, weight: .medium)).foregroundStyle(Color(Palette.ink)).frame(minHeight: 18)
                if let detail {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if isWarning { Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11)) }
                        Text(verbatim: detail).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 12, weight: isWarning ? .semibold : .regular)).foregroundStyle(Color(isWarning ? Palette.ink : Palette.dim))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 12).padding(.vertical, isTop ? 10 : 7)
        .frame(minHeight: detail == nil ? 42 : 52)
    }
}

extension PageRow where Tile == EmptyView {
    init(title: String, detail: String? = nil, isWarning: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, detail: detail, isWarning: isWarning, tile: { EmptyView() }, trailing: trailing)
    }
}

struct RowLine: View {
    var leading: CGFloat = 52
    var body: some View { Color(Palette.separator).frame(height: 1).padding(.leading, leading).padding(.trailing, 12) }
}

struct SymbolTile: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Color(Palette.ink))
            .frame(width: 28, height: 28).background(Color(Palette.tile), in: .rect(cornerRadius: 8)).accessibilityHidden(true)
    }
}

struct IconTile: View {
    let icon: String
    var ink = Color(Palette.ink)
    var fill = Color(Palette.tile)
    var body: some View {
        Image(icon).resizable().frame(width: 17, height: 17).foregroundStyle(ink)
            .frame(width: 28, height: 28).background(fill, in: .rect(cornerRadius: 8)).accessibilityHidden(true)
    }
}

/// A row that leads to another page.
struct NavigationRow<Tile: View>: View {
    let title, detail: String
    var isWarning = false
    let action: () -> Void
    @ViewBuilder let tile: Tile
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            PageRow(title: title, detail: detail, isWarning: isWarning, tile: { tile }) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(Palette.dim))
            }
            .background(isHovered ? Color(Palette.groupHover) : .clear).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }
        .accessibilityLabel(Text(verbatim: "\(title), \(detail)"))
    }
}

struct SwitchView: View {
    let label: String
    let isOn: Bool
    let set: @MainActor @Sendable (Bool) -> Void
    var body: some View {
        Toggle(label, isOn: Binding(get: { isOn }, set: { set($0) })).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Color(Palette.action))
    }
}

/// The buttons of the panel: blue for the one main action, neutral for the rest.
struct PanelButton: View {
    let title: String
    var symbol: String?
    var isMain = false
    var height: CGFloat = 28
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
                Text(verbatim: title).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, height > 30 ? 18 : 13).frame(height: height)
        }
        .buttonStyle(Look(isMain: isMain))
    }

    private struct Look: ButtonStyle {
        let isMain: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(!isEnabled ? Color(Palette.dim) : isMain ? .white : Color(Palette.ink))
                .background(isMain && isEnabled ? Color(Palette.action) : Color(Palette.tile), in: .capsule)
                .background(isHovered && isEnabled && !isMain ? Color(Palette.tile) : .clear, in: .capsule)
                .opacity(configuration.isPressed ? 0.8 : 1).contentShape(.capsule).onHover { isHovered = $0 }
        }
    }
}

struct PageHeader: View {
    let title: String
    let back: () -> Void
    @Environment(\.l10n) private var l10n
    @AccessibilityFocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 9) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(Palette.ink))
                    .frame(width: 28, height: 28).background(Color(Palette.tile), in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain).help(l10n("Back")).accessibilityLabel(l10n("Back"))
            Text(verbatim: title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(Palette.ink))
                .accessibilityAddTraits(.isHeader).accessibilityFocused($isFocused)
            Spacer()
        }
        .padding(.leading, 9).frame(height: 46)
        .onAppear { isFocused = true }
    }
}

struct SafetyNote: View {
    @Environment(\.l10n) private var l10n
    var body: some View {
        Text(l10n("This app does not replace sirens and official alert warnings."))
            .font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).fixedSize(horizontal: false, vertical: true)
    }
}

struct LinkButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.l10n) private var l10n

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(verbatim: title).fontWeight(.medium)
                Image(systemName: "arrow.up.right").font(.system(size: 8.5, weight: .bold))
            }
            .foregroundStyle(Color(Palette.link)).contentShape(.rect)
        }
        .buttonStyle(.plain).pointerStyle(.link)
        .accessibilityLabel(l10n("\(title), opens in the browser")).accessibilityAddTraits(.isLink)
    }
}
