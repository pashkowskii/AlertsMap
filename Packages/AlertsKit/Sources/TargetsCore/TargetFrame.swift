import BaseCore
import Foundation

/// One message of the stream.
enum TargetFrame: Sendable, Equatable {
    case snapshot([Target], rejected: Int)
    case upsert(Target)
    case remove(id: String)
    case heartbeat
    /// Official alerts of their own, and everything invented later. alerts.in.ua is the only source of alerts.
    case ignored
}

/// Reads messages of NEPTUN. One bad record never costs the others, and texts written by people are not read at all.
struct TargetDecoder: Sendable {
    struct BadFrame: Error {}
    static let recordLimit = 2000

    private let catalog: RegionCatalog
    private let oblasts: [String: Region]

    init(catalog: RegionCatalog) {
        self.catalog = catalog
        oblasts = Dictionary(catalog.oblasts.flatMap { oblast in
            [oblast.name, oblast.title].map { (RegionCatalog.normalized($0), oblast) }
        }, uniquingKeysWith: { first, _ in first })
    }

    /// `clock` receives the server time of the frame, if it has one, and returns the best known server time.
    func frame(_ data: Data, clock: (TargetFrameTime) -> Date) throws(BadFrame) -> TargetFrame {
        guard let wire = try? JSONDecoder().decode(WireFrame.self, from: data) else { throw BadFrame() }
        let sentAt = wire.ts.flatMap(ServerDate.parse)
        switch wire.content {
        case .snapshot(let records, let unreadable):
            let now = clock(TargetFrameTime(sentAt: sentAt, isPrompt: true))
            let targets = records.compactMap { target($0, now: now) }
            return .snapshot(targets.map(\.target), rejected: unreadable + records.count - targets.count)
        case .upsert(let record):
            let now = clock(TargetFrameTime(sentAt: sentAt, isPrompt: false))
            guard let (target, isResolved) = target(record, now: now) else { throw BadFrame() }
            return isResolved ? .remove(id: target.id) : .upsert(target)
        case .remove(let id): return .remove(id: id)
        case .heartbeat:
            _ = clock(TargetFrameTime(sentAt: sentAt, isPrompt: true))
            return .heartbeat
        case .ignored: return .ignored
        }
    }

    struct Reply { var epoch: String?; var seq: Int?; var targets: [Target]; var rejected: Int }

    func reply(_ data: Data, clock: (Date?) -> Date) throws(BadFrame) -> Reply {
        guard let wire = try? JSONDecoder().decode(WireReply.self, from: data) else { throw BadFrame() }
        let now = clock(wire.serverTime.flatMap(ServerDate.parse))
        let targets = wire.threats.records.compactMap { target($0, now: now) }
        return Reply(epoch: wire.epoch, seq: wire.seq, targets: targets.filter { !$0.isResolved }.map(\.target),
                     rejected: wire.threats.unreadable + wire.threats.records.count - targets.count)
    }

    // MARK: Records

    func target(_ wire: WireTarget, now: Date) -> (target: Target, isResolved: Bool)? {
        guard let id = wire.id, WireFrame.isValid(id: id) else { return nil }
        let kind = wire.type.flatMap { TargetKind(rawValue: $0.lowercased()) } ?? .unknown
        let isApproximate = wire.positionQuality != "confirmed" || wire.isDestination, isUncertain = wire.lifecycle == "uncertain"
        let confirmedAt = time(wire.confirmedAt, now: now), updatedAt = time(wire.updatedAt, now: now)

        var uncertainty = wire.uncertaintyKm ?? 25
        if !(uncertainty > 0) { uncertainty = 25 }
        // The centre of a town is not better than 5 km.
        uncertainty = max(min(uncertainty, 300), isApproximate ? 25 : 5)

        let position = wire.areaOnly ? nil : Self.position(wire.lat, wire.lon)
        let velocity: Target.Velocity? = if let bearing = Self.degrees(wire.bearing), let speed = wire.speed, kind.limits.speeds.contains(speed) {
            Target.Velocity(bearing: bearing, speedKmh: speed)
        } else { nil }

        var heading = velocity?.bearing ?? Self.degrees(wire.heading)
        if let velocity, let other = Self.degrees(wire.heading), abs(remainder(other - velocity.bearing, 360)) > 60 { heading = nil }
        if position == nil || isApproximate || isUncertain || wire.seaLoiter { heading = nil }

        let oblast = Self.placeName(wire.region).flatMap { oblasts[RegionCatalog.normalized($0)] }
        let district = Self.placeName(wire.district)
        let name = wire.areaOnly || wire.isAtSea ? nil : Self.placeName(wire.locality) ?? district
        let place = Target.Place(
            name: name == oblast?.title ? nil : name,
            raion: name == nil || name != district ? nil : name.flatMap { catalog.raion(named: $0, in: oblast?.id) ?? catalog.raion(named: $0 + " район", in: oblast?.id) },
            oblast: oblast, isAtSea: wire.isAtSea && !wire.areaOnly
        )

        let isStale = wire.status != "active"
        let target = Target(
            id: id, kind: kind, position: position, heading: heading, velocity: velocity,
            trail: position == nil || isApproximate ? [] : trail(wire.trail, kind: kind, now: now),
            confirmedAt: confirmedAt, updatedAt: updatedAt, firstSeen: now, uncertaintyKm: uncertainty, isStale: isStale,
            isAdvisory: wire.advisory, isAreaOnly: wire.areaOnly, isUnconfirmed: isApproximate || isUncertain,
            isLowConfidence: wire.displayConfidence == "low", isDestination: wire.isDestination, count: wire.count.flatMap { (2...999).contains($0) ? $0 : nil },
            sourceCount: wire.sourceCount.flatMap { (1...999).contains($0) ? $0 : nil }, place: place,
            mayMove: kind.limits.movement != nil && velocity != nil && heading != nil && confirmedAt != nil && !wire.advisory && uncertainty <= 50
        )
        return (target, wire.status == "resolved")
    }

