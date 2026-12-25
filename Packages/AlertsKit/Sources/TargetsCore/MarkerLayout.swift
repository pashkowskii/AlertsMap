import BaseCore
import Foundation

public struct Marker: Sendable, Equatable, Identifiable {
    /// The smallest id of its members.
    public let id: String
    public let kind: TargetKind
    /// Sorted.
    public let members: [String]
    public internal(set) var center: MapPoint
    /// nil when it is not known or the members disagree.
    public let heading: Double?
    public let opacity: Double
    public let isAdvisory, isStale: Bool
    public var count: Int { members.count }

    /// A single strike drone with a known course is drawn without a disc, its nose shows the course.
    public var isSilhouette: Bool { kind == .uav && count == 1 && heading != nil && !isStale && !isAdvisory }

    /// Half of the size in points, for overlaps and for drawing.
    public var halfSize: (width: Double, height: Double) {
        let side = kind.isFast && !isAdvisory ? 10.0 : isSilhouette ? 9.0 : 8.0
        guard count > 1 else { return (side, side) }
        let digits = Double(String(count).count)
        return kind.isFast ? ((4 + 15 + 3.5 + digits * 7.5 + 6) / 2, 10) : ((4 + 11.5 + 2.5 + digits * 7.5 + 6) / 2, 9)
    }
}

/// Everything the map draws about targets at one moment. A pure function, equal input gives equal output.
public struct MarkerLayout: Sendable, Equatable {
    static let drawLimit = 200

    /// The size of the map and how much of it the marks may take.
    public struct Grouping: Sendable, Equatable {
        /// Units of the map in one point of a mark in its normal size.
        public var unitsPerPoint: Double
        /// While there are more marks than this, farther ones join too.
        public var crowd: Int
        /// Larger errors get a circle. In the panel the mark itself already covers the usual 25 km.
        public var circlesFromKm: Double
        public init(unitsPerPoint: Double, crowd: Int = 16, circlesFromKm: Double = 30) {
            (self.unitsPerPoint, self.crowd, self.circlesFromKm) = (unitsPerPoint, crowd, circlesFromKm)
        }
    }

    public struct Halo: Sendable, Equatable { public let center: MapPoint; public let radius: Double }
    public private(set) var markers: [Marker] = []
    /// In map units.
    public private(set) var halos: [Halo] = []
    /// Reports without a point on this map: only an area is known, or it is outside.
    public private(set) var withoutPoint: [String] = []
    public private(set) var isTruncated = false
    private(set) var radius = 17.0

    public init() {}

    private struct Cluster {
        var members: [Int]
        var x, y: Double
    }
    private struct Item { var target: Target; var x, y: Double; var opacity: Double }

    /// `previous` keeps groups together a little longer, so they do not flicker.
    public static func make(
        _ targets: [Target], serverNow: Date, projection: MapProjection, grouping: Grouping, home: MapPoint?, previous: MarkerLayout? = nil
    ) -> MarkerLayout {
        let unitsPerPoint = grouping.unitsPerPoint
        var result = MarkerLayout(), items: [Item] = []
        for target in targets {
            let now = target.reckoned(at: serverNow)
            guard let position = now.position else {
                // An aged mark is no longer a point either, but only an area says so about itself.
                if target.isAreaOnly { result.withoutPoint.append(target.id) }
                continue
            }
            let point = projection.point(position)
            guard (0...projection.size.x).contains(point.x), (0...projection.size.y).contains(point.y) else {
                result.withoutPoint.append(target.id)
                continue
            }
            items.append(Item(target: target, x: point.x / unitsPerPoint, y: point.y / unitsPerPoint, opacity: now.opacity))
            if now.radiusKm > grouping.circlesFromKm {
                result.halos.append(Halo(center: point, radius: now.radiusKm * projection.unitsPerKm(atLatitude: position.lat)))
            }
        }
        if items.count > drawLimit {
            result.isTruncated = true
            items = Array(items.sorted { ($1.target.reportedAt ?? .distantPast, $0.target.id) < ($0.target.reportedAt ?? .distantPast, $1.target.id) }.prefix(drawLimit))
        }
        items.sort { $0.target.id < $1.target.id }

        var (groups, radius) = grouped(items, from: singles(items), radius: 17, isFixed: false, crowd: grouping.crowd)
        if let previous, !previous.markers.isEmpty {
            if previous.radius == radius + 3 { radius = previous.radius }
            (groups, _) = grouped(items, from: seeds(items, previous, radius: radius), radius: radius, isFixed: true, crowd: grouping.crowd)
        }
        result.radius = radius
        result.markers = groups.map { marker($0, items, unitsPerPoint) }.sorted { $0.id < $1.id }
        result.pushApart(home: home, unitsPerPoint: unitsPerPoint)
        return result
    }

