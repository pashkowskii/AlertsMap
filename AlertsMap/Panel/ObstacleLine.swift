import AlertsCore
import SwiftUI

/// Something that can keep the app from warning. When all is well there is none, and nothing is shown.
/// A quiet or muted Mac is never one: the volume is the user's choice.
enum Obstacle: Equatable {
    case blocked, notificationsOff, notificationsNotAsked, loginNotApproved

    static func first(problem: FeedProblem?, permission: Notifier.Permission?, needsLoginApproval: Bool) -> Obstacle? {
        if problem == .server(403) { return .blocked }
        switch permission {
        case .denied: return .notificationsOff
        case .notAsked: return .notificationsNotAsked
        case .allowed, nil: return needsLoginApproval ? .loginNotApproved : nil
        }
    }

    func reason(_ l10n: L10n) -> String {
        switch self {
        case .blocked: l10n("alerts.in.ua refuses the connection. Try without a VPN")
        case .notificationsOff: l10n("notifications are off in macOS")
        case .notificationsNotAsked: l10n("notifications are not allowed yet")
        case .loginNotApproved: l10n("the app will not open after a restart")
        }
    }

    func fix(_ l10n: L10n) -> String {
        switch self {
        case .blocked: l10n("Try again")
        case .notificationsNotAsked: l10n("Allow")
        case .notificationsOff, .loginNotApproved: l10n("Open")
        }
    }
}

struct ObstacleLine: View {
    static let height: CGFloat = 52
    let obstacle: Obstacle
    let fix: () -> Void
    @Environment(\.l10n) private var l10n

    var body: some View {
        HStack(spacing: 12) {
            SymbolTile(symbol: "bell.badge.slash.fill")
            Text(verbatim: l10n("May not warn you: \(obstacle.reason(l10n))")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color(Palette.ink))
                .lineLimit(2).minimumScaleFactor(0.9).frame(maxWidth: .infinity, alignment: .leading)
            PanelButton(title: obstacle.fix(l10n), action: fix)
        }
        .padding(.horizontal, 12).frame(height: Self.height)
        .background(Color(Palette.status), in: .rect(cornerRadius: 18))
    }
}
