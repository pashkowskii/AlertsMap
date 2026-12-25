import BaseCore
import Foundation

/// An alert with its place on the map.
public struct ActiveAlert: Sendable, Equatable, Identifiable {
    public static let longRunningAge: TimeInterval = 14 * 86_400

    public var id: String
    public var threats: [AlertThreat]
    /// Red when the server did not state it.
    public var level: AlertLevel
    public var isLevelStated: Bool
    /// Empty when the place is not on our map. Two when a district has two communities with this name.
    public var regions: [RegionID]
    public var oblast: RegionID?
    public var placeName: String
    public var isForeign: Bool
    public var startedAt: Date?
    /// Active for over two weeks: a permanent condition near the front, not news.
    public var isLongRunning: Bool
}

/// The alerts of one region put together.
public struct RegionState: Sendable, Equatable {
    public enum Coverage: Sendable, Equatable { case whole, part([RegionID]) }
    public var level: AlertLevel
    public var isLevelStated: Bool
    /// The first by priority.
    public var threat: AlertThreat
    public var since: Date?
    public var coverage: Coverage
    /// The level of the alerts of the last two weeks alone. Sounds follow this one.
    public var recentLevel: AlertLevel?
    public var isLongRunning: Bool { recentLevel == nil }
    public var isPart: Bool { coverage != .whole }
}

public struct AlertsSnapshot: Sendable, Equatable {
    public let alerts: [ActiveAlert]
    /// Regions named by an alert themselves. Alerts of a larger region are not repeated for the smaller ones.
    public let direct: [RegionID: RegionState]
    /// False when something could not be read or placed. Then "no alert" must not be shown.
    public let isComplete: Bool

    public init(payload: AlertsPayload, catalog: RegionCatalog, now: Date) {
        alerts = payload.records.map { record in
            let place = record.isForeign ? ([], nil) : catalog.place(record)
            return ActiveAlert(
                id: record.id, threats: record.threats.isEmpty ? [.unspecified] : record.threats,
                level: record.level ?? .red, isLevelStated: record.level != nil,
                regions: place.0, oblast: place.1, placeName: record.placeName, isForeign: record.isForeign,
                startedAt: record.startedAt,
                isLongRunning: record.startedAt.map { now.timeIntervalSince($0) > ActiveAlert.longRunningAge } ?? false
            )
        }
        var byRegion: [RegionID: [ActiveAlert]] = [:]
        for alert in alerts { for region in alert.regions { byRegion[region, default: []].append(alert) } }
        direct = byRegion.compactMapValues { RegionState(merging: $0, coverage: .whole) }
        isComplete = payload.rejectedCount == 0 && !alerts.contains { !$0.isForeign && $0.regions.isEmpty && $0.oblast == nil }
    }

    /// Alerts that apply to all of the region: its own, those of the regions around it,
    /// and those we could not place but know the oblast of.
    public func covering(_ id: RegionID, _ catalog: RegionCatalog) -> [ActiveAlert] {
        let chain = catalog.chain(of: id)
        return alerts.filter { alert in
            alert.regions.contains { chain.contains($0) } || (alert.regions.isEmpty && alert.oblast == chain.last)
        }
    }

    /// The alerts inside the region that do not cover all of it.
    public func inside(_ id: RegionID, _ catalog: RegionCatalog) -> [ActiveAlert] {
        alerts.filter { $0.regions.contains { $0 != id && catalog.contains(id, $0) } }
    }

    /// nil means that no alert of the last two weeks touches the region.
    public func state(of id: RegionID, _ catalog: RegionCatalog) -> RegionState? {
        let whole = covering(id, catalog)
        let part = inside(id, catalog).filter { !$0.isLongRunning }
        let wholeState = RegionState(merging: whole, coverage: .whole)
        guard let partState = RegionState(merging: part, coverage: .whole) else { return wholeState }
        // A stronger alert in a part does not hide behind a weaker one everywhere.
        if let wholeState, !wholeState.isLongRunning, wholeState.level >= partState.level { return wholeState }

        let places = Set(part.filter { $0.level == partState.level }.flatMap(\.regions)).filter { catalog.contains(id, $0) }.sorted()
        // Communities of a district that is named too add nothing.
        let outer = places.filter { place in !catalog.chain(of: place).dropFirst().contains { places.contains($0) } }
        var state = partState
        let districts = catalog.children(of: id)
        state.coverage = !districts.isEmpty && districts.allSatisfy(outer.contains) ? .whole : .part(outer)
        return state
    }
}

