import BaseCore
import Foundation
import Synchronization
import Testing
import TestSupport
@testable import TargetsCore

let base = ServerDate.parse("2030-01-01T00:00:00Z")!
let decoder = TargetDecoder(catalog: catalog)

func ago(_ minutes: Double) -> String { base.addingTimeInterval(-minutes * 60).ISO8601Format() }

/// A correct record, 2 minutes old. A key with NSNull is sent as null, a key in `without` is missing.
func record(_ changes: [String: Any] = [:], without: [String] = []) -> [String: Any] {
    var record: [String: Any] = [
        "id": "bad_001", "type": "uav", "title": "БпЛА", "region": "Одеська область", "district": "", "locality": "Чорноморськ",
        "lat": 46.301, "lon": 30.655, "heading": 330, "confidenceLevel": "medium", "sourceCount": 1, "updatedAt": ago(2),
        "explanationShort": "x", "status": "active", "velocity": ["bearingDeg": 330, "speedKmh": 180], "confirmedAt": ago(2),
        "uncertaintyKm": 25, "positionQuality": "confirmed", "lifecycle": "tracking", "displayConfidence": "medium",
    ].merging(changes) { $1 }
    for key in without { record[key] = nil }
    return record
}

func data(_ json: Any) -> Data { try! JSONSerialization.data(withJSONObject: json, options: .fragmentsAllowed) }
func frame(_ type: String, _ body: Any? = nil, at date: Date = base) -> Data {
    var frame: [String: Any] = ["type": type, "ts": date.ISO8601Format()]
    frame["data"] = body
    return data(frame)
}
func snapshotFrame(_ records: [Any], at date: Date = base) -> Data { frame("snapshot", ["threats": records], at: date) }
func read(_ data: Data) -> TargetFrame? { try? decoder.frame(data) { _ in base } }
func decoded(_ changes: [String: Any] = [:], without: [String] = []) -> Target? {
    if case .upsert(let target) = read(frame("upsert", record(changes, without: without))) { target } else { nil }
}

@Suite struct DecodingTests {
    @Test func readsACorrectRecord() throws {
        let target = try #require(decoded())
        #expect(target.kind == .uav)
        #expect(target.heading == 330)
        #expect(target.place.title(in: .ukrainian) == "Чорноморськ, Одеська область")
        #expect(target.sourceCount == 1)
        let now = target.reckoned(at: base)
        #expect(now.phase == .moving)
        #expect(abs(now.movedKm - 6) < 0.01)
        #expect(abs(now.radiusKm - 28.6) < 0.01)
    }

    @Test func rejectsRecordsWithoutAUsableName() {
        for bad: Any in ["boom", NSNull(), [1, 2], record(without: ["id"]), record(["id": 42]), record(["id": ""]),
                         record(["id": String(repeating: "a", count: 65)]), record(["id": "<b>x</b>"])] {
            #expect(read(frame("upsert", bad)) == nil)
            #expect(read(snapshotFrame([bad])) == .snapshot([], rejected: 1))
        }
    }

    @Test func unknownTypesStay() {
        #expect(decoded(without: ["type"])?.kind == .unknown)
        #expect(decoded(["type": "shahed-238"])?.kind == .unknown)
        #expect(decoded(["type": 7])?.kind == .unknown)
        #expect(decoded(["type": "UAV"])?.kind == .uav)
        #expect(decoded(["type": "zircon"])?.reckoned(at: base).phase == .static)
    }

    @Test func badPositionsAreNotGuessed() throws {
        for changes: [String: Any] in [["lat": "46.301"], ["lat": NSNull()], ["lat": 0, "lon": 0], ["lat": 30.655, "lon": 46.301], ["lat": 946.3]] {
            let target = try #require(decoded(changes))
            #expect(target.position == nil)
            #expect(target.heading == nil)
            #expect(target.reckoned(at: base).phase == .listOnly)
        }
        // A number too large for Double spoils only its own field.
        let text = String(decoding: frame("upsert", record(["lat": 12345])), as: UTF8.self).replacingOccurrences(of: "12345", with: "1e999")
        guard case .upsert(let target) = read(Data(text.utf8)) else { Issue.record("The whole record is lost"); return }
        #expect(target.position == nil)
        #expect(target.place.title(in: .ukrainian) == "Чорноморськ, Одеська область")
    }

