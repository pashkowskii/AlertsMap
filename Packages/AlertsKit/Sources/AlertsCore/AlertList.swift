import BaseCore
import Foundation

public enum AlertRow: Sendable, Equatable, Identifiable {
    public struct Oblast: Sendable, Equatable { public let region: RegionID; public let state: RegionState }

    case oblast(Oblast)
    /// Many oblasts of one level under one title. Newest first.
    case group(AlertLevel, AlertThreat, [Oblast])
    /// Communities at the front with an alert of over two weeks.
    case longRunning([RegionID])
    /// Luhansk region and Crimea.
    case standing([RegionID])
    /// Not on our map, but never left out.
    case unplaced(ActiveAlert)

    public var id: String {
        switch self {
        case .oblast(let row): "oblast\(row.region.index)"
        case .group(let level, _, _): "group\(level.rawValue)"
        case .longRunning: "longRunning"
        case .standing: "standing"
        case .unplaced(let alert): "alert\(alert.id)"
        }
    }

    static let groupsFrom = 7

    /// The home oblast first, then red, then yellow, newest first. Permanent conditions are at the end.
    public static func rows(for snapshot: AlertsSnapshot, home: RegionID?, catalog: RegionCatalog) -> [AlertRow] {
        let homeOblast = home.map(catalog.oblast(of:))
        let active = catalog.oblasts.filter { !$0.isStanding }.compactMap { region -> Oblast? in
            guard let state = snapshot.state(of: region.id, catalog), !state.isLongRunning else { return nil }
            return Oblast(region: region.id, state: state)
        }.sorted { a, b in
            if (a.region == homeOblast) != (b.region == homeOblast) { return a.region == homeOblast }
            if a.state.level != b.state.level { return a.state.level > b.state.level }
            let (x, y) = (a.state.since ?? .distantFuture, b.state.since ?? .distantFuture)
            return x == y ? a.region < b.region : x > y
        }

        var rows: [AlertRow] = []
        if active.count < groupsFrom {
            rows = active.map(AlertRow.oblast)
        } else {
            // A partly affected home oblast keeps its own row, because the group would hide the detail.
            let alone = active.filter { $0.region == homeOblast && $0.state.isPart }
            rows = alone.map(AlertRow.oblast)
            for level in [AlertLevel.red, .yellow] {
                let members = active.filter { row in row.state.level == level && !alone.contains(row) }
                    .sorted { ($0.state.since ?? .distantFuture) > ($1.state.since ?? .distantFuture) }
                if members.count == 1 { rows.append(.oblast(members[0])) }
                if members.count > 1 { rows.append(.group(level, mainThreat(members), members)) }
            }
        }

        rows += snapshot.alerts.filter { $0.regions.isEmpty }.map(AlertRow.unplaced)
        let old = Set(snapshot.alerts.filter(\.isLongRunning).flatMap(\.regions)).filter { !catalog[catalog.oblast(of: $0)].isStanding }
        if !old.isEmpty { rows.append(.longRunning(old.sorted())) }
        let standing = catalog.oblasts.filter { $0.isStanding && snapshot.direct[$0.id] != nil }.map(\.id)
        if !standing.isEmpty { rows.append(.standing(standing)) }
        return rows
    }

    /// The most frequent one names the group.
    private static func mainThreat(_ members: [Oblast]) -> AlertThreat {
        let counts = Dictionary(grouping: members, by: \.state.threat).mapValues(\.count)
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? .unspecified
    }
}
