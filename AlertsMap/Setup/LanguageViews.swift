import SwiftUI

/// The languages under their own names.
private struct LanguageChoices: View {
    let model: SetupModel
    var body: some View {
        Picker(model.preferences.l10n("Language"), selection: Binding(get: { model.preferences.language }, set: { model.setLanguage($0) })) {
            Text(verbatim: model.preferences.l10n.name(.system)).tag(AppLanguage.system)
            Divider()
            ForEach([AppLanguage.ukrainian, .english], id: \.self) { Text(verbatim: $0.ownName ?? "").tag($0) }
        }
        .labelsHidden()
    }
}

struct LanguageRow: View {
    let model: SetupModel
    @Environment(\.l10n) private var l10n
    var body: some View {
        PageRow(title: l10n("Language"), tile: { SymbolTile(symbol: "globe") }) {
            LanguageChoices(model: model).pickerStyle(.menu).fixedSize()
        }
    }
}

/// The same choice at the first run, in the header.
struct LanguageButton: View {
    let model: SetupModel
    var ink = Color(Palette.ink)
    var fill = Color(Palette.tile)
    @Environment(\.l10n) private var l10n

    var body: some View {
        Menu { LanguageChoices(model: model).pickerStyle(.inline) } label: {
            Image(systemName: "globe").font(.system(size: 13, weight: .medium)).foregroundStyle(ink)
                .frame(width: 28, height: 28).background(fill, in: .circle).contentShape(.circle)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(l10n("Language")).accessibilityLabel(l10n("Language"))
    }
}
