import Foundation

public struct GeoPoint: Sendable, Hashable {
    public var lat, lon: Double
    public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
}

/// A place on the map in the units of map.bin. y grows downwards.
public struct MapPoint: Sendable, Hashable {
    public var x, y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public func distance(to other: MapPoint) -> Double { hypot(x - other.x, y - other.y) }
}

/// Web Mercator with the numbers scripts/map/build-map.mjs used.
public struct MapProjection: Sendable, Equatable {
    public let size: MapPoint
    let west, north, scale: Double

    public func point(_ geo: GeoPoint) -> MapPoint {
        let lat = min(max(geo.lat, -85), 85) * .pi / 180
        return MapPoint(x: (geo.lon - west) * .pi / 180 * scale, y: (north - log(tan(.pi / 4 + lat / 2))) * scale)
    }

    public func unitsPerKm(atLatitude lat: Double) -> Double { scale / (6371 * cos(min(max(lat, -85), 85) * .pi / 180)) }

    /// Latitude of a point on the map, needed to turn kilometres into map units there.
    public func latitude(atY y: Double) -> Double { (2 * atan(exp(north - y / scale)) - .pi / 2) * 180 / .pi }
}

public struct MapBox: Sendable, Equatable {
    public var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
    mutating func add(_ p: SIMD2<Int16>) {
        minX = min(minX, Double(p.x)); maxX = max(maxX, Double(p.x))
        minY = min(minY, Double(p.y)); maxY = max(maxY, Double(p.y))
    }
    public func contains(_ p: MapPoint, slack: Double = 0) -> Bool {
        p.x >= minX - slack && p.x <= maxX + slack && p.y >= minY - slack && p.y <= maxY + slack
    }
    public var center: MapPoint { MapPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2) }
}

/// The boundaries. Rings and lines are lists of points in one array.
public struct MapGeometry: Sendable {
    public typealias Line = ArraySlice<SIMD2<Int16>>
    public let projection: MapProjection
    let points: [SIMD2<Int16>]
    let rings: [[Range<Int>]]
    let boxes: [MapBox]
    let centers: [MapPoint]
    let coast: [Range<Int>]

    public func rings(of id: RegionID) -> [Line] { rings[id.index].map { points[$0] } }
    public func box(of id: RegionID) -> MapBox { boxes[id.index] }
    /// A point inside the largest part of the region, near its middle.
    public func center(of id: RegionID) -> MapPoint { centers[id.index] }
    /// The outline of the whole country.
    public var land: [Line] { coast.map { points[$0] } }

    /// Holes in the country that belong to no oblast, such as the former Kakhovka reservoir. They run the other way.
    public var gaps: [Line] {
        let areas = land.map(Self.signedArea)
        guard let main = areas.max(by: { abs($0) < abs($1) }) else { return [] }
        return zip(land, areas).filter { $0.1 * main < 0 }.map(\.0)
    }

    /// Even-odd test over all rings, so holes work too.
    public func contains(_ id: RegionID, _ p: MapPoint) -> Bool {
        guard boxes[id.index].contains(p) else { return false }
        return rings[id.index].reduce(false) { inside, ring in inside != Self.isInside(points[ring], p) }
    }

    static func isInside(_ ring: Line, _ p: MapPoint) -> Bool {
        guard var previous = ring.last else { return false }
        var inside = false
        for point in ring {
            let (x1, y1, x2, y2) = (Double(previous.x), Double(previous.y), Double(point.x), Double(point.y))
            if (y1 > p.y) != (y2 > p.y), p.x < (x2 - x1) * (p.y - y1) / (y2 - y1) + x1 { inside.toggle() }
            previous = point
        }
        return inside
    }

    static func area(_ ring: Line) -> Double { abs(signedArea(ring)) }
    private static func signedArea(_ ring: Line) -> Double {
        guard var previous = ring.last else { return 0 }
        var sum = 0.0
        for point in ring {
            sum += Double(previous.x) * Double(point.y) - Double(point.x) * Double(previous.y)
            previous = point
        }
        return sum / 2
    }

