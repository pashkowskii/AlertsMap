import BaseCore
import CoreGraphics

/// The boundaries as paths in points of the panel. Built once.
final class MapShapes {
    nonisolated static let size = CGSize(width: 412, height: 281)
    let map: MapFile
    let scale: CGFloat
    let origin: CGPoint
    private var cache: [RegionID: CGPath] = [:]
    private(set) lazy var land = path(map.geometry.land)
    /// Neighbours draw their common border twice. Within one path it still counts once.
    private(set) lazy var oblastBorders = joined(map.catalog.regions.filter { $0.level == .oblast }.map(\.id))
    private(set) lazy var raionBorders = joined(map.catalog.regions.filter { $0.level == .raion }.map(\.id))

    init(map: MapFile) {
        self.map = map
        let size = map.geometry.projection.size
        scale = min((Self.size.width - 12) / size.x, (Self.size.height - 12) / size.y)
        origin = CGPoint(x: (Self.size.width - size.x * scale) / 2, y: (Self.size.height - size.y * scale) / 2)
    }

    var unitsPerPoint: Double { 1 / scale }
    func point(_ p: MapPoint) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }
    func mapPoint(_ p: CGPoint) -> MapPoint { MapPoint(x: (p.x - origin.x) / scale, y: (p.y - origin.y) / scale) }

    func path(_ id: RegionID) -> CGPath {
        if let path = cache[id] { return path }
        let path = path(map.geometry.rings(of: id))
        cache[id] = path
        return path
    }

    func joined(_ ids: some Sequence<RegionID>) -> CGPath {
        let result = CGMutablePath()
        for id in ids { result.addPath(path(id)) }
        return result
    }

    private func path(_ rings: [MapGeometry.Line]) -> CGPath {
        let path = CGMutablePath()
        for ring in rings {
            path.addLines(between: ring.map { CGPoint(x: origin.x + CGFloat($0.x) * scale, y: origin.y + CGFloat($0.y) * scale) })
            path.closeSubpath()
        }
        return path
    }

    /// A community at the front is a few points wide, so it gets some room around it.
    func region(at point: CGPoint, communities: some Sequence<RegionID>) -> RegionID? {
        let p = mapPoint(point), geometry = map.geometry
        if let hit = communities.first(where: { geometry.contains($0, p) }) { return hit }
        let near = communities.map { ($0, geometry.center(of: $0).distance(to: p)) }.min { $0.1 < $1.1 }
        if let near, near.1 * scale <= 6 { return near.0 }
        for oblast in map.catalog.oblasts where geometry.contains(oblast.id, p) {
            return map.catalog.children(of: oblast.id).first { geometry.contains($0, p) } ?? oblast.id
        }
        return nil
    }
}
