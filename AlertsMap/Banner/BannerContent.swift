import AlertsCore
import BaseCore
import Foundation

/// The words of the banner. It never names the region: others may see the screen in a call.
struct BannerContent: Equatable {
    var icon: String?
    var symbol = "questionmark"
    var title: String
    var lines: [String]
    var isRed = true
    var isCheck = false
    var spoken: String { ([title] + lines).joined(separator: ". ") }

    init(_ content: BannerWatch.Content, now: Date, l10n: L10n) {
        switch content {
        case .red(let alert):
            icon = alert.state.threat.icon
            title = l10n.headline(alert.state.threat)
            lines = [
                alert.state.since.map { l10n("In your region since \(l10n.start($0, now: now))") } ?? l10n("In your region"),
                alert.state.isLevelStated ? l10n("Go to a shelter now") : l10n("Level not given. Go to a shelter now"),
            ]
        case .unknown:
            title = l10n("Status unknown")
            lines = [l10n("The end of the alert is not confirmed"), l10n("Stay in the shelter until the alert has ended")]
            isRed = false
        }
    }

    /// What the button in the settings shows.
    static func check(_ l10n: L10n) -> BannerContent {
        BannerContent(icon: "alert-unspecified", title: l10n("This is a check, not an alert"), lines: [l10n("A red alert will look like this"), l10n("Above all windows, until you close it")], isCheck: true)
    }

    private init(icon: String?, title: String, lines: [String], isCheck: Bool) {
        (self.icon, self.title, self.lines, self.isCheck) = (icon, title, lines, isCheck)
    }
}
