import SwiftUI

struct BannerView: View {
    static let size = CGSize(width: 580, height: 84)
    let content: BannerContent
    let l10n: L10n
    let openMap: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let icon = content.icon { Image(icon).resizable().frame(width: 28, height: 28) } else { Image(systemName: content.symbol).font(.system(size: 21, weight: .bold)) }
            }
            .frame(width: 48, height: 48).background(.white.opacity(0.16), in: .rect(cornerRadius: 13)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: content.title).font(.system(size: 18, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(verbatim: content.lines[0]).font(.system(size: 13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                Text(verbatim: content.lines[1]).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                if !content.isCheck { Button(l10n("Map"), action: openMap).buttonStyle(Look(isMain: false)).accessibilityLabel(l10n("Open the map")) }
                Button(l10n("Got it"), action: dismiss).buttonStyle(Look(isMain: true, ink: Color(content.isRed ? Palette.redFill : Palette.bannerUnknown)))
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 18).padding(.trailing, 16)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(content.isRed ? Palette.redFill : Palette.bannerUnknown), in: .rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.22)))
    }

    private struct Look: ButtonStyle {
        let isMain: Bool
        var ink = Color.white
        @State private var isHovered = false
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(isMain ? ink : .white)
                .padding(.horizontal, 15).frame(height: 34)
                .background(.white.opacity(isMain ? (isHovered ? 0.9 : 1) : (isHovered ? 0.26 : 0.18)), in: .capsule)
                .opacity(configuration.isPressed ? 0.8 : 1).contentShape(.capsule).onHover { isHovered = $0 }
        }
    }
}
