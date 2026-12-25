import BaseCore
import SwiftUI

struct SettingsPage: View {
    @Environment(\.l10n) private var l10n
    let model: SetupModel
    let go: (PanelPage) -> Void
    let open: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageGroup {
                NavigationRow(title: l10n("My region"), detail: model.home.map { RegionSearch.spoken(model.catalog[$0], model.catalog, l10n) } ?? l10n("Not selected"), isWarning: model.home == nil) {
                    go(.region)
                } tile: { HomeDot(size: 14).frame(width: 28, height: 28).background(Color(Palette.tile), in: .rect(cornerRadius: 8)) }
                RowLine()
                let sound = Self.summary(model.preferences, isAllowed: model.permission == .allowed, l10n)
                NavigationRow(title: l10n("Warnings"), detail: sound.text, isWarning: sound.isWarning) { go(.sound) } tile: { SymbolTile(symbol: "bell.fill") }
                RowLine()
                NavigationRow(title: l10n("alerts.in.ua token"), detail: tokenText, isWarning: [.rejected, .missing, .locked].contains(model.token)) {
                    go(.token)
                } tile: { SymbolTile(symbol: "key.fill") }
            }
            PageGroup {
                PageRow(
                    title: l10n("Show targets on the map"),
                    detail: l10n("Approximate movement of targets. NEPTUN collects the data from Telegram messages. It can be inaccurate, late or missing. This is not an official warning system: rely only on official alert signals."),
                    isTop: true, tile: { IconTile(icon: "strike-drone") }
                ) { SwitchView(label: l10n("Show targets on the map"), isOn: model.preferences.showsTargets, set: model.setShowsTargets).padding(.top, 2) }
                RowLine()
                LanguageRow(model: model)
                RowLine()
                LoginRow(model: model)
            }
            PageGroup(title: l10n("Sources")) {
                VStack(spacing: 4) {
                    HStack {
                        LinkButton(title: "alerts.in.ua") { open(Links.alerts) }
                        Spacer()
                        LinkButton(title: "NEPTUN") { open(Links.neptun) }
                        Spacer()
                        LinkButton(title: "© OpenStreetMap") { open(Links.openStreetMap) }
                    }
                    HStack {
                        LinkButton(title: "Overture, ESA WorldCover") { open(Links.overture) }
                        Spacer()
                        LinkButton(title: l10n("Region borders, CC BY 4.0")) { open(Links.boundaries) }
                    }
                }
                .font(.system(size: 12.5)).padding(.horizontal, 12).padding(.vertical, 7)
            }
            SafetyNote().padding(.horizontal, 20)
        }
        .padding(.bottom, 12)
    }

    private var tokenText: String {
        switch model.token {
        case .valid: l10n("Valid")
        case .rejected: l10n("Rejected: no alerts arrive")
        case .missing: l10n("Not set: no alerts arrive")
        case .locked: l10n("No access: no alerts arrive")
        case .unverified: l10n("Not checked yet")
        }
    }

    /// It must never sound better than it is.
    static func summary(_ preferences: Preferences, isAllowed: Bool, _ l10n: L10n) -> (text: String, isWarning: Bool) {
        let names: [(Preferences.Sound, String)] = [(.red, l10n("red alert")), (.yellow, l10n("yellow alert")), (.part, l10n("part of the region")), (.clear, l10n("end of the alert"))]
        let silent = names.filter { !preferences.plays($0.0) }.map(\.1)
        if !isAllowed, !preferences.showsBanner, silent.count == names.count { return (l10n("Everything is off: the app will not warn you"), true) }
        if !isAllowed { return (l10n("Notifications are off"), false) }
        if silent.count == names.count { return (l10n("All sounds are off"), false) }
        return (silent.isEmpty ? l10n("Everything is on") : l10n("No sound: \(silent.joined(separator: ", "))"), false)
    }
}

struct LoginRow: View {
    @Environment(\.l10n) private var l10n
    let model: SetupModel
    var body: some View {
        PageRow(title: l10n("Open at login"), detail: model.needsLoginApproval ? l10n("Needs permission in System Settings") : nil, tile: { SymbolTile(symbol: "power") }) {
            if model.needsLoginApproval { PanelButton(title: l10n("Open"), action: model.openLoginItems) }
            SwitchView(label: l10n("Open at login"), isOn: model.opensAtLogin, set: model.setOpensAtLogin)
        }
    }
}

struct NotificationRow: View {
    @Environment(\.l10n) private var l10n
    let model: SetupModel
    var body: some View {
        switch model.permission {
        case .allowed:
            PageRow(title: l10n("Notifications on the screen"), detail: l10n("About alerts in your region and their end")) {
                Label(l10n("Allowed"), systemImage: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(Palette.okText))
            }
        case .notAsked:
            PageRow(title: l10n("Notifications on the screen"), detail: l10n("About alerts in your region and their end")) { allow(l10n("Allow")) }
        case .denied:
            PageRow(title: l10n("Notifications are off in macOS"), detail: model.preferences.showsBanner ? l10n("Only a red alert will show on the screen.") : isSilent
                ? l10n("The app will not warn you: turn on notifications or a sound.") : l10n("There will be no message on the screen, only a sound."), isWarning: isSilent && !model.preferences.showsBanner
            ) { allow(l10n("Open Settings")) }
        }
    }
    private var isSilent: Bool { Preferences.Sound.allCases.allSatisfy { !model.preferences.plays($0) } }
    private func allow(_ title: String) -> some View { PanelButton(title: title, isMain: model.permission == .notAsked) { Task { await model.allowNotifications() } } }
}