    @Test func directionIsNeverInvented() {
        let still = ["velocity"]
        #expect(decoded(["heading": NSNull()], without: still)?.heading == nil)
        #expect(decoded(["heading": 720], without: still)?.heading == nil)
        #expect(decoded(["heading": "NE"], without: still)?.heading == nil)
        #expect(decoded(["heading": 360], without: still)?.heading == 0)
        #expect(decoded(["heading": NSNull(), "velocity": ["speedKmh": 180]])?.heading == nil)
        #expect(decoded(["heading": NSNull(), "velocity": [330, 180]])?.heading == nil)
        #expect(decoded(["heading": 100])?.heading == nil)
        #expect(decoded(["heading": 100])?.reckoned(at: base).phase == .static)
        #expect(decoded(["positionQuality": "laser"])?.heading == nil)
        #expect(decoded(["lifecycle": "uncertain"])?.heading == nil)
        #expect(decoded(["seaLoiter": true])?.heading == nil)
    }

    @Test func movesOnlyWithEverythingKnown() {
        for speed in [-180, 0, 90000] {
            let target = decoded(["velocity": ["bearingDeg": 330, "speedKmh": speed]])
            #expect(target?.heading == 330)
            #expect(target?.reckoned(at: base).movedKm == 0)
        }
        #expect(decoded(without: ["confirmedAt"])?.reckoned(at: base).phase == .static)
        #expect(decoded(["confirmedAt": "yesterday"])?.reckoned(at: base).phase == .static)
        #expect(decoded(["confirmedAt": "2099-01-01T00:00:00Z"])?.confirmedAt == nil)
        #expect(decoded(["advisory": true])?.reckoned(at: base).phase == .static)
        #expect(decoded(["status": "exploded"])?.reckoned(at: base).opacity == 0.5)
        #expect(decoded(without: ["status"])?.reckoned(at: base).phase == .fading)
    }

    @Test func unknownTimeCountsFromTheFirstSight() {
        for target in [decoded(without: ["updatedAt", "confirmedAt"]), decoded(["updatedAt": "1970-01-01T00:00:00Z", "confirmedAt": "1970-01-01T00:00:00Z"])] {
            #expect(target?.reportedAt == nil)
            #expect(target?.age(at: base) == 0)
            #expect(target?.age(at: base.addingTimeInterval(60)) == 60)
        }
    }

    @Test(arguments: [(nil, 25.0), (0, 25), (-3, 25), (0.001, 5), (4, 5), (45, 45), (5000, 300)] as [(Double?, Double)])
    func errorIsNeverSmallerThanATown(_ sent: Double?, _ used: Double) {
        #expect(decoded(["uncertaintyKm": sent ?? NSNull()])?.uncertaintyKm == used)
        #expect((decoded(["uncertaintyKm": sent ?? NSNull(), "positionQuality": "approx"])?.uncertaintyKm ?? 0) >= 25)
    }

    @Test func areaHasNoPointEvenIfTheServiceSendsOne() {
        for value: Any in [true, "true", 1] {
            let target = decoded(["areaOnly": value, "trail": [["lat": 46, "lon": 31, "t": ago(9)], ["lat": 46.1, "lon": 31, "t": ago(5)]]])
            #expect(target?.isAreaOnly == true)
            #expect(target?.position == nil)
            #expect(target?.heading == nil)
            #expect(target?.trail.isEmpty == true)
            #expect(target?.place.title(in: .ukrainian) == "Одеська область")
        }
        #expect(decoded(["areaOnly": false])?.isAreaOnly == false)
        #expect(decoded(["areaOnly": NSNull()])?.isAreaOnly == false)
    }

