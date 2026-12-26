import AlertsCore
import BaseCore
import Foundation

/// The words of one row of the list. A pure function, tested as text.
struct RowContent: Equatable, Identifiable {
    enum Look: Equatable { case red, amber, neutral }
    var id: String
    var look: Look
    var icon: String
    var title: String
    var subtitle: String
    var trailing: String?
    /// What the colour of the icon says, for VoiceOver.
    var level: String?
    var isHome = false
    /// The subtitle only says that the whole oblast is meant.
    var isWhole = false
    /// The places to highlight on the map.
    var regions: Set<RegionID> = []
    var members: [RowContent] = []

    /// The whole row for VoiceOver.
    func spoken(_ l10n: L10n) -> String {
        [title, isHome ? l10n("my region") : nil, level.map(l10n.lowercasedFirst), subtitle, trailing.map { l10n("lasts \($0)") }].compactMap(\.self).joined(separator: ", ")
    }

    static func make(_ rows: [AlertRow], home: RegionID?, catalog: RegionCatalog, now: Date, l10n: L10n) -> [RowContent] {
        rows.map { make($0, home: home, catalog: catalog, now: now, l10n: l10n) }
    }

    private static func make(_ row: AlertRow, home: RegionID?, catalog: RegionCatalog, now: Date, l10n: L10n) -> RowContent {
        switch row {
        case .oblast(let row):
            return oblast(row, home: home, catalog: catalog, now: now, l10n: l10n)

        case .group(let level, let threat, let members):
            let hasKyiv = members.contains { catalog[$0.region].uid == 31 }
            let others = members.filter { catalog[$0.region].uid != 31 }
            let ages = members.compactMap(\.state.since).map(now.timeIntervalSince)
            let content = members.map { oblast($0, home: home, catalog: catalog, now: now, l10n: l10n) }
            return RowContent(
                id: row.id, look: level == .red ? .red : .amber, icon: threat.icon,
                title: "\(l10n.prefix(threat)): \(hasKyiv ? l10n("Kyiv and \(others.count) oblasts") : l10n.oblasts(others.count))",
                subtitle: l10n.listed(others.map { l10n.shortName(catalog[$0.region]) }),
                trailing: ages.isEmpty ? nil : l10n.range(ages.min()!, ages.max()!),
                level: l10n.level(level, isStated: members.contains(where: \.state.isLevelStated)),
                isHome: content.contains(where: \.isHome), regions: Set(members.map(\.region)), members: content
            )

        case .longRunning(let places):
            let communities = places.count { catalog[$0].level == .hromada }
            return RowContent(
                id: row.id, look: .neutral, icon: AlertThreat.artillery.icon, title: l10n("Shelling near the front"),
                subtitle: l10n("\(communities == places.count ? l10n.communities(places.count) : l10n("\(places.count) places")), for over 2 weeks"),
                regions: Set(places)
            )

        case .standing(let places):
            let names = places.map { catalog[$0].uid == 16 ? l10n("Luhansk Oblast") : l10n("Crimea") }
            return RowContent(
                id: row.id, look: .neutral, icon: AlertThreat.unspecified.icon, title: names.count == 2 ? l10n("\(names[0]) and \(names[1])") : names.joined(separator: ", "),
                subtitle: l10n("Permanent formal alert, occupied territories"), regions: Set(places)
            )

        case .unplaced(let alert):
            return RowContent(
                id: row.id, look: alert.isForeign ? .neutral : alert.level == .red ? .red : .amber, icon: (alert.threats.first ?? .unspecified).icon,
                title: l10n.names == .ukrainian ? alert.placeName : Latin.name(alert.placeName),
                subtitle: alert.isForeign ? l10n("Outside Ukraine") : l10n("Place not found on the map"),
                trailing: alert.startedAt.map { l10n.duration(now.timeIntervalSince($0)) },
                level: alert.isForeign ? nil : l10n.level(alert.level, isStated: alert.isLevelStated)
            )
        }
    }

    private static func oblast(_ row: AlertRow.Oblast, home: RegionID?, catalog: RegionCatalog, now: Date, l10n: L10n) -> RowContent {
        let region = catalog[row.region], state = row.state
        let subtitle: String = switch state.coverage {
        case .whole: region.uid == 31 ? l10n.headline(state.threat) : l10n("Whole oblast")
        case .part(let places): l10n.parts(places, catalog, limit: 40)
        }
        return RowContent(
            id: "oblast\(row.region.index)", look: state.level == .red ? .red : .amber, icon: state.threat.icon,
            title: l10n.title(region), subtitle: subtitle, trailing: state.since.map { l10n.duration(now.timeIntervalSince($0)) },
            level: l10n.level(state.level, isStated: state.isLevelStated),
            isHome: home.map { catalog.oblast(of: $0) == row.region } ?? false, isWhole: !state.isPart && region.uid != 31, regions: [row.region]
        )
    }
}
