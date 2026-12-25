import BaseCore
import Foundation
import TargetsCore

/// Which place may be named for a report. The larger the error, the larger the town must be:
/// inside a circle of 15 km the nearest village is the wrong one four times out of five.
struct PlaceNamer {
    struct Name: Equatable {
        var title: String
        /// The oblast.
        var detail: String?
        /// A town next to the target. An area is named without "near".
        var isTown = false
        /// Its number in the file, so the map shows this name too.
        var settlement: Int?
    }

    private let file: DetailFile
    private let map: MapFile

    init(file: DetailFile, map: MapFile) { (self.file, self.map, index) = (file, map, Index(file)) }

    /// nil: a place this far away from every town has no honest name but its raion.
    static func leastPopulation(errorKm: Double) -> Int? {
        errorKm <= 5 ? 5000 : errorKm <= 15 ? 15_000 : errorKm <= 25 ? 50_000 : nil
    }

    func name(of targets: [Target], serverNow: Date, l10n: L10n) -> Name {
        let oblasts = Set(targets.compactMap(\.place.oblast?.id)), oblast = oblasts.count == 1 ? oblasts.first.map { l10n.title(map.catalog[$0]) } : nil
        if targets.allSatisfy(\.place.isAtSea), !targets.isEmpty { return Name(title: l10n("Over the sea")) }

        let now = targets.compactMap { target in target.reckoned(at: serverNow).position.map { (map.geometry.projection.point($0), target.reckoned(at: serverNow).radiusKm) } }
        let middle = now.isEmpty ? nil : MapPoint(x: now.reduce(0) { $0 + $1.0.x } / Double(now.count), y: now.reduce(0) { $0 + $1.0.y } / Double(now.count))

        let perKm = map.geometry.projection.unitsPerKm(atLatitude: middle.map { map.geometry.projection.latitude(atY: $0.y) } ?? 49)
        let error = middle.map { middle in now.map { $0.1 + $0.0.distance(to: middle) / perKm }.max() ?? 0 } ?? 0

        // The service places its marks by the names of towns, so its own name is the best one.
        let places = Set(targets.map { $0.place.raion.map { l10n.title($0) } ?? $0.place.name ?? "" })
        if places.count == 1, let place = targets.first?.place {
            if let raion = place.raion { return Name(title: l10n.title(raion), detail: oblast) }
            if let town = place.name {
                let same = named(town), found = middle.flatMap { nearest(to: $0, of: same, within: error * perKm) }
                // A town outside of the circle would lead to a wrong place.
                if found != nil || middle == nil || same.isEmpty {
                    return Name(title: l10n.names == .ukrainian ? town : Latin.name(town), detail: oblast, isTown: true, settlement: found)
                }
            }
        }
        guard let middle else { return Name(title: oblast ?? l10n("Place not given")) }

        let region = file.region(at: middle, in: map.catalog)
        let detail = region.map { l10n.title(map.catalog[map.catalog.oblast(of: $0)]) }
        if let least = Self.leastPopulation(errorKm: error), let found = nearest(to: middle, of: file.settlements.prefix { $0.population >= least }.indices, within: error * perKm) {
            return Name(title: file.settlements[found].title(in: l10n.names), detail: detail, isTown: true, settlement: found)
        }
        guard let region else { return Name(title: oblast ?? l10n("Outside Ukraine")) }
        let title = l10n.title(map.catalog[region])
        return Name(title: title, detail: title == detail ? nil : detail)
    }

    private func nearest(to point: MapPoint, of indices: some Sequence<Int>, within limit: Double) -> Int? {
        indices.map { ($0, file.settlements[$0].point.distance(to: point)) }.filter { $0.1 <= limit }.min { $0.1 < $1.1 }?.0
    }

    /// Many villages share a name.
    private func named(_ name: String) -> [Int] { index.byName[name] ?? [] }

    /// Made for the first target, then kept.
    private final class Index {
        private let file: DetailFile
        lazy var byName = Dictionary(grouping: file.settlements.indices) { file.settlements[$0].name }
        init(_ file: DetailFile) { self.file = file }
    }
    private let index: Index
}

/// One line of the list. A pure value, tested as text.
struct TargetRow: Equatable, Identifiable {
    var id: String
    var members: [String]
    var kind: TargetKind
    /// Only for a single target with a known course.
    var heading: Double?
    var place, detail, age: String

    init?(_ targets: [Target], heading: Double?, namer: PlaceNamer, serverNow: Date, l10n: L10n) {
        guard let first = targets.first else { return nil }
        id = first.id
        members = targets.map(\.id)
        kind = first.kind
        self.heading = targets.count == 1 ? heading : nil
        place = namer.name(of: targets, serverNow: serverNow, l10n: l10n).title
        let title = targets.count > 1 ? l10n.count(targets.count, TargetFamily(kind)) : first.count.map { l10n("\(l10n.title(first.kind)), a group of \($0)") } ?? l10n.title(kind)
        let error = targets.compactMap { target in target.reckoned(at: serverNow).position == nil ? nil : target.reckoned(at: serverNow).radiusKm }.max()
        detail = error.map { l10n("\(title), error \(l10n.rounded($0)) km") } ?? title
        age = l10n.age(of: targets, serverNow: serverNow) ?? "–"
    }

    var spoken: String { [place, detail, age].joined(separator: ", ") }
}

nonisolated extension L10n {
    /// "4–7 min". nil if no report has a time.
    func age(of targets: [Target], serverNow: Date) -> String? {
        let ages = targets.filter { $0.reportedAt != nil }.map { $0.age(at: serverNow) }
        guard let newest = ages.min(), let oldest = ages.max() else { return nil }
        return oldest < 60 ? self("<1 min") : range(newest, oldest)
    }
}
