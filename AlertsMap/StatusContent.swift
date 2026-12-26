import AlertsCore
import BaseCore
import Foundation

/// What the status card and the menu bar say. A pure function of the state, so it can be tested as text.
struct StatusContent: Equatable {
    enum Look: Equatable { case calm, yellow, red, unknown(last: AlertLevel?) }
    var look: Look
    var place: String
    var meta: String?
    var headline: String
    /// Bold: what to do, or the most important detail.
    var instruction: String?
    var detail: String?
    var isLoading = false

    init(_ status: HomeStatus, home: RegionID?, catalog: RegionCatalog, now: Date, l10n: L10n) {
        place = home.map { l10n.title(catalog[$0]) } ?? l10n("Region not selected")
        switch status {
        case .clear(let proof):
            look = .calm
            headline = l10n("No alert")
            detail = proof.exceptions.isEmpty
                ? l10n("Confirmed at \(l10n.time(proof.at))")
                : l10n("Except hromadas near the front: \(proof.exceptions.count). Confirmed at \(l10n.time(proof.at))")
        case .alert(let alert):
            let state = alert.state
            look = state.level == .red ? .red : .yellow
            meta = state.since.map { l10n("\(l10n.duration(now.timeIntervalSince($0))), since \(l10n.start($0, now: now))") }
            if case .part(let places) = state.coverage {
                headline = switch home.map({ catalog[$0].level }) {
                case .raion: l10n("Alert in part of the raion")
                default: l10n("Alert in part of the oblast")
                }
                instruction = l10n.level(state.level, isStated: state.isLevelStated)
                detail = "\(l10n.prefix(state.threat)): \(l10n.parts(places, catalog))"
            } else {
                headline = l10n.headline(state.threat)
                if state.level == .yellow {
                    detail = l10n("Be ready to go to a shelter")
                } else {
                    instruction = state.isLevelStated ? l10n("Go to a shelter now") : l10n("Level not given. Go to a shelter now")
                }
            }
        case .unknown(let reason, let last):
            headline = l10n("Status unknown")
            switch last {
            case .alert(let alert, let at):
                look = .unknown(last: alert.state.level)
                instruction = l10n.past(alert.state.threat, at: at)
                detail = l10n("Stay in the shelter until the alert has ended")
                meta = l10n("no data for \(l10n.duration(now.timeIntervalSince(at)))")
            case .calm(let at):
                look = .unknown(last: nil)
                instruction = l10n("No alert at \(l10n.time(at))")
                detail = l10n("Follow sirens and official warnings")
                meta = l10n("no data for \(l10n.duration(now.timeIntervalSince(at)))")
            case .nothing:
                look = .unknown(last: nil)
                detail = l10n("Follow sirens and official warnings")
            }
            switch reason {
            case .loading:
                isLoading = true
                headline = l10n("Loading…")
                detail = l10n("Getting data from alerts.in.ua")
            case .noConnection where last == .nothing:
                instruction = l10n("No connection to alerts.in.ua")
            case .tokenRejected:
                if last == .nothing { instruction = l10n("alerts.in.ua rejected the token") } else { meta = l10n("token rejected") }
                if last == .nothing { detail = l10n("No alerts will arrive until you change it") }
            case .tokenMissing:
                instruction = l10n("An alerts.in.ua token is needed")
                detail = l10n("No alerts arrive without it")
            case .tokenLocked:
                instruction = l10n("No access to the token")
                detail = l10n("No alerts arrive without it")
            case .homeNotSet:
                instruction = l10n("Choose your region")
                detail = l10n("The app will show if there is an alert")
            case .incomplete:
                instruction = l10n("Some of the data could not be read")
            case .noConnection:
                break
            }
        }
    }

    /// One sentence for VoiceOver and the tooltip.
    var spoken: String { [place, meta, headline, instruction, detail].compactMap(\.self).joined(separator: ". ") }
}

/// The pill in the menu bar.
enum BadgeContent: Equatable {
    case calm
    case alert(AlertLevel, AlertThreat, String)
    case unknown(AlertLevel?, AlertThreat?)

    init(_ status: HomeStatus, now: Date, l10n: L10n) {
        switch status {
        case .clear: self = .calm
        case .alert(let alert):
            let state = alert.state
            self = .alert(state.level, state.threat, state.since.map { l10n.shortDuration(now.timeIntervalSince($0)) } ?? "!")
        case .unknown(_, .alert(let alert, _)): self = .unknown(alert.state.level, alert.state.threat)
        case .unknown: self = .unknown(nil, nil)
        }
    }
}