extension RegionState {
    /// The highest level wins. The reason and the time come from recent alerts if there are any,
    /// so a condition that has lasted for months does not hide a new threat.
    init?(merging alerts: [ActiveAlert], coverage: Coverage) {
        guard let level = alerts.map(\.level).max() else { return nil }
        let recent = alerts.filter { !$0.isLongRunning }
        let base = recent.isEmpty ? alerts : recent
        let top = base.filter { alert in alert.level == base.map(\.level).max() }
        recentLevel = recent.map(\.level).max()
        self.level = level
        isLevelStated = alerts.contains { $0.level == level && $0.isLevelStated }
        threat = top.flatMap(\.threats).min() ?? .unspecified
        since = top.compactMap(\.startedAt).min()
        self.coverage = coverage
    }
}

extension RegionCatalog {
    /// The regions of an alert and its oblast. A community we do not know becomes its whole district:
    /// a warning too many is better than one too few.
    func place(_ record: AlertRecord) -> (regions: [RegionID], oblast: RegionID?) {
        let oblast = (record.oblastName.flatMap(oblast(named:)) ?? (record.place == .oblast ? self.oblast(named: record.placeName) : nil))?.id
        if record.place == .oblast || record.place == .raion,
           let region = record.placeUID.flatMap(region(uid:)), region.level == (record.place == .oblast ? .oblast : .raion) {
            return ([region.id], self.oblast(of: region.id))
        }
        switch record.place {
        case .oblast:
            return (oblast.map { [$0] } ?? [], oblast)
        case .raion:
            let found = raion(named: record.placeName, in: oblast)
            return (found.map { [$0.id] } ?? [], found.map { self.oblast(of: $0.id) } ?? oblast)
        case .hromada, .city, .other:
            // The city of Kyiv is an oblast of its own.
            if let city = self.oblast(named: record.placeName) { return ([city.id], city.id) }
            let raion = record.raionName.flatMap { self.raion(named: $0, in: oblast) }?.id
            let candidates = (raion.map { [$0] } ?? oblast.map(children(of:)) ?? []).flatMap(children(of:))
            let found = record.place == .city ? community(ofCity: record.placeName, candidates) : communities(record.placeName, candidates)
            if !found.isEmpty { return (found, self.oblast(of: found[0])) }
            return (raion.map { [$0] } ?? [], raion.map(self.oblast(of:)) ?? oblast)
        }
    }

    /// The server writes "Vovchansk territorial hromada", our map only "Vovchansk hromada".
    private func communities(_ name: String, _ candidates: [RegionID]) -> [RegionID] {
        func short(_ normalName: String) -> String {
            let words = normalName.split(separator: " ")
            let kinds: Set<Substring> = ["сільська", "селищна", "міська", "територіальна", "громада"]
            return words.prefix { !kinds.contains($0) }.joined(separator: " ")
        }
        let wanted = short(Self.normalized(name))
        return wanted.isEmpty ? [] : candidates.filter { short(normalName(of: $0)) == wanted }
    }

    /// The city of Marhanets belongs to the Marhanets hromada: in Ukrainian the names share all but the last letters.
    private func community(ofCity name: String, _ candidates: [RegionID]) -> [RegionID] {
        let city = Self.normalized(name.hasPrefix("м. ") ? String(name.dropFirst(3)) : name)
        let needed = max(4, city.count - 3)
        let scored = candidates.map { ($0, normalName(of: $0).commonPrefix(with: city).count) }
        guard let best = scored.map(\.1).max(), best >= needed else { return [] }
        return scored.filter { $0.1 == best }.map(\.0)
    }
}