    /// The nearest marker, measured to its edge.
    public func hit(_ point: MapPoint, slop: Double, unitsPerPoint: Double) -> Marker? {
        func distance(_ marker: Marker) -> Double {
            let half = marker.halfSize
            return hypot(max(abs(marker.center.x - point.x) / unitsPerPoint - half.width, 0), max(abs(marker.center.y - point.y) / unitsPerPoint - half.height, 0))
        }
        return markers.map { ($0, distance($0), $0.center.distance(to: point)) }.filter { $0.1 <= slop }.min { ($0.1, $0.2) < ($1.1, $1.2) }?.0
    }

    // MARK: Groups

    private static func isGrouped(_ target: Target) -> Bool { !target.isStale && !target.isAdvisory }
    private static func limit(_ radius: Double, _ kind: TargetKind) -> Double { kind.isFast ? min(radius, 20) : radius }
    /// Rows of marks are wider than high, so neighbours above and below are treated as farther.
    private static func distance(_ a: Cluster, _ b: Cluster) -> Double { hypot(a.x - b.x, 1.25 * (a.y - b.y)) }

    private static func singles(_ items: [Item]) -> [Cluster] {
        items.indices.map { Cluster(members: [$0], x: items[$0].x, y: items[$0].y) }
    }

    private static func cluster(_ members: [Int], _ items: [Item]) -> Cluster {
        let n = Double(members.count)
        return Cluster(members: members, x: members.reduce(0) { $0 + items[$1].x } / n, y: members.reduce(0) { $0 + items[$1].y } / n)
    }

    private static func seeds(_ items: [Item], _ previous: MarkerLayout, radius: Double) -> [Cluster] {
        let index = Dictionary(uniqueKeysWithValues: items.indices.map { (items[$0].target.id, $0) })
        var result: [Cluster] = [], used: Set<Int> = []
        for marker in previous.markers where marker.count > 1 {
            let members = marker.members.compactMap { index[$0] }.filter { isGrouped(items[$0].target) && items[$0].target.kind == marker.kind }
            guard members.count > 1 else { continue }
            let group = cluster(members, items), limit = limit(radius, marker.kind) + 4
            guard members.allSatisfy({ distance(group, cluster([$0], items)) <= limit }) else { continue }
            result.append(group)
            used.formUnion(members)
        }
        return (result + singles(items).filter { !used.contains($0.members[0]) }).sorted { $0.members[0] < $1.members[0] }
    }

