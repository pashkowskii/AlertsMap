import BaseCore
import Foundation

public enum AlertLevel: Int, Comparable, Sendable {
    case yellow, red
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// What the alert is about. The order is the priority within one level.
public enum AlertThreat: Int, Comparable, Sendable, CaseIterable {
    case nuclear, chemical, ballistic, missiles, guidedBombs, mig31k, aircraft, drones, airDefence
    case artillery, urbanFighting, unspecified
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    init(wireThreat: String) {
        self = switch wireThreat {
        case "ballistic_missiles": .ballistic
        case "cruise_missiles", "unspecified_missiles": .missiles
        case "guided_aerial_bombs": .guidedBombs
        case "mig31k_departure": .mig31k
        case "tactic_aircraft_activity", "strategic_aircraft_activity": .aircraft
        case "drones": .drones
        case "air_defense": .airDefence
        default: .unspecified
        }
    }
}

/// One record of the answer that could be read.
public struct AlertRecord: Sendable, Equatable {
    public enum Place: Sendable, Equatable { case oblast, raion, hromada, city, other }
    public var id: String
    public var threats: [AlertThreat]
    /// nil when the server did not state a level we know.
    public var level: AlertLevel?
    public var place: Place
    public var placeName: String
    public var placeUID: Int?
    public var oblastName: String?
    public var raionName: String?
    /// True for the alerts of other countries, which the service also lists.
    public var isForeign: Bool
    public var startedAt: Date?
}

public struct AlertsPayload: Sendable, Equatable {
    public struct NotAlerts: Error {}
    public var records: [AlertRecord]
    /// Records that could not be read. Any of them makes the snapshot incomplete.
    public var rejectedCount: Int

    public init(records: [AlertRecord], rejectedCount: Int = 0) {
        self.records = records
        self.rejectedCount = rejectedCount
    }

    public init(json data: Data) throws {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else { throw NotAlerts() }
        // The list holds active alerts only, but a finished one must never look active.
        records = wire.alerts.compactMap(\.value).filter { $0.finished_at == nil }.map(AlertRecord.init)
        rejectedCount = wire.alerts.count { $0.value == nil }
    }

    private struct Wire: Decodable { let alerts: [Lossy<WireAlert>] }
}

/// A damaged element costs itself, not the whole list.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

private struct WireAlert: Decodable {
    struct Threat: Decodable { let threat_type: String; let level: String? }
    enum Keys: String, CodingKey {
        case id, location_title, location_type, location_uid, location_oblast, location_raion
        case started_at, finished_at, alert_type, alert_level, threats, country
    }
    let id, title: String
    let type, uid, oblast, raion, started_at, finished_at, kind, level, country: String?
    let threats: [Threat]

    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        func text(_ key: Keys) -> String? {
            if let value = try? box.decode(String.self, forKey: key) { return value.isEmpty ? nil : value }
            return (try? box.decode(Int.self, forKey: key)).map(String.init)
        }
        guard let id = text(.id), let title = text(.location_title) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "No id or place"))
        }
        self.id = id
        self.title = title
        type = text(.location_type)
        uid = text(.location_uid)
        oblast = text(.location_oblast)
        raion = text(.location_raion)
        started_at = text(.started_at)
        finished_at = text(.finished_at)
        kind = text(.alert_type)
        level = text(.alert_level)
        country = text(.country)
        threats = ((try? box.decode([Lossy<Threat>].self, forKey: .threats)) ?? []).compactMap(\.value)
    }
}

extension AlertRecord {
    fileprivate init(_ wire: WireAlert) {
        id = wire.id
        placeName = wire.title
        placeUID = wire.uid.flatMap(Int.init)
        oblastName = wire.oblast
        raionName = wire.raion
        startedAt = wire.started_at.flatMap(ServerDate.parse)
        isForeign = wire.country.map { !["ua", "ukraine", "україна"].contains($0.lowercased()) } ?? false
        level = switch wire.level { case "red": .red; case "yellow": .yellow; default: nil }
        place = switch wire.type { case "oblast": .oblast; case "raion": .raion; case "hromada": .hromada; case "city": .city; default: .other }
        threats = switch wire.kind {
        case "artillery_shelling": [.artillery]
        case "urban_fights": [.urbanFighting]
        case "chemical": [.chemical]
        case "nuclear": [.nuclear]
        case "air_raid": Self.airThreats(wire.threats, level: level)
        default: [.unspecified]
        }
    }

    /// A yellow alert is by definition the drone level, so it needs no list of threats.
    /// Threats of another level are left out: they belong to an earlier stage of the same alert.
    private static func airThreats(_ threats: [WireAlert.Threat], level: AlertLevel?) -> [AlertThreat] {
        let current = threats.filter { threat in
            guard let level else { return true }
            return threat.level == nil || threat.level == (level == .red ? "red" : "yellow")
        }
        let known = Set(current.map { AlertThreat(wireThreat: $0.threat_type) }).subtracting([.unspecified]).sorted()
        return known.isEmpty ? [level == .yellow ? .drones : .unspecified] : known
    }
}