    /// Missing when it is nonsense or in the future: such a time would block all later updates.
    private func time(_ text: String?, now: Date) -> Date? {
        guard let date = text.flatMap(ServerDate.parse), date.timeIntervalSince1970 > 1_500_000_000,
              date.timeIntervalSince(now) <= 60 else { return nil }
        return date
    }

    /// Ukraine and the known launch areas. It catches 0,0 and swapped numbers.
    private static func position(_ lat: Double?, _ lon: Double?) -> GeoPoint? {
        guard let lat, let lon, (40...70).contains(lat), (15...60).contains(lon) else { return nil }
        return GeoPoint(lat: lat, lon: lon)
    }

    private static func degrees(_ value: Double?) -> Double? {
        guard let value, (0...360).contains(value) else { return nil }
        return value == 360 ? 0 : value
    }

    private func trail(_ points: [WireTarget.Point], kind: TargetKind, now: Date) -> [[GeoPoint]] {
        var segments: [[GeoPoint]] = [], segment: [GeoPoint] = [], last: (point: GeoPoint, time: Date)?
        for wire in points.suffix(24) {
            guard let point = Self.position(wire.lat, wire.lon), let time = time(wire.t, now: now) else { continue }
            if let last {
                let seconds = time.timeIntervalSince(last.time)
                if seconds < 0 { continue }
                let km = last.point.km(to: point)
                // Too fast for this type: the name of the place was read wrongly.
                if seconds > 1800 || km > kind.limits.speeds.upperBound * seconds / 3600 {
                    segments.append(segment)
                    segment = []
                }
            }
            segment.append(point)
            last = (point, time)
        }
        return (segments + [segment]).filter { $0.count > 1 }
    }

    /// Accepts or drops the whole name. Only invisible characters are removed.
    static func placeName(_ text: String?) -> String? {
        guard let text, text.utf8.count <= 800 else { return nil }
        var clean = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            if scalar.properties.isWhitespace { clean.append(" "); continue }
            switch scalar.properties.generalCategory {
            case .control, .format: continue
            case .uppercaseLetter, .lowercaseLetter: clean.append(scalar)
            default:
                guard " -–'’ʼ.()".unicodeScalars.contains(scalar) else { return nil }
                clean.append(scalar)
            }
        }
        let words = String(clean).split(separator: " ")
        let name = words.joined(separator: " "), lower = name.lowercased()
        guard (1...4).contains(words.count), name.count <= 40, name.contains(where: \.isLetter),
              // Text of the feed must never read like an official message.
              !["відбі", "тривог", "укрит"].contains(where: lower.contains) else { return nil }
        return name
    }
}

struct TargetFrameTime {
    var sentAt: Date?
    /// Sent the moment it was made, so it can set the clock.
    var isPrompt: Bool
}

// MARK: The JSON itself

struct WireFrame: Decodable {
    enum Content { case snapshot([WireTarget], unreadable: Int), upsert(WireTarget), remove(String), heartbeat, ignored }
    let ts: String?
    let content: Content