struct SoundPage: View {
    @Environment(\.l10n) private var l10n
    let model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageGroup(title: l10n("On the screen")) {
                NotificationRow(model: model)
                RowLine(leading: 12)
                PageRow(title: l10n("Banner for a red alert"), detail: l10n("Above all windows, also in full screen. It makes no sound")) {
                    SwitchView(label: l10n("Banner for a red alert"), isOn: model.preferences.showsBanner) { model.preferences.showsBanner = $0 }
                }
                RowLine(leading: 12)
                PageRow(title: l10n("Turn on the display for a red alert")) {
                    SwitchView(label: l10n("Turn on the display for a red alert"), isOn: model.preferences.wakesDisplay) { model.preferences.wakesDisplay = $0 }
                }
            }
            PageGroup(title: l10n("Sound")) {
                row(.red, l10n("Red alert"), l10n("Loud, three times")) { IconTile(icon: "alert-unspecified", ink: .white, fill: Color(Palette.redFill)) }
                RowLine()
                row(.yellow, l10n("Yellow alert"), l10n("One short tone")) { IconTile(icon: "alert-unspecified", ink: Color(Palette.onAmber), fill: Color(Palette.amberFill)) }
                RowLine()
                row(.part, l10n("Alert in part of the region"), l10n("Quiet")) { IconTile(icon: "alert-unspecified") }
                RowLine()
                row(.clear, l10n("End of the alert"), l10n("Short")) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).symbolRenderingMode(.palette).foregroundStyle(Color(Palette.onOK), Color(Palette.ok))
                        .frame(width: 28, height: 28).background(Color(Palette.tile), in: .rect(cornerRadius: 8)).accessibilityHidden(true)
                }
            }
            PageGroup {
                PageRow(title: l10n("Check the warning"), detail: l10n("Shows the banner and a notification, plays the red alert sound as loud as the Mac is now")) {
                    PanelButton(title: l10n("Check"), action: model.checkWarning)
                }
                RowLine(leading: 12)
                PageRow(title: l10n("Keep the Mac awake"), detail: l10n("While it is plugged in and the lid is open. The display still turns off")) {
                    SwitchView(label: l10n("Keep the Mac awake"), isOn: model.preferences.staysAwake, set: model.setStaysAwake)
                }
            }
            Text(verbatim: l10n("The app never changes the volume of your Mac. If the sound is off, it stays silent."))
                .font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20)
            SafetyNote().padding(.horizontal, 20)
        }
    }

    private func row(_ sound: Preferences.Sound, _ title: String, _ detail: String, @ViewBuilder tile: () -> some View) -> some View {
        PageRow(title: title, detail: detail, tile: tile) {
            HStack(spacing: 12) {
                let isPlaying = model.player.preview == sound
                Button { model.player.toggle(sound) } label: {
                    Image(systemName: isPlaying ? "stop.fill" : "play.fill").font(.system(size: 10.5)).foregroundStyle(Color(Palette.ink))
                        .frame(width: 28, height: 28).background(Color(Palette.tile), in: .circle).contentShape(.circle)
                }
                .buttonStyle(.plain).accessibilityLabel(isPlaying ? l10n("Stop") : l10n("Listen: \(l10n.lowercasedFirst(title))"))
                SwitchView(label: l10n("Sound: \(l10n.lowercasedFirst(title))"), isOn: model.preferences.plays(sound)) { model.preferences.set(sound, plays: $0) }
            }
        }
    }
}

struct TokenPage: View {
    @Environment(\.l10n) private var l10n
    let model: SetupModel
    let open: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageGroup {
                switch model.token {
                case .valid:
                    PageRow(title: l10n("Current token"), detail: l10n("Stays until a new one is accepted")) {
                        Label(l10n("Valid"), systemImage: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(Palette.okText))
                    }
                case .rejected: PageRow(title: l10n("alerts.in.ua rejected the token"), detail: l10n("No alerts will arrive until you change it"), isWarning: true) {}
                case .missing: PageRow(title: l10n("No token"), detail: l10n("No alerts arrive without it"), isWarning: true) {}
                case .locked: PageRow(title: l10n("No access to the token"), detail: l10n("Allow it in the window of macOS, or enter the token again"), isWarning: true) {}
                case .unverified: PageRow(title: l10n("Current token"), detail: l10n("Not checked yet: no answer from alerts.in.ua")) {}
                }
            }
            PageGroup(title: l10n("New token")) {
                TokenField(model: model).padding(EdgeInsets(top: 12, leading: 12, bottom: 4, trailing: 12))
                Color(Palette.separator).frame(height: 1)
                TokenLinkRow(open: open)
            }
            Text(l10n("You can switch to the browser or mail: the panel stays open and keeps what you typed."))
                .font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20)
        }
        .onDisappear { model.forgetResult() }
    }
}
