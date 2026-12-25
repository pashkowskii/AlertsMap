import BaseCore
import SwiftUI

/// The first run. One step is open at a time, so nothing jumps while typing.
struct SetupPage: View {
    @Environment(\.l10n) private var l10n
    let model: SetupModel
    let menuIcon: NSImage
    let open: (URL) -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                region
                token
                notifications
                if model.isReady, model.step != .region, model.step != .token { switches }
                if model.step == .token { hint }
                if model.step != .region { Spacer(minLength: 0) }
            }
            .padding(.vertical, 8)
            .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.22), value: model.step)
            Color(Palette.separator).frame(height: 1)
            HStack(spacing: 16) {
                SafetyNote().frame(maxWidth: .infinity, alignment: .leading)
                PanelButton(title: l10n("Start"), isMain: true, height: 34, action: model.finish).disabled(!model.isReady)
                    .help(model.isReady ? "" : l10n("First choose a region and check the token"))
                    .accessibilityHint(model.isReady ? "" : l10n("First choose a region and check the token"))
            }
            .padding(.horizontal, 16).frame(height: 58)
        }
    }

    private var region: some View {
        PageGroup {
            if model.step == .region {
                HStack(spacing: 0) {
                    StepHead(number: 1, title: l10n("Your region"), detail: l10n("The app will warn you about alerts here"))
                    if model.location == .none { PanelButton(title: l10n("Find"), symbol: "location.fill") { Task { await model.findLocation() } }.padding(.trailing, 12).accessibilityLabel(l10n("Find my region by location")) }
                }
                if model.location != .none { LocationCard(model: model, onPick: model.choose).padding(.bottom, 8) }
                RegionSearch(model: model, hoverFill: Color(Palette.groupHover), onPick: model.choose).padding(.bottom, 4)
            } else if let home = model.home {
                StepDone(title: l10n.title(model.catalog[home]), detail: RegionSearch.place(model.catalog[home], model.catalog, l10n)) { model.openedStep = .region }
            } else {
                StepWaiting(number: 1, title: l10n("Your region")) { model.openedStep = .region }
            }
        }
    }

    private var token: some View {
        PageGroup {
            if model.step == .token {
                StepHead(number: 2, title: l10n("alerts.in.ua token"), detail: l10n("The key the app gets official alerts with"))
                TokenField(model: model).padding(EdgeInsets(top: 6, leading: 12, bottom: 4, trailing: 12))
                Color(Palette.separator).frame(height: 1)
                TokenLinkRow(open: open)
            } else if model.token == .valid {
                StepDone(title: l10n("alerts.in.ua token"), detail: l10n("Valid, kept only in the Keychain")) { model.openedStep = .token }
            } else {
                StepWaiting(number: 2, title: l10n("alerts.in.ua token")) { model.openedStep = .token }
            }
        }
    }

    @ViewBuilder private var notifications: some View {
        PageGroup {
            switch model.permission {
            case .notAsked:
                if model.step == .notifications {
                    HStack(spacing: 0) {
                        StepHead(number: 3, title: l10n("Notifications"), detail: l10n("Messages on the screen about alerts and their end"))
                        PanelButton(title: l10n("Allow"), isMain: true) { Task { await model.allowNotifications() } }.padding(.trailing, 12)
                    }
                    Text(l10n("macOS will ask in the top right corner, and the panel will hide for that time. You can also allow it later in the settings."))
                        .font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(EdgeInsets(top: 0, leading: 48, bottom: 10, trailing: 12))
                } else {
                    StepWaiting(number: 3, title: l10n("Notifications")) { model.openedStep = .notifications }
                }
            case .allowed: PageRow(title: l10n("Notifications"), detail: l10n("Allowed"), tile: { StepTick() }) {}
            case .denied: NotificationRow(model: model)
            }
            if model.step != .region, model.step != .token {
                RowLine(leading: 48)
                PageRow(title: l10n("The loud sound of a red alert"), detail: l10n("Check that you can hear it well"), tile: { Color.clear.frame(width: 24, height: 24) }) {
                    let isPlaying = model.player.preview == .red
                    PanelButton(title: isPlaying ? l10n("Stop") : l10n("Listen"), symbol: isPlaying ? "stop.fill" : "play.fill") { model.player.toggle(.red) }
                }
            }
        }
    }

    private var switches: some View {
        PageGroup {
            PageRow(title: l10n("Show targets on the map"), detail: l10n("Approximate, data from NEPTUN. They do not affect the alert status"), tile: { IconTile(icon: "strike-drone") }) {
                SwitchView(label: l10n("Show targets on the map"), isOn: model.preferences.showsTargets, set: model.setShowsTargets)
            }
            RowLine()
            LoginRow(model: model)
        }
    }

    private var hint: some View {
        HStack(spacing: 11) {
            Image(nsImage: menuIcon).foregroundStyle(Color(Palette.ink)).accessibilityHidden(true)
            Text(l10n("You can switch to the browser or mail. If you hide the panel, click this icon at the top of the screen: what you typed will stay."))
                .font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 2)
    }
}

/// The head of the panel until there is a state to show.
struct SetupHeader: View {
    @Environment(\.l10n) private var l10n
    let model: SetupModel
    let hide: () -> Void
    var body: some View {
        HStack(spacing: 11) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(l10n("Alerts Map")).font(.system(size: 16, weight: .bold)).foregroundStyle(Color(Palette.ink)).frame(height: 20).accessibilityAddTraits(.isHeader)
                Text(l10n("Alerts in your region and across Ukraine")).font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).frame(height: 16)
            }
            Spacer(minLength: 0)
            LanguageButton(model: model)
            HideButton(action: hide)
        }
        .padding(.leading, 8).padding(.trailing, 12).frame(height: 56).background(Color(Palette.status), in: .rect(cornerRadius: 18))
    }
}

private struct StepTick: View {
    @Environment(\.l10n) private var l10n
    var body: some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 21)).symbolRenderingMode(.palette)
            .foregroundStyle(Color(Palette.onOK), Color(Palette.ok)).frame(width: 24, height: 24).accessibilityLabel(l10n("Done"))
    }
}

private struct StepHead: View {
    let number: Int
    let title, detail: String
    var body: some View {
        PageRow(title: title, detail: detail, tile: {
            Text(verbatim: String(number)).font(.system(size: 12, weight: .bold)).foregroundStyle(Color(Palette.card))
                .frame(width: 24, height: 24).background(Color(Palette.ink), in: .circle)
        }) {}
            .padding(.top, 2)
    }
}

private struct StepWaiting: View {
    let number: Int
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(verbatim: String(number)).font(.system(size: 12, weight: .bold))
                    .frame(width: 24, height: 24).overlay(Circle().strokeBorder(Color(Palette.dim), lineWidth: 1.5))
                Text(verbatim: title).font(.system(size: 13, weight: .semibold))
                Spacer()
            }
            .foregroundStyle(Color(Palette.dim)).padding(.horizontal, 12).frame(height: 46).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct StepDone: View {
    @Environment(\.l10n) private var l10n
    let title: String
    let detail: String?
    let change: () -> Void
    var body: some View {
        PageRow(title: title, detail: detail, tile: { StepTick() }) { PanelButton(title: l10n("Change"), action: change) }.frame(minHeight: 54)
    }
}