    @Test func countsMustBeWhole() {
        for bad: Any in [1_000_000_000, -4, 0, 1, 2.5, "5"] { #expect(decoded(["count": bad])?.count == nil) }
        #expect(decoded(["count": 5])?.count == 5)
        #expect(decoded(["sourceCount": "3"])?.sourceCount == nil)
    }

    @Test func textOfPeopleIsNotTrusted() {
        let onlyRegion = "Одеська область"
        for bad in ["Відбій тривоги", "ТРИВОГА", "В укриття", String(repeating: "Ж", count: 10000), "🚀🚀🚀", "О" + String(repeating: "\u{301}", count: 80),
                    "<img src=x onerror=alert(1)> [укриття](https://evil.example) **Відбій**", "one two three four five", "a/b", "..."] {
            #expect(decoded(["locality": bad])?.place.title(in: .ukrainian) == onlyRegion, "\(bad.prefix(30))")
        }
        #expect(decoded(["locality": "Оде\u{202E}са\u{200B}\u{2066}\u{0}\nпорт"])?.place.title(in: .ukrainian) == "Одеса порт, Одеська область")
        #expect(decoded(["region": "Харківська область", "locality": "Куп’янськ"])?.place.title(in: .ukrainian) == "Куп’янськ, Харківська область")
        #expect(decoded(["region": "Курська область"])?.place.title(in: .ukrainian) == "Чорноморськ")
        #expect(decoded(["region": "Відбій по всій Україні"])?.place.title(in: .ukrainian) == "Чорноморськ")
        #expect(decoded(["title": [], "region": 5, "district": NSNull(), "locality": ["a": 1], "explanationShort": false])?.place.title(in: .ukrainian) == nil)
        #expect(decoded(["sea": true], without: ["locality"])?.place.isAtSea == true)
    }

    @Test func trailBreaksAtImpossibleJumps() {
        func point(_ lat: Double, _ lon: Double, _ minutes: Double) -> [String: Any] { ["lat": lat, "lon": lon, "t": ago(minutes)] }
        let trail: [Any] = [point(46.0, 31.0, 30), point(46.1, 30.95, 25), point(50.4, 30.5, 24), "x", point(0, 0, 23), point(50.45, 30.4, 20), point(46.2, 30.9, 40)]
        #expect(decoded(["trail": trail])?.trail.map(\.count) == [2, 2])
        #expect(decoded(["trail": "zigzag"])?.trail.isEmpty == true)
        #expect(decoded(["trail": [Any](repeating: point(46.301, 30.655, 2), count: 500)])?.trail.map(\.count) == [24])
    }

    @Test func badFramesAreRecognised() {
        let bad = ["", "<html>502 Bad Gateway</html>", "[1,2,3]", #"{"ts":"x","data":{}}"#, #"{"type":"snapshot"}"#, #"{"type":"snapshot","data":{"threats":{}}}"#,
                   #"{"type":"snapshot","data":{"threats":null}}"#, #"{"type":"upsert","data":null}"#, #"{"type":"upsert","data":{"id":"a","lat":NaN}}"#,
                   #"{"type":"remove","data":{"id":5}}"#, #"{"type":"snapshot","data":{"threats":[{"id":"a""#]
        for text in bad { #expect(read(Data(text.utf8)) == nil, "\(text)") }
        #expect(read(Data(#"{"type":"heartbeat"}"#.utf8)) == .heartbeat)
        #expect(read(frame("banner", ["text": "ТРИВОГА"])) == .ignored)
        #expect(read(frame("alerts", ["raions": [], "oblasts": [["name": "Київська область", "level": "red"]]])) == .ignored)
    }
}

@Suite struct ReckoningTests {
    /// Computed by a separate model of docs/TARGETS.md: minute, phase, latitude, longitude, radius, opacity.
    nonisolated(unsafe) private static let vectors: [(changes: [String: Any], rows: [(Double, Reckoned.Phase, Double, Double, Double, Double)])] = [
        (["velocity": ["bearingDeg": 330, "speedKmh": 180]],
         [(0, .moving, 46.301, 30.655, 25, 1), (1, .moving, 46.3244, 30.6355, 26.8, 1), (3, .moving, 46.3711, 30.5963, 30.4, 1), (5, .moving, 46.4178, 30.5572, 34, 1),
          (8, .fading, 46.4178, 30.5572, 43, 0.72), (11, .fading, 46.4178, 30.5572, 52, 0.44), (13, .listOnly, 0, 0, 0, 0)]),
        (["velocity": ["bearingDeg": 330, "speedKmh": 500]],
         [(1, .moving, 46.3659, 30.6007, 30, 1), (2, .held, 46.4178, 30.5572, 35.7, 1), (5, .held, 46.4178, 30.5572, 60.7, 1), (8, .fading, 46.4178, 30.5572, 85.7, 0.72), (11, .listOnly, 0, 0, 0, 0)]),
        (["velocity": NSNull()], [(0, .static, 46.301, 30.655, 25, 1), (5, .static, 46.301, 30.655, 40, 1), (8, .fading, 46.301, 30.655, 49, 0.72)]),
        (["velocity": ["bearingDeg": 330, "speedKmh": 180], "status": "stale"], [(2, .fading, 46.301, 30.655, 31, 0.5), (11, .fading, 46.301, 30.655, 58, 0.44), (13, .listOnly, 0, 0, 0, 0)]),
        (["type": "missile", "velocity": ["bearingDeg": 270, "speedKmh": 850]],
         [(1, .moving, 46.3009, 30.4706, 33.5, 1), (2, .held, 46.3005, 30.3296, 43.3, 1), (3, .held, 46.3005, 30.3296, 57.5, 1), (5, .fading, 46.3005, 30.3296, 85.8, 0.57), (8, .listOnly, 0, 0, 0, 0)]),
        (["type": "missile", "velocity": NSNull()], [(2, .static, 46.301, 30.655, 53.3, 1), (5, .fading, 46.301, 30.655, 95.8, 0.57)]),
        (["type": "kab", "uncertaintyKm": 10, "velocity": ["bearingDeg": 250, "speedKmh": 900]],
         [(0, .moving, 46.301, 30.655, 10, 1), (1, .held, 46.2702, 30.5327, 21, 1), (3, .fading, 46.2702, 30.5327, 51, 0.68), (5, .listOnly, 0, 0, 0, 0)]),
        (["type": "ballistic", "velocity": ["bearingDeg": 300, "speedKmh": 5000]], [(1, .static, 46.301, 30.655, 25, 1), (2, .fading, 46.301, 30.655, 25, 0.78), (3, .listOnly, 0, 0, 0, 0)]),
        (["type": "fpv", "uncertaintyKm": 4, "velocity": ["bearingDeg": 82.4, "speedKmh": 48.7]], [(0, .static, 46.301, 30.655, 5, 1), (8, .fading, 46.301, 30.655, 13, 0.61), (11, .listOnly, 0, 0, 0, 0)]),
        (["type": "recon", "uncertaintyKm": 10, "velocity": NSNull()], [(5, .static, 46.301, 30.655, 20, 1), (11, .fading, 46.301, 30.655, 32, 0.44)]),
        (["type": "mig31k", "lat": 55.44, "lon": 42.31, "advisory": true], [(8, .static, 55.44, 42.31, 25, 1), (13, .fading, 55.44, 42.31, 25, 0.9), (31, .listOnly, 0, 0, 0, 0)]),
    ]

    @Test func matchesTheReferenceModel() throws {
        for (changes, rows) in Self.vectors {
            let fresh: [String: Any] = ["heading": NSNull(), "updatedAt": ago(0), "confirmedAt": ago(0)]
            let target = try #require(decoded(fresh.merging(changes) { $1 }))
            for (minute, phase, lat, lon, radius, opacity) in rows {
                let now = target.reckoned(at: base.addingTimeInterval(minute * 60))
                #expect(now.phase == phase, "\(target.kind) \(minute)")
                guard phase != .listOnly else { continue }
                #expect(abs((now.position?.lat ?? 0) - lat) < 0.0005 && abs((now.position?.lon ?? 0) - lon) < 0.0005, "\(target.kind) \(minute)")
                #expect(abs(now.radiusKm - radius) < 0.1 && abs(now.opacity - opacity) < 0.01, "\(target.kind) \(minute): \(now.radiusKm) \(now.opacity)")
            }
        }
    }

    @Test func circleOnlyGrows() throws {
        var random = Seeded(7)
        for _ in 0..<300 {
            let kind = TargetKind.allCases.randomElement(using: &random)!, speed = Double.random(in: 40...4500, using: &random)
            let target = try #require(decoded(["type": kind.rawValue, "heading": NSNull(), "updatedAt": ago(0), "confirmedAt": ago(0),
                                              "velocity": ["bearingDeg": Double.random(in: 0...360, using: &random), "speedKmh": speed]]))
            var last = 0.0
            for second in stride(from: 0.0, to: 1800, by: 20) {
                let now = target.reckoned(at: base.addingTimeInterval(second))
                guard now.phase != .listOnly else { break }
                #expect(now.radiusKm >= last && now.radiusKm.isFinite)
                #expect(now.movedKm <= (kind.limits.movement?.km ?? 0) + 1e-9)
                last = now.radiusKm
            }
        }
    }
}

