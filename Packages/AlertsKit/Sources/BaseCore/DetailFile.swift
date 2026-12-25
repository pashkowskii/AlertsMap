import Foundation

/// A place of the large map.
public struct Settlement: Sendable, Equatable {
    public enum Kind: UInt8, Sendable, Comparable {
        case hamlet, village, town, city, capital
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    /// In the units of map.bin, like everything outside of this file.
    public let point: MapPoint
    public let population: Int
    public let kind: Kind
    /// Ukrainian.
    public let name: String

    public func title(in language: NameLanguage) -> String { language == .ukrainian ? name : Latin.name(name) }
}

/// detail.bin: everything the large map draws under the alerts. scripts/map/build-detail.py writes it.
///
///     "DET1", u32 number of items, u32 size of the shapes, u32 number of settlements, u32 number of regions
///     f64 west, f64 north, f64 scale of the Web Mercator projection
///     the items: u8 kind, u8 level of detail, u16 region, i32 minX, minY, maxX, maxY, u32 start and u32 size of the shape
///     the shapes: number of lines, then for each: number of points, steps between the points; all as signed varints
///     the settlements, the largest first: i32 x, i32 y, u32 population, u8 kind, u8 length and UTF-8 name
///
/// Everything is little-endian. The file stays on the disk, only the parts that are drawn are read.
public struct DetailFile: Sendable {
    public struct Damaged: Error {}
    public enum Kind: UInt8, Sendable, CaseIterable {
        case sea, water, river, forest, urban, trunk, primary, secondary, tertiary, rail, abroad, region
        public var isArea: Bool { switch self { case .sea, .water, .forest, .urban, .region: true; default: false } }
    }
    public static let levels = 3

    public struct Item: Sendable {
        /// In the units of this file.
        public let minX, minY, maxX, maxY: Float
        let start, size: UInt32
    }

    public let settlements: [Settlement]
    /// From the units of this file to the units of map.bin: multiply, then add.
    public let toMap: (scale: Double, x: Double, y: Double)
    private let data: Data
    private let shapesStart: Int
    private let items: [[Item]]
    private let regions: [Item]

    public init(data: Data, map: MapFile) throws {
        self.data = data
        let headerSize = 44, itemSize = 28
        guard data.count >= headerSize, data.prefix(4) == Data("DET1".utf8) else { throw Damaged() }
        var items = [[Item]](repeating: [], count: Kind.allCases.count * Self.levels), regions: [Item] = [], settlements: [Settlement] = []
        (shapesStart, toMap) = try data.withUnsafeBytes { bytes in
            func u32(_ at: Int) -> Int { Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
            func i32(_ at: Int) -> Int { Int(Int32(littleEndian: bytes.loadUnaligned(fromByteOffset: at, as: Int32.self))) }
            func f64(_ at: Int) -> Double { Double(bitPattern: UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: at, as: UInt64.self))) }
            let count = u32(4), shapesSize = u32(8), places = u32(12), regionCount = u32(16)
            let west = f64(20), north = f64(28), scale = f64(36), start = headerSize + count * itemSize
            guard west.isFinite, north.isFinite, scale.isFinite, scale > 0, start + shapesSize <= bytes.count, regionCount == map.catalog.regions.count else { throw Damaged() }

            regions.reserveCapacity(regionCount)
            for number in 0..<count {
                let at = headerSize + number * itemSize
                let item = Item(
                    minX: Float(i32(at + 4)), minY: Float(i32(at + 8)), maxX: Float(i32(at + 12)), maxY: Float(i32(at + 16)),
                    start: UInt32(u32(at + 20)), size: UInt32(u32(at + 24))
                )
                guard let kind = Kind(rawValue: bytes[at]), bytes[at + 1] < Self.levels, u32(at + 20) + u32(at + 24) <= shapesSize else { throw Damaged() }
                if kind == .region {
                    guard Int(bytes[at + 2]) | Int(bytes[at + 3]) << 8 == regions.count else { throw Damaged() }
                    regions.append(item)
                } else {
                    items[Int(kind.rawValue) * Self.levels + Int(bytes[at + 1])].append(item)
                }
            }
            guard regions.count == regionCount else { throw Damaged() }

            let target = map.geometry.projection, k = target.scale / scale
            let toMap = (scale: k, x: (west - target.west) * .pi / 180 * target.scale, y: (target.north - north) * target.scale)
            var at = start + shapesSize
            settlements.reserveCapacity(places)
            for _ in 0..<places {
                guard at + 14 <= bytes.count, case let length = Int(bytes[at + 13]), at + 14 + length <= bytes.count, let kind = Settlement.Kind(rawValue: bytes[at + 12]) else { throw Damaged() }
                settlements.append(Settlement(
                    point: MapPoint(x: Double(i32(at)) * k + toMap.x, y: Double(i32(at + 4)) * k + toMap.y), population: u32(at + 8), kind: kind,
                    name: String(decoding: bytes[(at + 14)..<(at + 14 + length)], as: UTF8.self)
                ))
                at += 14 + length
            }
            guard at == bytes.count else { throw Damaged() }
            return (start, toMap)
        }
        (self.items, self.regions, self.settlements) = (items, regions, settlements)
    }

