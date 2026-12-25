import AppKit
import BaseCore
import SwiftUI

/// The search field and the list of regions. The same in the settings and at the first run.
struct RegionSearch: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: SetupModel
    var hoverFill = Color(Palette.group)
    let onPick: (RegionID) -> Void

    var body: some View {
        VStack(spacing: 4) {
            SearchField(text: $model.query, l10n: l10n, onMove: model.moveSelection) { if let selected = model.selected { onPick(selected) } }
                .frame(height: 32).padding(.horizontal, 11)
            if model.results.sections.isEmpty { nothing } else { list }
        }
        .task(id: model.query) {
            guard !model.query.isEmpty, (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            let count = model.results.all.count
            AccessibilityNotification.Announcement(count == 0 ? l10n("Nothing found") : l10n("Found: \(count)")).post()
        }
        .onChange(of: model.selected) { _, new in
            guard let new, !model.results.isList else { return }
            AccessibilityNotification.Announcement(Self.spoken(model.catalog[new], model.catalog, l10n)).post()
        }
    }

    private var list: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.results.sections) { section in
                        Text(verbatim: section.kind.title(l10n)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(Palette.dim))
                            .padding(EdgeInsets(top: 9, leading: 12, bottom: 4, trailing: 12)).accessibilityAddTraits(.isHeader)
                        ForEach(section.regions) { region in
                            RegionRow(
                                region: region, place: Self.place(region, model.catalog, l10n), wanted: model.results.wanted, hoverFill: hoverFill,
                                isCurrent: region.id == model.home, isSelected: region.id == model.selected, showsDot: model.results.isList && region.id == model.home
                            ) { onPick(region.id) }
                                .id(region.id)
                                .accessibilityLabel(Self.spoken(region, model.catalog, l10n) + (region.id == model.home ? ", " + l10n.lowercasedFirst(l10n("Selected now")) : ""))
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 8)
            }
            // A permanent scroll bar would push the rows out of line. The cut row at the end shows that there is more.
            .scrollIndicators(.never)
            .onChange(of: model.selected) { _, new in if let new { reader.scrollTo(new) } }
            .onChange(of: model.query) { _, _ in if let first = model.results.sections.first?.regions.first { reader.scrollTo(first.id, anchor: .bottom) } }
        }
    }

    private var nothing: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(Color(Palette.dim)).padding(.bottom, 6)
            Text(l10n("Nothing found")).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(Palette.ink))
            Text(verbatim: l10n("No matches for “\(String(model.query.prefix(40)))”. Check the spelling or type only the beginning of the name."))
                .font(.system(size: 13)).foregroundStyle(Color(Palette.dim)).multilineTextAlignment(.center).frame(width: 300)
            PanelButton(title: l10n("Show all oblasts")) { model.clearSearch() }.padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 40)
    }

    static func place(_ region: Region, _ catalog: RegionCatalog, _ l10n: L10n) -> String? {
        var outer = catalog.chain(of: region.id).dropFirst().map { l10n.title(catalog[$0]) }
        // Two communities with one name in one district differ by their towns. In English the title already is the town.
        if l10n.names == .ukrainian, region.level == .hromada, !region.town.isEmpty,
           catalog.children(of: region.parent ?? region.id).contains(where: { $0 != region.id && catalog[$0].name == region.name }) { outer.insert(region.town, at: 0) }
        return outer.isEmpty ? nil : outer.joined(separator: ", ")
    }
    static func spoken(_ region: Region, _ catalog: RegionCatalog, _ l10n: L10n) -> String { [l10n.title(region), place(region, catalog, l10n)].compactMap(\.self).joined(separator: ", ") }
}

private struct RegionRow: View {
    @Environment(\.l10n) private var l10n
    let region: Region
    let place: String?
    let wanted: String
    let hoverFill: Color
    let isCurrent, isSelected, showsDot: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if showsDot { HomeDot() }
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.highlighted(l10n.title(region), wanted)).font(.system(size: 13)).frame(height: 18)
                    if let place { Text(verbatim: place).font(.system(size: 12)).foregroundStyle(isSelected ? .white : Color(Palette.dim)).frame(height: 16) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if isSelected { Image(systemName: "return").font(.system(size: 12, weight: .semibold)) } else if isCurrent { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)) }
            }
            .foregroundStyle(isSelected ? .white : Color(Palette.ink))
            .padding(.horizontal, 12).frame(height: place == nil ? 30 : 44)
            .background(isSelected ? Color(Palette.action) : isHovered ? hoverFill : .clear, in: .rect(cornerRadius: 9)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The matching letters in bold.
    static func highlighted(_ title: String, _ wanted: String) -> AttributedString {
        var result = AttributedString(title)
        let name = RegionCatalog.searchable(title)
        guard !wanted.isEmpty, name.count == title.count,
              let found = name.hasPrefix(wanted) ? name.startIndex : name.range(of: " " + wanted).map({ name.index(after: $0.lowerBound) }) else { return result }
        let start = result.index(result.startIndex, offsetByCharacters: name.distance(from: name.startIndex, to: found))
        result[start..<result.index(start, offsetByCharacters: wanted.count)].font = .system(size: 13, weight: .bold)
        return result
    }
}

/// The search field of the system. SwiftUI's own one needs a window toolbar and keeps the arrow keys to itself.
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let l10n: L10n
    let onMove: (Int) -> Void
    let onSubmit: () -> Void

    final class Field: NSSearchField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            Task { window?.makeFirstResponder(self) }
        }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.controlSize = .large
        field.font = .systemFont(ofSize: 13)
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        let prompt = l10n("Oblast, raion or hromada")
        if field.placeholderString != prompt { field.placeholderString = prompt; field.setAccessibilityLabel(l10n("Search for a region")) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField
        init(_ parent: SearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1)
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1)
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit()
            default: return false
            }
            return true
        }
    }
}