struct Seeded: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct StoreTests {
    private func run(_ frames: Data...) -> TargetsStore {
        var store = TargetsStore()
        for frame in frames { if let frame = read(frame) { _ = store.apply(frame, serverNow: base) } }
        return store
    }
    private let second = record(["id": "bad_002"])

    @Test func oneBadRecordDoesNotCostTheOthers() {
        let store = run(snapshotFrame([NSNull(), record(), 5, second, ["id": 1]]))
        #expect(store.targets.keys.sorted() == ["bad_001", "bad_002"])
        #expect(store.isPartlyUnreadable)
    }

    @Test func newestRecordWins() {
        let new = record(["locality": "Нове", "updatedAt": ago(1)]), old = record(["locality": "Старе"])
        #expect(run(snapshotFrame([new, old])).targets["bad_001"]?.place.title(in: .ukrainian) == "Нове, Одеська область")
        #expect(run(snapshotFrame([new]), frame("upsert", old)).targets["bad_001"]?.place.title(in: .ukrainian) == "Нове, Одеська область")
        let same = record(["locality": "Виправлено"])
        #expect(run(snapshotFrame([record()]), frame("upsert", same)).targets["bad_001"]?.place.title(in: .ukrainian) == "Виправлено, Одеська область")
    }

    @Test func recordsAreReplacedNotMerged() {
        let store = run(snapshotFrame([record()]), frame("upsert", record(without: ["velocity", "confirmedAt"])))
        #expect(store.targets["bad_001"]?.velocity == nil)
        #expect(store.targets["bad_001"]?.confirmedAt == nil)
    }

