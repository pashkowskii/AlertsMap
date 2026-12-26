import AlertsCore
import BaseCore
import Foundation

/// The words and the sound of one event. A pure function, tested as text.
struct Announcement: Equatable {
    var title: String
    var body: String
    var sound: Preferences.Sound?
    var isUrgent = false
    /// A newer message about the same thing replaces the older one.
    var topic = "alert"

    /// The button in the settings: the same way as a red alert, but it says what it is.
    static func check(_ l10n: L10n) -> Announcement {
        Announcement(title: l10n("This is a check, not an alert"), body: l10n("Notifications from Alerts Map will look like this."), sound: .red, topic: "check")
    }

    static func travel(to region: Region, from home: Region, _ l10n: L10n) -> Announcement {
        Announcement(title: l10n("You seem to be in \(l10n.title(region))"), body: l10n("Your region is still \(l10n.title(home)). Open the app to change it."), sound: nil, topic: "travel")
    }

    private init(title: String, body: String, sound: Preferences.Sound?, topic: String) {
        (self.title, self.body, self.sound, self.topic) = (title, body, sound, topic)
    }

    init(_ event: HomeEvent, catalog: RegionCatalog, now: Date, l10n: L10n) {
        func place(_ alert: HomeAlert) -> String { l10n.title(catalog[alert.home]) }
        func start(_ alert: HomeAlert) -> String? { alert.state.since.map { l10n.start($0, now: now) } }
        switch event {
        case .redStarted(let alert):
            title = "\(place(alert)): \(l10n.lowercasedFirst(l10n.headline(alert.state.threat)))"
            body = alert.state.isLevelStated ? start(alert).map { l10n("Go to a shelter now. Started at \($0).") } ?? l10n("Go to a shelter now.") : l10n("Level not given. Go to a shelter now.")
            (sound, isUrgent) = (.red, true)
        case .raisedToRed(let alert):
            title = l10n("\(place(alert)): now \(l10n.lowercasedFirst(l10n.headline(alert.state.threat)))")
            body = l10n("Raised to red. Go to a shelter now.")
            (sound, isUrgent) = (.red, true)
        case .yellowStarted(let alert):
            title = "\(place(alert)): \(l10n.lowercasedFirst(l10n.headline(alert.state.threat)))"
            body = start(alert).map { l10n("Yellow level, started at \($0).") } ?? l10n("Yellow level.")
            sound = .yellow
        case .partStarted(let alert):
            title = catalog[alert.home].level == .raion ? l10n("Alert in part of the raion") : l10n("Alert in part of the oblast")
            var parts = ""
            if case .part(let places) = alert.state.coverage { parts = ": \(l10n.parts(places, catalog, limit: 80))" }
            // The level is first, so a long list of places cannot cut it off. Like the sound, it follows the recent alerts.
            let level = l10n.level(alert.state.recentLevel ?? alert.state.level, isStated: alert.state.isLevelStated)
            body = "\(level). \(place(alert)), \(l10n.lowercasedFirst(l10n.prefix(alert.state.threat)))\(parts)."
            sound = .part
        case .ended(let alert):
            title = l10n("\(place(alert)): alert ended")
            body = alert.state.since.map { l10n("It lasted \(l10n.duration(now.timeIntervalSince($0))).") } ?? l10n("The alert is over.")
            sound = .clear
        case .connectionLost:
            title = l10n("Alert status unknown")
            body = l10n("No connection to alerts.in.ua for over 5 min. Follow the sirens.")
            topic = "feed"
        case .tokenRejected:
            title = l10n("Token rejected")
            body = l10n("Change the token to receive alerts again.")
            topic = "feed"
        case .tokenLocked:
            title = l10n("Alert status unknown")
            body = l10n("macOS does not let the app read its token. Open Alerts Map and follow the sirens.")
            topic = "feed"
        }
    }
}