    /// Joins the closest pair again and again. While a crowd remains, farther ones may join too.
    private static func grouped(_ items: [Item], from start: [Cluster], radius: Double, isFixed: Bool, crowd: Int) -> ([Cluster], Double) {
        var clusters: [Cluster?] = start, count = start.count, radius = radius
        func canJoin(_ a: Int, _ b: Int) -> Bool {
            guard let a = clusters[a], let b = clusters[b] else { return false }
            let first = items[a.members[0]].target, second = items[b.members[0]].target
            return first.kind == second.kind && isGrouped(first) && isGrouped(second)
        }
        func nearest(_ i: Int) -> (index: Int, distance: Double)? {
            guard let one = clusters[i] else { return nil }
            var best: (index: Int, distance: Double)?
            for j in clusters.indices where j != i && canJoin(i, j) {
                guard let other = clusters[j] else { continue }
                let distance = distance(one, other)
                if distance < best?.distance ?? .infinity { best = (j, distance) }
            }
            return best
        }
        // Remembering the neighbours keeps this fast: only those of the joined pair are searched again.
        var neighbours = clusters.indices.map(nearest)
        while true {
            var pair: (a: Int, b: Int, distance: Double)?
            for i in clusters.indices {
                guard let one = clusters[i], let near = neighbours[i], near.distance < pair?.distance ?? .infinity,
                      near.distance < limit(radius, items[one.members[0]].target.kind) else { continue }
                pair = (i, near.index, near.distance)
            }
            guard let pair, let first = clusters[min(pair.a, pair.b)], let second = clusters[max(pair.a, pair.b)] else {
                if isFixed || count <= crowd || radius >= 38 { break }
                radius += 3
                continue
            }
            let (a, b) = (min(pair.a, pair.b), max(pair.a, pair.b))
            let joined = cluster((first.members + second.members).sorted(), items)
            clusters[a] = joined
            clusters[b] = nil
            neighbours[b] = nil
            count -= 1
            neighbours[a] = nearest(a)
            for i in clusters.indices where i != a && canJoin(i, a) {
                guard let one = clusters[i] else { continue }
                let distance = distance(one, joined)
                if let near = neighbours[i], near.index == a || near.index == b {
                    neighbours[i] = nearest(i)
                } else if distance < neighbours[i]?.distance ?? .infinity {
                    neighbours[i] = (a, distance)
                }
            }
        }
        return (clusters.compactMap(\.self), radius)
    }

    private static func marker(_ cluster: Cluster, _ items: [Item], _ unitsPerPoint: Double) -> Marker {
        let members = cluster.members.map { items[$0] }, first = members[0].target
        let headings = members.compactMap(\.target.heading).map { $0 * .pi / 180 }
        var heading: Double?
        if headings.count * 2 > members.count {
            let x = headings.reduce(0) { $0 + sin($1) } / Double(headings.count), y = headings.reduce(0) { $0 + cos($1) } / Double(headings.count)
            if hypot(x, y) >= 0.8 { heading = (atan2(x, y) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360) }
        }
        return Marker(
            id: first.id, kind: first.kind, members: members.map(\.target.id),
            center: MapPoint(x: cluster.x * unitsPerPoint, y: cluster.y * unitsPerPoint), heading: first.isStale ? nil : heading,
            opacity: members.map(\.opacity).max() ?? 1, isAdvisory: first.isAdvisory, isStale: first.isStale
        )
    }

    /// Moves overlapping marks by a few points, far less than the error of the reports.
    private mutating func pushApart(home: MapPoint?, unitsPerPoint: Double) {
        let start = markers.map(\.center)
        var shift = [SIMD2<Double>](repeating: .zero, count: markers.count)
        func position(_ i: Int) -> SIMD2<Double> { SIMD2(start[i].x, start[i].y) / unitsPerPoint + shift[i] }
        /// The shortest way out of an overlap, for the first of the two.
        func escape(_ delta: SIMD2<Double>, _ width: Double, _ height: Double) -> SIMD2<Double>? {
            let x = width - abs(delta.x), y = height - abs(delta.y)
            guard x > 0, y > 0 else { return nil }
            return x < y ? SIMD2(delta.x < 0 ? -x : x, 0) : SIMD2(0, delta.y < 0 ? -y : y)
        }
        for _ in 0..<12 {
            var isQuiet = true
            for i in markers.indices {
                let size = markers[i].halfSize
                if let home, let way = escape(position(i) - SIMD2(home.x, home.y) / unitsPerPoint, size.width + 7, size.height + 7) {
                    shift[i] += way
                    isQuiet = false
                }
                for j in markers.indices where j > i {
                    let other = markers[j].halfSize
                    guard let way = escape(position(i) - position(j), size.width + other.width + 1, size.height + other.height + 1) else { continue }
                    shift[i] += way / 2
                    shift[j] -= way / 2
                    isQuiet = false
                }
            }
            for i in shift.indices {
                let length = hypot(shift[i].x, shift[i].y)
                if length > 7.5 { shift[i] *= 7.5 / length }
            }
            if isQuiet { break }
        }
        for i in markers.indices {
            markers[i].center = MapPoint(x: start[i].x + shift[i].x * unitsPerPoint, y: start[i].y + shift[i].y * unitsPerPoint)
        }
    }
}
