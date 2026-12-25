import BaseCore
import Foundation
import TestSupport
@testable import AlertsCore

let evening = try! Data(contentsOf: Bundle.module.url(forResource: "Fixtures/evening", withExtension: "json")!)
let now = ServerDate.parse("2026-12-24T17:41:00Z")!

func id(_ key: String) -> RegionID { catalog.region(forKey: key)!.id }

/// One record as the server writes it.
func wire(
    _ title: String, type: String = "raion", uid: Int? = nil, oblast: String? = nil, raion: String? = nil,
    kind: String = "air_raid", level: String? = "red", threats: [(String, String)] = [], minutesAgo: Double = 10, id: Int = .random(in: 1...1_000_000_000)
) -> [String: Any] {
    var record: [String: Any] = [
        "id": id, "location_title": title, "location_type": type, "alert_type": kind, "finished_at": NSNull(),
        "started_at": now.addingTimeInterval(-minutesAgo * 60).ISO8601Format(),
    ]
    record["location_uid"] = uid.map(String.init)
    record["location_oblast"] = oblast
    record["location_raion"] = raion
    record["alert_level"] = level
    record["threats"] = threats.map { ["id": 1, "threat_type": $0.0, "level": $0.1, "started_at": now.ISO8601Format()] as [String: Any] }
    return record
}

func json(_ records: [Any]) -> Data { try! JSONSerialization.data(withJSONObject: ["alerts": records]) }
func snapshot(_ records: [Any]) -> AlertsSnapshot { AlertsSnapshot(payload: try! AlertsPayload(json: json(records)), catalog: catalog, now: now) }
