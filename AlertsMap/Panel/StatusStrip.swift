import AlertsCore
import BaseCore
import SwiftUI

/// The status card in two lines. The first text of `lines` that fits is shown; what to do is in every one of them.
struct StripContent: Equatable {
    var look: StatusContent.Look
    var icon: String?
    var title: String
    var lines: [String]
    var isBold = false
    /// Only when the connection was lost during an alert.
    var instruction: String?
    var spoken: String

    init(_ status: HomeStatus, home: RegionID?, catalog: RegionCatalog, now: Date, l10n: L10n) {
        let full = StatusContent(status, home: home, catalog: catalog, now: now, l10n: l10n)
        let place = full.place
        (look, title, spoken) = (full.look, full.headline, full.spoken)
        /// With the place if there is room, but never without the message.
        func placed(_ message: String) -> [String] { ["\(place). \(message)", message] }

        switch status {
        case .clear(let proof):
            lines = proof.exceptions.isEmpty
                ? ["\(place). \(l10n("Confirmed at \(l10n.time(proof.at))"))", "\(place). \(l10n("At \(l10n.time(proof.at))"))", place]
                : placed(l10n("Except hromadas near the front: \(proof.exceptions.count)"))
        case .alert(let alert):
            let state = alert.state
            icon = state.threat.icon
            let timed = place + (state.since.map { ", \(l10n.duration(now.timeIntervalSince($0)))" } ?? "")
            if state.isPart {
                let level = l10n.level(state.level, isStated: state.isLevelStated)
                lines = ["\(timed). \(level)"] + placed(level)
            } else if state.level == .yellow {
                lines = ["\(timed). \(l10n("Be ready to go to a shelter"))"] + placed(l10n("Be ready to go to a shelter"))
            } else {
                isBold = true
                lines = state.isLevelStated ? ["\(timed). \(l10n("Go to a shelter now"))"] + placed(l10n("Go to a shelter now")) : placed(l10n("Level not given. Go to a shelter now"))
            }
        case .unknown(let reason, let last):
            var message: String
            switch last {
            case .alert(let alert, let at):
                message = l10n.past(alert.state.threat, at: at)
                instruction = l10n("Stay in the shelter until it has ended")
            case .calm(let at): message = l10n("No alert at \(l10n.time(at))")
            case .nothing: message = l10n("No connection to alerts.in.ua")
            }
            switch reason {
            case .loading: message = l10n("Getting data from alerts.in.ua")
            case .tokenRejected: message = l10n("alerts.in.ua rejected the token")
            case .tokenMissing: message = l10n("An alerts.in.ua token is needed")
            case .tokenLocked: message = l10n("No access to the token")
            case .incomplete: message = l10n("Some of the data could not be read")
            case .homeNotSet, .noConnection: break
            }
            lines = reason == .homeNotSet ? [l10n("Choose your region")] : placed(message)
        }
    }
}

/// The state of my region above every page that is not the map. A click opens the map.
struct StatusStrip: View {
    let content: StripContent
    var action: () -> Void
    /// The first run has a button that hides the panel instead.
    var hide: (() -> Void)?
    var setup: SetupModel?
    @Environment(\.l10n) private var l10n

    var body: some View {
        Group {
            if let hide {
                HStack(spacing: 8) { message; if let setup { LanguageButton(model: setup, ink: ink, fill: buttonFill) }; HideButton(ink: ink, fill: buttonFill, action: hide) }.padding(.trailing, 12).modifier(surface)
            } else {
                Button(action: action) {
                    HStack(spacing: 8) {
                        message
                        HStack(spacing: 6) {
                            Image(systemName: "map").font(.system(size: 12, weight: .medium))
                            Text(l10n("Map")).font(.system(size: 13, weight: .semibold))
                        }
                        .padding(.horizontal, 12).frame(height: 30).background(buttonFill, in: .capsule)
                    }
                    .padding(.trailing, 12).modifier(surface)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(content.spoken).accessibilityHint(l10n("Open the map"))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: content.look)
    }

    private var message: some View {
        HStack(spacing: 11) {
            symbol.frame(width: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: content.title).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.85).frame(height: 20)
                HStack(spacing: 6) {
                    HomeDot()
                    ViewThatFits(in: .horizontal) {
                        ForEach(content.lines, id: \.self) { Text(verbatim: $0).lineLimit(1).fixedSize() }
                    }
                }
                .font(.system(size: 12, weight: content.isBold ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(isFilled ? ink : Color(Palette.dim)).frame(height: 16)
                if let instruction = content.instruction { Text(verbatim: instruction).font(.system(size: 12, weight: .semibold)).frame(height: 16) }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 14)
        .accessibilityElement(children: .ignore).accessibilityLabel(content.spoken)
    }

    @ViewBuilder private var symbol: some View {
        switch content.look {
        case .calm:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 23)).symbolRenderingMode(.palette).foregroundStyle(Color(Palette.onOK), Color(Palette.ok))
        case .unknown:
            Image(systemName: "questionmark.circle.fill").font(.system(size: 23)).symbolRenderingMode(.palette).foregroundStyle(Color(Palette.status), Color(Palette.ink))
        default:
            if let icon = content.icon { Image(icon).resizable().frame(width: 26, height: 26) }
        }
    }

    private var surface: some ViewModifier { Surface(height: content.instruction == nil ? 56 : 72, ink: ink, fill: fill, line: line) }

    private struct Surface: ViewModifier {
        let height: CGFloat
        let ink, fill: Color
        let line: Color?
        func body(content: Content) -> some View {
            content.foregroundStyle(ink).frame(height: height).background(fill, in: .rect(cornerRadius: 18))
                .overlay { if let line { RoundedRectangle(cornerRadius: 18).strokeBorder(line, lineWidth: 2) } }
                .contentShape(.rect(cornerRadius: 18))
        }
    }

    private var isFilled: Bool { content.look == .red || content.look == .yellow }
    private var ink: Color { content.look == .red ? .white : content.look == .yellow ? Color(Palette.onAmber) : Color(Palette.ink) }
    private var fill: Color { Color(content.look == .red ? Palette.redFill : content.look == .yellow ? Palette.amberFill : Palette.status) }
    private var buttonFill: Color { content.look == .red ? .black.opacity(0.25) : content.look == .yellow ? .black.opacity(0.13) : Color(Palette.tile) }
    private var line: Color? {
        if case .unknown(let last?) = content.look { Color(last == .red ? Palette.redLine : Palette.amberLine) } else { nil }
    }
}

struct HideButton: View {
    var ink = Color(Palette.ink)
    var fill = Color(Palette.tile)
    let action: () -> Void
    @Environment(\.l10n) private var l10n

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 11.5, weight: .bold)).foregroundStyle(ink)
                .frame(width: 28, height: 28).background(fill, in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).help(l10n("Hide. What you typed will stay")).accessibilityLabel(l10n("Hide. What you typed will stay"))
    }
}
