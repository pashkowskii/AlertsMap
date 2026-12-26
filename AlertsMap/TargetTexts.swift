import Foundation
import TargetsCore

/// The types of targets as people count them.
nonisolated enum TargetFamily: Int, CaseIterable {
    case drone, fpv, recon, missile, bomb, aircraft, unknown

    init(_ kind: TargetKind) {
        self = switch kind {
        case .uav: .drone
        case .fpv: .fpv
        case .recon: .recon
        case .missile, .ballistic: .missile
        case .kab: .bomb
        case .mig31k: .aircraft
        case .unknown: .unknown
        }
    }
}

nonisolated extension TargetKind {
    var icon: String {
        switch self {
        case .uav: "strike-drone"
        case .fpv: "map-drone"
        case .recon: "map-recon-drone"
        case .missile, .ballistic: "map-missile"
        case .kab: "map-guided-bomb"
        case .mig31k: "map-aircraft"
        case .unknown: "map-unknown"
        }
    }
}

/// The words about targets. They never sound like an official message and never promise a distance or a time of arrival.
nonisolated extension L10n {
    func title(_ kind: TargetKind) -> String {
        switch kind {
        case .uav: self("Drone")
        case .fpv: self("FPV drone")
        case .recon: self("Reconnaissance drone")
        case .missile: self("Missile")
        case .ballistic: self("Ballistic missile")
        case .kab: self("Guided bomb")
        case .mig31k: self("Military aircraft")
        case .unknown: self("Unknown target")
        }
    }

    func count(_ n: Int, _ family: TargetFamily) -> String {
        switch family {
        case .drone: self("\(n) drones")
        case .fpv: self("\(n) FPV drones")
        case .recon: self("\(n) reconnaissance drones")
        case .missile: self("\(n) missiles")
        case .bomb: self("\(n) guided bombs")
        case .aircraft: self("\(n) aircraft")
        case .unknown: self("\(n) unknown targets")
        }
    }

    func course(_ degrees: Double) -> String {
        switch Int((degrees / 45).rounded()) & 7 {
        case 0: self("roughly north")
        case 1: self("roughly northeast")
        case 2: self("roughly east")
        case 3: self("roughly southeast")
        case 4: self("roughly south")
        case 5: self("roughly southwest")
        case 6: self("roughly west")
        default: self("roughly northwest")
        }
    }

    /// When the targets were reported: "just now", "3 min ago", "4–7 min ago". nil if no report has a time.
    /// It always looks back: next to a target a bare "3 min" reads like the time until it arrives.
    func age(of targets: [Target], serverNow: Date) -> String? {
        age(targets.filter { $0.reportedAt != nil }.map { $0.age(at: serverNow) })
    }

    func age(_ seconds: [TimeInterval]) -> String? {
        guard let newest = seconds.min().map({ Int($0 / 60) }), let oldest = seconds.max().map({ Int($0 / 60) }) else { return nil }
        if oldest == 0 { return self("just now") }
        if newest == oldest { return self("\(oldest) min ago") }
        return newest == 0 ? self("up to \(oldest) min ago") : self("\(newest)–\(oldest) min ago")
    }

    /// The line under the map. The first sentence is a duty: people must not trust the marks more than the siren.
    func note(_ link: TargetsSnapshot.Link, isEmpty: Bool, isTruncated: Bool, isPartlyUnreadable: Bool, confirmedAt: Date?) -> String {
        switch link {
        case .off: ""
        case .connecting: self("Loading approximate targets…")
        case .reconnecting: self("Updating the target data…")
        case .outOfDate: self("Target data from \(confirmedAt.map(time) ?? "–"), updating…")
        case .unavailable: self("No target data. This does not affect the alerts")
        case .refused: self("NEPTUN has limited access to the targets for now")
        case .live:
            if isPartlyUnreadable { self("Some of the target data could not be read") }
            else if isTruncated { self("Approximate, not all targets are shown") }
            else if isEmpty { self("NEPTUN shows no targets right now") }
            else { self("Approximate. Rely on official signals") }
        }
    }
}

/// The card of one mark. A pure function, tested as text.
struct TargetCardContent: Equatable {
    struct Row: Equatable { var name, value: String }
    var title: String
    var place: String
    /// The oblast, under a larger name of the place.
    var area: String?
    var rows: [Row]
    var note: String?

    init?(heading: Double?, targets: [Target], serverNow: Date, l10n: L10n) {
        guard let first = targets.first else { return nil }
        let radius = targets.map { $0.reckoned(at: serverNow).radiusKm }.max() ?? first.uncertaintyKm

        if targets.count == 1 {
            title = first.count.map { l10n("\(l10n.title(first.kind)), a group of \($0)") } ?? l10n.title(first.kind)
            place = first.place.isAtSea ? l10n("Over the sea") : first.place.title(in: l10n.names) ?? l10n("Place not given")
        } else {
            title = l10n.count(targets.count, TargetFamily(first.kind))
            let oblasts = Dictionary(grouping: targets.compactMap(\.place.oblast), by: \.id).values.max { ($0.count, $1[0].id) < ($1.count, $0[0].id) }
            place = oblasts?.first.map { l10n.title($0) } ?? l10n("Place not given")
        }
        rows = [
            Row(name: l10n("Reported"), value: l10n.age(of: targets, serverNow: serverNow) ?? l10n("time unknown")),
            Row(name: l10n("Accuracy"), value: l10n("about \(l10n.rounded(radius)) km")),
            Row(name: l10n("Course"), value: heading.map(l10n.course) ?? (targets.count > 1 && targets.contains { $0.heading != nil } ? l10n("various") : l10n("unknown"))),
        ]
        if targets.count == 1, let sources = first.sourceCount { rows.append(Row(name: l10n("Sources"), value: String(sources))) }
        note = first.isDestination && targets.count == 1 ? l10n("The point shows where the target is heading")
            : first.isAdvisory ? l10n("An observation, not an alert signal") : targets.allSatisfy(\.isUnconfirmed) ? l10n("Not confirmed") : nil
    }

    var spoken: String { ([title, place, area].compactMap(\.self) + rows.map { "\($0.name) \($0.value)" } + [note].compactMap(\.self)).joined(separator: ". ") }
}