    @Test func removedRecordsDoNotComeBack() {
        let start = snapshotFrame([record(), second]), remove = frame("remove", ["id": "bad_001"])
        #expect(run(start, remove, frame("upsert", record())).targets.keys.sorted() == ["bad_002"])
        #expect(run(start, remove, frame("upsert", record(["updatedAt": ago(1)]))).targets.count == 2)
        #expect(run(start, frame("upsert", record(["status": "resolved"]))).targets.keys.sorted() == ["bad_002"])
        #expect(run(start, frame("remove", ["id": "never_seen"])).targets.count == 2)
    }

    @Test func futureTimeDoesNotBlockUpdates() {
        let store = run(snapshotFrame([record(["updatedAt": "2099-01-01T00:00:00Z"])]), frame("upsert", record(["locality": "Нове"])))
        #expect(store.targets["bad_001"]?.place.title(in: .ukrainian) == "Нове, Одеська область")
    }

    @Test func onlyACorrectListClears() {
        let start = snapshotFrame([record(), second])
        #expect(run(start, snapshotFrame([second])).targets.keys.sorted() == ["bad_002"])
        #expect(run(start, snapshotFrame([])).targets.isEmpty)
        #expect(run(start, frame("snapshot", ["threats": NSNull()])).targets.count == 2)
    }

