import Foundation

/// Which district a position is in. The answer never claims more than the position allows.
public enum LocatedRegion: Sendable, Equatable {
    case inside(RegionID)
    /// The circle of the error crosses a border. The most likely region is first.
    case near([RegionID])
    case outside
    /// The error is so large that naming regions would be a guess.
    case unclear
}

extension MapFile {
    /// Borders in the map file are simplified, so closer than this to one the side is not certain.
    static let borderError = 1500.0

    /// A raion, or a city that has none: alerts are declared for these and for their oblasts.
    public func locate(_ position: GeoPoint, accuracy metres: Double) -> LocatedRegion {
        let radius = max(metres, Self.borderError) / 1000 * geometry.projection.unitsPerKm(atLatitude: position.lat)
        let center = geometry.projection.point(position)
        var hits: [RegionID: Int] = [:], total = 0
        for share in [0, 0.5, 1.0] {
            for step in 0..<(share == 0 ? 1 : 16) {
                let angle = Double(step) / 16 * 2 * .pi
                total += 1
                if let region = region(at: MapPoint(x: center.x + radius * share * cos(angle), y: center.y + radius * share * sin(angle))) { hits[region, default: 0] += 1 }
            }
        }
        let own = region(at: center)
        let found = hits.keys.sorted { ($0 == own ? 1 : 0, hits[$0]!, $1.index) > ($1 == own ? 1 : 0, hits[$1]!, $0.index) }
        switch found.count {
        case 0: return .outside
        // The sea and the narrow cracks between regions belong to nobody. Another country does too.
        case 1: return own != nil || hits[found[0]]! * 2 > total ? .inside(found[0]) : .outside
        case 2...3: return .near(found)
        default: return .unclear
        }
    }

    private func region(at point: MapPoint) -> RegionID? {
        for oblast in catalog.oblasts where geometry.contains(oblast.id, point) {
            let raions = catalog.children(of: oblast.id).filter { catalog[$0].level == .raion }
            if raions.isEmpty { return oblast.id }
            if let raion = raions.first(where: { geometry.contains($0, point) }) { return raion }
        }
        return nil
    }
}