    private enum Keys: String, CodingKey { case type, ts, data }
    private struct Removal: Decodable { let id: String }
    private struct Snapshot: Decodable { let threats: WireTargets }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        ts = try? values.decode(String.self, forKey: .ts)
        switch try values.decode(String.self, forKey: .type) {
        case "snapshot":
            let threats = try values.decode(Snapshot.self, forKey: .data).threats
            content = .snapshot(threats.records, unreadable: threats.unreadable)
        case "upsert": content = .upsert(try values.decode(WireTarget.self, forKey: .data))
        case "remove":
            let id = try values.decode(Removal.self, forKey: .data).id
            guard Self.isValid(id: id) else { throw TargetDecoder.BadFrame() }
            content = .remove(id)
        case "heartbeat": content = .heartbeat
        default: content = .ignored
        }
    }

    static func isValid(id: String) -> Bool {
        (1...64).contains(id.utf8.count) && id.utf8.allSatisfy { byte in
            (48...58).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || [95, 46, 45].contains(byte)
        }
    }
}

struct WireReply: Decodable {
    let epoch: String?
    let seq: Int?
    let serverTime: String?
    let threats: WireTargets

    private enum Keys: String, CodingKey { case epoch, seq, serverTime, threats }
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        epoch = try? values.decode(String.self, forKey: .epoch)
        seq = try? values.decode(Int.self, forKey: .seq)
        serverTime = try? values.decode(String.self, forKey: .serverTime)
        threats = try values.decode(WireTargets.self, forKey: .threats)
    }
}

/// An array in which a bad element is only counted.
struct WireTargets: Decodable {
    private struct Element: Decodable {
        let record: WireTarget?
        init(from decoder: any Decoder) throws { record = try? WireTarget(from: decoder) }
    }
    var records: [WireTarget] = []
    var unreadable = 0

    init(from decoder: any Decoder) throws {
        var values = try decoder.unkeyedContainer()
        while !values.isAtEnd, records.count + unreadable < TargetDecoder.recordLimit {
            if let record = try values.decode(Element.self).record { records.append(record) } else { unreadable += 1 }
        }
    }
}

/// `title` and `explanationShort` are missing on purpose: what is not read cannot reach the screen.
struct WireTarget: Decodable {
    struct Point: Decodable {
        let lat, lon: Double?
        let t: String?
        private enum Keys: String, CodingKey { case lat, lon, t }
        init(from decoder: any Decoder) throws {
            let values = try? decoder.container(keyedBy: Keys.self)
            lat = try? values?.decode(Double.self, forKey: .lat)
            lon = try? values?.decode(Double.self, forKey: .lon)
            t = try? values?.decode(String.self, forKey: .t)
        }
    }

    let id, type, region, district, locality, confirmedAt, updatedAt, status, positionQuality, displayConfidence, lifecycle: String?
    let lat, lon, heading, bearing, speed, uncertaintyKm: Double?
    let sourceCount, count: Int?
    let advisory, areaOnly, isAtSea, seaLoiter, isDestination: Bool
    let trail: [Point]

    private enum Keys: String, CodingKey {
        case id, type, region, district, locality, confirmedAt, updatedAt, status, positionQuality, displayConfidence, confidenceLevel
        case lifecycle, lat, lon, heading, velocity, uncertaintyKm, sourceCount, count, advisory, areaOnly, sea, seaLoiter, trail, destination
    }
    private enum VelocityKeys: String, CodingKey { case bearingDeg, speedKmh }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        func text(_ key: Keys) -> String? { try? values.decode(String.self, forKey: key) }
        func number(_ key: Keys) -> Double? { try? values.decode(Double.self, forKey: key) }
        /// A limit of the service. If it cannot be read, it counts as present.
        func restriction(_ key: Keys) -> Bool {
            guard values.contains(key), (try? values.decodeNil(forKey: key)) != true else { return false }
            return (try? values.decode(Bool.self, forKey: key)) != false
        }
        id = text(.id)
        type = text(.type)
        region = text(.region)
        district = text(.district)
        locality = text(.locality)
        confirmedAt = text(.confirmedAt)
        updatedAt = text(.updatedAt)
        status = text(.status)
        positionQuality = text(.positionQuality)
        displayConfidence = text(.displayConfidence) ?? text(.confidenceLevel)
        lifecycle = text(.lifecycle)
        lat = number(.lat)
        lon = number(.lon)
        heading = number(.heading)
        let velocity = try? values.nestedContainer(keyedBy: VelocityKeys.self, forKey: .velocity)
        bearing = try? velocity?.decode(Double.self, forKey: .bearingDeg)
        speed = try? velocity?.decode(Double.self, forKey: .speedKmh)
        uncertaintyKm = number(.uncertaintyKm)
        sourceCount = try? values.decode(Int.self, forKey: .sourceCount)
        count = try? values.decode(Int.self, forKey: .count)
        advisory = (try? values.decode(Bool.self, forKey: .advisory)) == true
        areaOnly = restriction(.areaOnly)
        isAtSea = (try? values.decode(Bool.self, forKey: .sea)) == true
        seaLoiter = restriction(.seaLoiter)
        isDestination = restriction(.destination)
        trail = (try? values.decode([Point].self, forKey: .trail)) ?? []
    }
}