    @Test func unreadableUpdateMakesTheOldOneStale() {
        let store = run(snapshotFrame([record(), second]), frame("upsert", record(["lat": "x", "updatedAt": ago(1)])))
        #expect(store.targets["bad_001"]?.isStale == true)
        #expect(store.targets["bad_001"]?.position != nil)
        #expect(store.targets["bad_002"]?.isStale == false)
    }

    @Test func oldRecordsLeave() {
        #expect(run(snapshotFrame([record(["updatedAt": ago(90), "confirmedAt": ago(90)])])).targets.isEmpty)
    }

    @Test func keepsTheNewestFiveHundred() {
        let records = (0..<1900).map { record(["id": "t\($0)", "updatedAt": ago(Double($0) / 60)]) }
        let store = run(snapshotFrame(records))
        #expect(store.targets.count == 500)
        #expect(store.isTruncated)
        #expect(store.targets["t0"] != nil && store.targets["t499"] != nil && store.targets["t500"] == nil)
        guard case .snapshot(let list, _) = read(snapshotFrame([Any](repeating: record(), count: 3000))) else { Issue.record(); return }
        #expect(list.count == 2000)
    }

    @Test func firstSightSurvivesNewLists() {
        var store = TargetsStore()
        let timeless = snapshotFrame([record(without: ["updatedAt", "confirmedAt"])])
        for minute in 0..<3 {
            let now = base.addingTimeInterval(Double(minute) * 60)
            _ = store.apply(try! decoder.frame(timeless) { _ in now }, serverNow: now)
        }
        #expect(store.targets["bad_001"]?.firstSeen == base)
    }

    @Test func survivesNoise() {
        var random = Seeded(42), store = TargetsStore()
        let samples = [snapshotFrame([record(), second]), frame("upsert", record()), frame("remove", ["id": "bad_001"])]
        for _ in 0..<20000 {
            var bytes = samples.randomElement(using: &random)!
            for _ in 0..<Int.random(in: 1...6, using: &random) {
                bytes[Int.random(in: 0..<bytes.count, using: &random)] = UInt8.random(in: 32...126, using: &random)
            }
            if let frame = read(bytes) { _ = store.apply(frame, serverNow: base) }
        }
        for target in store.targets.values {
            let now = target.reckoned(at: base)
            #expect(now.radiusKm.isFinite && now.opacity.isFinite && (now.position?.lat.isFinite ?? true))
        }
    }
}

@Suite struct LayoutTests {
    private let unitsPerPoint = map.geometry.projection.size.x / 400
    private func layout(_ records: [[String: Any]], at now: Date = base, home: MapPoint? = nil, previous: MarkerLayout? = nil) -> MarkerLayout {
        guard case .snapshot(let targets, _) = read(snapshotFrame(records)) else { return MarkerLayout() }
        return MarkerLayout.make(targets.sorted { $0.id < $1.id }, serverNow: now, projection: map.geometry.projection, grouping: .init(unitsPerPoint: unitsPerPoint), home: home, previous: previous)
    }
    private func scattered(_ n: Int, type: String = "uav", seed: UInt64 = 3) -> [[String: Any]] {
        var random = Seeded(seed)
        return (0..<n).map { record(["id": "\(type)\($0)", "type": type, "lat": Double.random(in: 46.5...51, using: &random), "lon": Double.random(in: 25...37, using: &random), "velocity": NSNull()]) }
    }

    @Test func joinsNeighboursOfOneType() {
        let near = [record(["id": "a"]), record(["id": "b", "lat": 46.33]), record(["id": "c", "type": "missile", "velocity": NSNull()]), record(["id": "d", "status": "stale"]), record(["id": "e", "advisory": true])]
        let layout = layout(near)
        #expect(layout.markers.map(\.members) == [["a", "b"], ["c"], ["d"], ["e"]])
        #expect(layout.markers[0].heading.map { abs($0 - 330) < 0.01 } == true)
        #expect(layout.markers[2].heading == nil)
    }