    /// The middle of the widest horizontal cut near the middle of the largest ring. Always inside, unlike the centroid.
    static func innerPoint(_ rings: [Line]) -> MapPoint {
        var box = MapBox()
        for point in rings.max(by: { area($0) < area($1) }) ?? [] { box.add(point) }
        var best = (width: -1.0, point: box.center)
        for step in 3...7 {
            let y = box.minY + (box.maxY - box.minY) * Double(step) / 10 + 0.5
            var cuts: [Double] = []
            for ring in rings {
                guard var previous = ring.last else { continue }
                for point in ring {
                    let (x1, y1, x2, y2) = (Double(previous.x), Double(previous.y), Double(point.x), Double(point.y))
                    if (y1 > y) != (y2 > y) { cuts.append((x2 - x1) * (y - y1) / (y2 - y1) + x1) }
                    previous = point
                }
            }
            cuts.sort()
            for i in stride(from: 0, to: cuts.count - 1, by: 2) where cuts[i + 1] - cuts[i] > best.width {
                best = (cuts[i + 1] - cuts[i], MapPoint(x: (cuts[i] + cuts[i + 1]) / 2, y: y))
            }
        }
        return best.point
    }
}

/// map.bin: the regions and their boundaries. scripts/map/build-map.mjs writes it.
///
///     "AMP2", u16 width, u16 height, f64 west, f64 north, f64 scale
///     u16 count, then for each region:
///         u8 level, u16 uid or 0, i16 parent or -1, u8 length and UTF-8 name, the same for its main town, lines
///     lines of the whole country
///     lines: u16 count, then for each: u16 count, points of two i16
///
/// Everything is little-endian.
public struct MapFile: Sendable {
    public struct Damaged: Error {}
    public let catalog: RegionCatalog
    public let geometry: MapGeometry

    public init(data: Data) throws {
        var reader = Reader(bytes: [UInt8](data))
        guard try reader.take(4) == Array("AMP2".utf8)[...] else { throw Damaged() }
        let size = MapPoint(x: Double(try reader.u16()), y: Double(try reader.u16()))
        let projection = MapProjection(size: size, west: try reader.f64(), north: try reader.f64(), scale: try reader.f64())
        guard projection.west.isFinite, projection.north.isFinite, projection.scale.isFinite, projection.scale > 0 else { throw Damaged() }

        var points: [SIMD2<Int16>] = [], regions: [Region] = [], rings: [[Range<Int>]] = [], keys: Set<String> = []
        points.reserveCapacity(data.count / 4)
        func lines() throws -> [Range<Int>] {
            try (0..<Int(reader.u16())).map { _ in
                let start = points.count
                for _ in 0..<(try reader.u16()) { points.append(SIMD2(try reader.i16(), try reader.i16())) }
                return start..<points.count
            }
        }
        for index in 0..<Int(try reader.u16()) {
            guard let level = RegionLevel(rawValue: try reader.u8()) else { throw Damaged() }
            let uid = Int(try reader.u16()), parent = Int(try reader.i16())
            let name = String(decoding: try reader.take(Int(reader.u8())), as: UTF8.self)
            let town = String(decoding: try reader.take(Int(reader.u8())), as: UTF8.self)
            guard parent < index, (parent < 0) == (level == .oblast) else { throw Damaged() }
            let outer = parent < 0 ? nil : regions[parent]
            var key = outer.map { "\($0.key)/\(name)" } ?? name
            // Three districts have two communities with one name.
            if !keys.insert(key).inserted { key += "/\(town)" }
            regions.append(Region(id: RegionID(index), level: level, uid: uid == 0 ? nil : uid, name: name, town: town, parent: outer?.id, key: key))
            let shape = try lines()
            guard shape.contains(where: { $0.count > 2 }) else { throw Damaged() }
            rings.append(shape)
        }
        let coast = try lines()
        guard reader.isAtEnd else { throw Damaged() }

        catalog = RegionCatalog(regions: regions)
        geometry = MapGeometry(
            projection: projection, points: points, rings: rings,
            boxes: rings.map { shape in
                shape.reduce(into: MapBox()) { box, ring in for point in points[ring] { box.add(point) } }
            },
            centers: rings.map { shape in MapGeometry.innerPoint(shape.map { points[$0] }) },
            coast: coast
        )
    }

    private struct Reader {
        let bytes: [UInt8]
        var position = 0
        var isAtEnd: Bool { position == bytes.count }

        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, bytes.count - position >= count else { throw Damaged() }
            defer { position += count }
            return bytes[position..<(position + count)]
        }
        mutating func u8() throws -> UInt8 { try take(1).first! }
        mutating func u16() throws -> UInt16 { try take(2).reversed().reduce(0) { $0 << 8 | UInt16($1) } }
        mutating func i16() throws -> Int16 { Int16(bitPattern: try u16()) }
        mutating func f64() throws -> Double { Double(bitPattern: try take(8).reversed().reduce(0) { $0 << 8 | UInt64($1) }) }
    }
}
