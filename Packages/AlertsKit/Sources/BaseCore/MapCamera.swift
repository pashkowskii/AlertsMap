import Foundation

/// Which part of the map a window shows. Points of the window, y grows downwards.
public struct MapCamera: Sendable, Equatable {
    /// The names people give to these scales: the whole country, an oblast, a town.
    public enum Level: Int, Sendable { case country, oblast, town }

    /// The middle of the part of the window that nothing covers.
    public var center: MapPoint
    public var unitsPerPoint: Double
    public private(set) var size = MapPoint(x: 1, y: 1)
    /// The width of the column on the left that covers the map.
    public private(set) var covered = 0.0
    let projection: MapProjection

    public init(projection: MapProjection) {
        self.projection = projection
        center = MapPoint(x: projection.size.x / 2, y: projection.size.y / 2)
        unitsPerPoint = projection.size.x / 1000
        unitsPerPoint = fitting
    }

    // MARK: Scale

    /// Metres on the ground in one point, at 49° north. The whole country has one number, so moving north does not change what is drawn.
    public var metresPerPoint: Double {
        get { unitsPerPoint / projection.unitsPerKm(atLatitude: 49) * 1000 }
        set { unitsPerPoint = newValue / 1000 * projection.unitsPerKm(atLatitude: 49) }
    }
    /// Closer the reports of targets would look more exact than they are.
    public static let closest = 50.0
    public static let oblastFrom = 500.0, townFrom = 125.0
    public var level: Level { metresPerPoint > Self.oblastFrom ? .country : metresPerPoint > Self.townFrom ? .oblast : .town }

    /// The whole country with a small margin.
    private var fitting: Double {
        let room = (max(size.x - covered - 48, 100), max(size.y - 80, 100))
        return max(projection.size.x / room.0, projection.size.y / room.1)
    }
    private var closestUnits: Double { Self.closest / 1000 * projection.unitsPerKm(atLatitude: 49) }

    // MARK: Points

    private var middle: MapPoint { MapPoint(x: covered + (size.x - covered) / 2, y: size.y / 2) }
    public func point(_ p: MapPoint) -> MapPoint {
        MapPoint(x: middle.x + (p.x - center.x) / unitsPerPoint, y: middle.y + (p.y - center.y) / unitsPerPoint)
    }
    public func mapPoint(_ p: MapPoint) -> MapPoint {
        MapPoint(x: center.x + (p.x - middle.x) * unitsPerPoint, y: center.y + (p.y - middle.y) * unitsPerPoint)
    }

    // MARK: Moving

    /// Keeps the centre and the scale.
    public mutating func resize(_ size: MapPoint, covered: Double) {
        let wasFitting = isFitting
        self.size = MapPoint(x: max(size.x, 1), y: max(size.y, 1))
        self.covered = min(max(covered, 0), self.size.x / 2)
        if wasFitting { showCountry() } else { limit() }
    }

    public var isFitting: Bool { unitsPerPoint >= fitting * 0.999 }

    public mutating func showCountry() {
        unitsPerPoint = fitting
        center = MapPoint(x: projection.size.x / 2, y: projection.size.y / 2)
    }

    public mutating func move(byX x: Double, y: Double) {
        center.x -= x * unitsPerPoint
        center.y -= y * unitsPerPoint
        limit()
    }

    /// Zooms in with a factor above one. The place under `anchor` stays where it is.
    public mutating func zoom(by factor: Double, at anchor: MapPoint? = nil) {
        guard factor.isFinite, factor > 0 else { return }
        let anchor = anchor ?? middle, fixed = mapPoint(anchor)
        unitsPerPoint = min(max(unitsPerPoint / factor, closestUnits), fitting)
        let now = mapPoint(anchor)
        center.x += fixed.x - now.x
        center.y += fixed.y - now.y
        limit()
    }

    /// Shows this box with some room around it.
    public mutating func show(_ box: MapBox) {
        let room = (max(size.x - covered - 120, 100), max(size.y - 160, 100))
        unitsPerPoint = min(max(max(box.maxX - box.minX, 1) / room.0, max(box.maxY - box.minY, 1) / room.1, closestUnits), fitting)
        center = box.center
        limit()
    }

    /// A circle becomes about half as high as the window.
    public mutating func show(center: MapPoint, radius: Double) {
        unitsPerPoint = min(max(radius * 4 / size.y, closestUnits), fitting)
        self.center = center
        limit()
    }

    /// The smallest move that shows this point, away from the edges.
    public mutating func reveal(_ p: MapPoint, margin: Double = 90) {
        let at = point(p)
        let x = min(max(at.x, covered + margin), max(size.x - margin, covered + margin)), y = min(max(at.y, margin), max(size.y - margin, margin))
        if x != at.x || y != at.y { move(byX: x - at.x, y: y - at.y) }
    }

    /// The middle of the window never leaves the country, and at the smallest scale the country stays in the middle.
    private mutating func limit() {
        unitsPerPoint = min(max(unitsPerPoint, closestUnits), fitting)
        let share = min(1, (fitting / unitsPerPoint - 1) / 0.6), half = MapPoint(x: projection.size.x / 2, y: projection.size.y / 2)
        center.x = min(max(center.x, half.x * (1 - share)), half.x * (1 + share))
        center.y = min(max(center.y, half.y * (1 - share)), half.y * (1 + share))
    }

    /// Between two cameras, evenly for the eye.
    public static func between(_ a: MapCamera, _ b: MapCamera, _ t: Double) -> MapCamera {
        guard t > 0 else { return a }
        guard t < 1 else { return b }
        var result = b
        let ratio = b.unitsPerPoint / a.unitsPerPoint
        result.unitsPerPoint = a.unitsPerPoint * pow(ratio, t)
        // The centre follows the scale, so the target does not run out of the window on the way.
        let share = abs(ratio - 1) < 0.001 ? t : (1 - pow(ratio, t)) / (1 - ratio)
        result.center = MapPoint(x: a.center.x + (b.center.x - a.center.x) * share, y: a.center.y + (b.center.y - a.center.y) * share)
        return result
    }

    /// A round number of kilometres for the bar in the corner, and its length in points at the middle of the window.
    public func scaleBar(longest: Double) -> (kilometres: Int, points: Double) {
        let pointsPerKm = projection.unitsPerKm(atLatitude: projection.latitude(atY: center.y)) / unitsPerPoint
        let kilometres = [500, 200, 100, 50, 20, 10, 5, 2, 1].first { Double($0) * pointsPerKm <= longest } ?? 1
        return (kilometres, Double(kilometres) * pointsPerKm)
    }
}