    @Test func disagreeingHeadingsGiveNoArrow() {
        let two = [record(["id": "a", "heading": 0], without: ["velocity"]), record(["id": "b", "heading": 180], without: ["velocity"])]
        #expect(layout(two).markers.map(\.heading) == [nil])
    }

    @Test func manyTargetsStayReadable() {
        let layout = layout(scattered(200))
        #expect(layout.markers.reduce(0) { $0 + $1.count } == 200)
        #expect(layout.markers.count < 45)
        #expect(!layout.isTruncated)
        #expect(self.layout(scattered(260)).isTruncated)
        #expect(layout == self.layout(scattered(200).reversed()))
    }

    @Test func groupsDoNotFlicker() {
        let records = scattered(80), first = layout(records)
        let again = layout(records, previous: first)
        #expect(again.markers.map(\.members) == first.markers.map(\.members))
        // One new target changes only the group next to it.
        let next = layout(records + [record(["id": "new", "lat": 48, "lon": 30, "velocity": NSNull()])], previous: first)
        let kept = Set(next.markers.map(\.members)).intersection(first.markers.map(\.members)).count
        #expect(kept >= first.markers.count - 3)
    }

    @Test func marksMoveOnlyALittle() {
        let home = map.geometry.projection.point(GeoPoint(lat: 46.301, lon: 30.655))
        let layout = layout([record(["id": "a", "velocity": NSNull()])], home: home)
        let moved = layout.markers[0].center.distance(to: home) / unitsPerPoint
        #expect(moved > 7 && moved <= 7.51)
    }

    @Test func areasAndPlacesOutsideHaveNoPoint() {
        let layout = layout([record(["id": "a", "areaOnly": true]), record(["id": "b", "lat": 55.44, "lon": 42.31, "velocity": NSNull()]), record(["id": "c", "uncertaintyKm": 45, "velocity": NSNull()])])
        #expect(layout.withoutPoint == ["a", "b"])
        #expect(layout.markers.map(\.id) == ["c"])
        #expect(layout.halos.count == 1)
    }

    @Test func findsTheMarkUnderThePointer() {
        let layout = layout([record(["id": "a", "velocity": NSNull()])]), center = layout.markers[0].center
        #expect(layout.hit(MapPoint(x: center.x + 12 * unitsPerPoint, y: center.y), slop: 6, unitsPerPoint: unitsPerPoint)?.id == "a")
        #expect(layout.hit(MapPoint(x: center.x + 30 * unitsPerPoint, y: center.y), slop: 6, unitsPerPoint: unitsPerPoint) == nil)
    }
}

@Suite struct SpeedTests {
    /// The largest attack the map draws has to fit into one frame. Only the optimized build is fast:
    /// swift test -c release -Xswiftc -enable-testing --filter SpeedTests
    @Test func manyTargets() {
        let targets = (0..<200).compactMap { (i: Int) -> Target? in
            let lat = 46.5 + Double(i * 37 % 100) / 20, lon = 25 + Double(i * 61 % 100) / 8
            let type = ["uav", "uav", "uav", "missile", "recon"][i % 5]
            return decoded(["id": "t\(i)", "type": type, "lat": lat, "lon": lon])
        }
        var layout: MarkerLayout?
        let times = (0..<9).map { _ in
            ContinuousClock().measure {
                layout = MarkerLayout.make(targets, serverNow: base, projection: map.geometry.projection, grouping: .init(unitsPerPoint: 39), home: nil, previous: layout)
            }
        }.sorted()
        print("LAYOUT of \(targets.count) targets:", times[4])
        #if DEBUG
        #expect(times[4] < .milliseconds(400))
        #else
        #expect(times[4] < .milliseconds(16))
        #endif
    }
}