    public func items(_ kind: Kind, level: Int) -> [Item] { items[Int(kind.rawValue) * Self.levels + level] }
    public func item(of region: RegionID) -> Item { regions[region.index] }

    /// Gives the points of every line of a shape. A damaged shape ends early, it never reads anything else.
    public func forEachLine(of item: Item, _ use: (UnsafeBufferPointer<SIMD2<Float>>) -> Void) {
        data.withUnsafeBytes { bytes in
            var at = shapesStart + Int(item.start), points: [SIMD2<Float>] = []
            let end = at + Int(item.size)
            func next() -> Int? {
                var value = 0, shift = 0
                while at < end, shift < 63 {
                    let byte = Int(bytes[at])
                    at += 1
                    value |= (byte & 127) << shift
                    if byte < 128 { return (value >> 1) ^ -(value & 1) }
                    shift += 7
                }
                return nil
            }
            guard let count = next(), count > 0 else { return }
            for _ in 0..<count {
                guard let length = next(), length > 0, length <= end - at else { return }
                var x = 0, y = 0
                points.removeAll(keepingCapacity: true)
                points.reserveCapacity(length)
                for _ in 0..<length {
                    guard let dx = next(), let dy = next() else { return }
                    x &+= dx
                    y &+= dy
                    points.append(SIMD2(Float(x), Float(y)))
                }
                points.withUnsafeBufferPointer(use)
            }
        }
    }

    /// With the fine borders. `point` is in the units of map.bin.
    public func contains(_ region: RegionID, _ point: MapPoint) -> Bool {
        let p = SIMD2((point.x - toMap.x) / toMap.scale, (point.y - toMap.y) / toMap.scale), item = item(of: region)
        guard p.x >= Double(item.minX), p.x <= Double(item.maxX), p.y >= Double(item.minY), p.y <= Double(item.maxY) else { return false }
        var isInside = false
        forEachLine(of: item) { ring in
            guard var a = ring.last.map({ SIMD2(Double($0.x), Double($0.y)) }) else { return }
            for corner in ring {
                let b = SIMD2(Double(corner.x), Double(corner.y))
                if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { isInside.toggle() }
                a = b
            }
        }
        return isInside
    }

    /// The smallest known region at a point: a community of `communities`, else the raion, else the oblast.
    public func region(at point: MapPoint, in catalog: RegionCatalog, communities: some Sequence<RegionID> = []) -> RegionID? {
        if let hit = communities.first(where: { contains($0, point) }) { return hit }
        for oblast in catalog.oblasts where contains(oblast.id, point) {
            return catalog.children(of: oblast.id).first { catalog[$0].level == .raion && contains($0, point) } ?? oblast.id
        }
        return nil
    }
}
