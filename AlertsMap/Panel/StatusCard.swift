import AlertsCore
import SwiftUI

/// The answer to "is there an alert at my place". Always at the same position.
struct StatusCard: View {
    let content: StatusContent
    /// For the narrower column of the large map.
    var isCompact = false
    var openSettings: (() -> Void)?
    @Environment(\.l10n) private var l10n

    static func height(_ content: StatusContent) -> CGFloat { content.instruction != nil && content.detail != nil ? 122 : 104 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                HomeDot()
                Text(verbatim: content.place).fontWeight(.semibold)
                if let meta = content.meta { Text(verbatim: meta).foregroundStyle(ink.opacity(isFilled ? 0.92 : 0.8)) }
            }
            .font(.system(size: 13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
            .frame(height: 18).padding(.trailing, openSettings == nil ? 0 : 32)
            HStack(spacing: 8) {
                symbol
                Text(verbatim: content.headline).font(.system(size: isCompact ? 22 : 26, weight: .bold)).tracking(-0.3).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(height: 31).padding(.top, 5)
            VStack(alignment: .leading, spacing: 0) {
                if let instruction = content.instruction { Text(verbatim: instruction).font(.system(size: 15, weight: .semibold)).frame(height: 20) }
                if let detail = content.detail {
                    Text(verbatim: detail).font(.system(size: 13)).foregroundStyle(isFilled ? ink : Color(Palette.dim)).frame(height: 18)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.85).padding(.top, 3)
            Spacer(minLength: 0)
        }
        .foregroundStyle(ink)
        .padding(EdgeInsets(top: 13, leading: 16, bottom: 0, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height(content))
        .background(fill, in: .rect(cornerRadius: 18))
        .overlay {
            if case .unknown(let last?) = content.look {
                RoundedRectangle(cornerRadius: 18).strokeBorder(Color(last == .red ? Palette.redLine : Palette.amberLine), lineWidth: 2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.spoken)
        .overlay(alignment: .topTrailing) { if let openSettings { settingsButton(openSettings) } }
        .animation(.easeInOut(duration: 0.25), value: content.look)
    }

    @ViewBuilder private var symbol: some View {
        switch content.look {
        case .calm:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 23)).symbolRenderingMode(.palette)
                .foregroundStyle(Color(Palette.onOK), Color(Palette.ok))
        case .unknown where !content.isLoading:
            Image(systemName: "questionmark.circle.fill").font(.system(size: 23)).symbolRenderingMode(.palette)
                .foregroundStyle(Color(Palette.status), Color(Palette.ink))
        default: EmptyView()
        }
    }

    private func settingsButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "gearshape").font(.system(size: 14.5, weight: .medium)).foregroundStyle(ink)
                .frame(width: 28, height: 28)
                .background(isFilled ? AnyShapeStyle(ink.opacity(0.16)) : AnyShapeStyle(Color(Palette.tile)), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .padding(12)
        .help(l10n("Settings"))
        .accessibilityLabel(l10n("Settings"))
    }

    private var isFilled: Bool { content.look == .red || content.look == .yellow }
    private var ink: Color {
        switch content.look { case .red: .white; case .yellow: Color(Palette.onAmber); default: Color(Palette.ink) }
    }
    private var fill: Color {
        switch content.look { case .red: Color(Palette.redFill); case .yellow: Color(Palette.amberFill); default: Color(Palette.status) }
    }
}

/// The mark of my region, the same as on the map.
struct HomeDot: View {
    var size: CGFloat = 12
    var body: some View {
        Circle().fill(Color(Palette.home)).padding(size / 6).frame(width: size, height: size).background(.white, in: .circle)
            .overlay(Circle().stroke(Color(Palette.markerInk).opacity(0.35), lineWidth: 0.75))
            .accessibilityHidden(true)
    }
}
