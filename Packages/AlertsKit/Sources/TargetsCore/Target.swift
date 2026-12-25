import BaseCore
import Foundation

public enum TargetKind: String, Sendable, Hashable, CaseIterable {
    case uav, recon, fpv, missile, ballistic, kab, mig31k, unknown

    /// The limits of docs/TARGETS.md 3.2. Minutes, kilometres, km/h.
    struct Limits {
        /// How long and how far a mark may move after its last report. nil: it never moves.
        var movement: (minutes: Double, km: Double)?
        var speeds: ClosedRange<Double>
        /// How fast the circle grows when the speed is not known.
        var growth: Double
        var fadesAfter, leavesAfter: Double
    }

    var limits: Limits {
        switch self {
        case .uav: Limits(movement: (5, 15), speeds: 40...650, growth: 180, fadesAfter: 5, leavesAfter: 12)
        case .missile: Limits(movement: (2, 25), speeds: 300...4500, growth: 850, fadesAfter: 3, leavesAfter: 6)
        case .kab: Limits(movement: (1, 10), speeds: 300...1500, growth: 600, fadesAfter: 2, leavesAfter: 4)
        case .recon: Limits(speeds: 40...400, growth: 120, fadesAfter: 5, leavesAfter: 12)
        case .fpv: Limits(speeds: 10...250, growth: 60, fadesAfter: 5, leavesAfter: 10)
        // Any growth would cover the whole country within a minute.
        case .ballistic: Limits(speeds: 1000...9000, growth: 0, fadesAfter: 1.5, leavesAfter: 3)
        case .mig31k: Limits(speeds: 300...3000, growth: 0, fadesAfter: 10, leavesAfter: 30)
        case .unknown: Limits(speeds: 40...650, growth: 180, fadesAfter: 5, leavesAfter: 10)
        }
    }

    /// Fast targets are drawn larger and grouped less.
    public var isFast: Bool { [.missile, .ballistic, .kab, .mig31k].contains(self) }
}

/// One report about a target. It is not one aircraft and not a radar track.
public struct Target: Sendable, Equatable, Identifiable {
    public struct Velocity: Sendable, Equatable { public let bearing, speedKmh: Double }

    /// Checked place names only.
    public struct Place: Sendable, Equatable {
        /// A town or a district, as the service wrote it.
        public let name: String?
        /// The same district on our map.
        public let raion: Region?
        /// Only if the service named a real one.
        public let oblast: Region?
        public let isAtSea: Bool

        /// A town with its oblast. nil if the place is not known, or if it is the sea.
        public func title(in language: NameLanguage) -> String? {
            if isAtSea { return nil }
            let place = raion?.title(in: language) ?? name.map { language == .ukrainian ? $0 : Latin.name($0) }
            let parts = [place, oblast?.title(in: language)].compactMap(\.self)
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        }
    }

    public let id: String
    public let kind: TargetKind
    /// nil: only in the list.
    public let position: GeoPoint?
    /// The direction of the arrow. nil means unknown, it is never invented.
    public let heading: Double?
    public let velocity: Velocity?
    /// Lines between earlier reports, broken where a jump is impossible.
    public let trail: [[GeoPoint]]
    public let confirmedAt, updatedAt: Date?
    public internal(set) var firstSeen: Date
    public let uncertaintyKm: Double
    public internal(set) var isStale: Bool
    public let isAdvisory, isAreaOnly, isUnconfirmed, isLowConfidence: Bool
    /// The point is where the target is said to be going, not where it is.
    public let isDestination: Bool
    /// Size of a group in one report. Never summed: channels repeat each other.
    public let count, sourceCount: Int?
    public let place: Place
    let mayMove: Bool

    /// When the place was last reported. nil when the service gave no usable time.
    public var reportedAt: Date? { confirmedAt ?? updatedAt }
}

/// Where a target is drawn at one moment.
public struct Reckoned: Sendable, Equatable {
    public enum Phase: Sendable { case moving, held, `static`, fading, listOnly }
    public var phase: Phase
    public var position: GeoPoint?
    public var radiusKm: Double
    public var opacity: Double
    public var movedKm: Double
}

extension Target {
    public func age(at serverNow: Date) -> TimeInterval { max(0, serverNow.timeIntervalSince(reportedAt ?? firstSeen)) }

    /// A pure function of the record and the time, so sleep and missed timers cannot make it drift.
    public func reckoned(at serverNow: Date) -> Reckoned {
        let limits = kind.limits, minutes = age(at: serverNow) / 60
        let hidden = Reckoned(phase: .listOnly, position: nil, radiusKm: 0, opacity: 0, movedKm: 0)
        guard let position, minutes < limits.leavesAfter else { return hidden }

        var place = position, radius = uncertaintyKm + limits.growth * minutes / 60, moved = 0.0, isMoving = false
        if mayMove, !isStale, let velocity, let movement = limits.movement {
            let perMinute = velocity.speedKmh / 60
            let time = min(minutes, movement.minutes, movement.km / perMinute)
            moved = perMinute * time
            // 0.6 covers a course error of 35 degrees. After the last moment of movement it may be anywhere around.
            radius = uncertaintyKm + 0.6 * moved + perMinute * (minutes - time)
            place = position.moved(km: moved, bearing: velocity.bearing)
            isMoving = minutes <= time
        }
        // Such a circle covers several oblasts and says nothing.
        guard radius <= 100 else { return hidden }

        let fading = max(0, minutes - limits.fadesAfter) / (limits.leavesAfter - limits.fadesAfter)
        let opacity = min(1 - 0.65 * fading, isStale ? 0.5 : 1)
        let phase: Reckoned.Phase = isMoving ? .moving : fading > 0 || isStale ? .fading : moved > 0 ? .held : .static
        return Reckoned(phase: phase, position: place, radiusKm: radius, opacity: opacity, movedKm: moved)
    }
}

extension GeoPoint {
    /// The point at this distance and first bearing on a sphere.
    func moved(km: Double, bearing: Double) -> GeoPoint {
        guard km > 0 else { return self }
        let lat = self.lat * .pi / 180, beta = bearing * .pi / 180, delta = km / 6371
        let newLat = asin(sin(lat) * cos(delta) + cos(lat) * sin(delta) * cos(beta))
        let shift = atan2(sin(beta) * sin(delta) * cos(lat), cos(delta) - sin(lat) * sin(newLat))
        return GeoPoint(lat: newLat * 180 / .pi, lon: lon + shift * 180 / .pi)
    }

    func km(to other: GeoPoint) -> Double {
        let a = lat * .pi / 180, b = other.lat * .pi / 180, shift = (other.lon - lon) * .pi / 180
        let h = pow(sin((b - a) / 2), 2) + cos(a) * cos(b) * pow(sin(shift / 2), 2)
        return 2 * 6371 * asin(min(1, sqrt(h)))
    }
}
