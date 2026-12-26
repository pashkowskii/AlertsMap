import AlertsCore
import AppKit
import BaseCore
import SwiftUI
import Testing
@testable import TargetsCore
@testable import AlertsMap

private let detail: DetailFile = {
    let url = Bundle.main.url(forResource: "detail", withExtension: "bin")!
    return try! DetailFile(data: Data(contentsOf: url, options: .alwaysMapped), map: testMap)
}()

/// The large map as it is in its window.
@Suite(.serialized) struct BigMapPictures {
    private func model(home: String, language: AppLanguage, targets count: Int?, age: Double = 6, problem: FeedProblem? = nil, json: Data? = evening) -> BigMapModel {
        let alerts = AlertsModel(map: testMap, home: testMap.catalog.oblast(named: home)?.id, time: SyntheticAttack.time)
        let snapshot = json.flatMap { try? AlertsPayload(json: $0) }.map { AlertsSnapshot(payload: $0, catalog: testMap.catalog, now: eveningTime) }
        alerts.consume(AlertsReport(snapshot: snapshot, confirmedAt: .seconds(1000 - age), confirmedWall: eveningTime.addingTimeInterval(-age), problem: problem))
        let setup = Snapshots.setup(home: home)
        setup.preferences.language = language
        if count == nil { setup.preferences.showsTargets = false }
        let model = BigMapModel(alerts: alerts, setup: setup, file: detail, time: SyntheticAttack.time)
        model.isColumnOpen = true
        model.setVisible(true)
        if let count { model.consume(SyntheticAttack.snapshot(count: count)) }
        return model
    }

    private func save(_ model: BigMapModel, _ name: String, dark: Bool, size: CGSize = CGSize(width: 1512, height: 945), then: (BigMapModel) -> Void = { _ in }) async throws {
        model.isFullScreen = size.width > 1200
        let host = NSHostingView(rootView: BigMapView(model: model))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        then(model)
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(150))
            await model.map.finishPainting()
        }
        try await Picture.draw(host, name, dark: dark)
        window.contentView = nil
    }

    private func region(_ name: String) -> RegionID { testMap.catalog.oblast(named: name)!.id }

    @Test func attack() async throws {
        try await save(model(home: "м. Київ", language: .ukrainian, targets: 60), "map-country", dark: true)
        try await save(model(home: "м. Київ", language: .english, targets: 60), "en-map-country", dark: false)
        try await save(model(home: "Харківська область", language: .ukrainian, targets: 60), "map-oblast", dark: true) { $0.showHome() }
        try await save(model(home: "Харківська область", language: .english, targets: 60), "en-map-oblast", dark: false) { $0.showHome() }
        try await save(model(home: "м. Київ", language: .ukrainian, targets: 60), "map-chosen", dark: true) { model in
            model.choose(model.rows.first { $0.members.count == 1 && $0.kind == .uav }!.members)
            model.zoomToChosen()
        }
        try await save(model(home: "м. Київ", language: .english, targets: 60), "en-map-minimum", dark: false, size: CGSize(width: 900, height: 600)) { model in
            model.choose(model.rows.first { $0.members.count > 1 }!.members)
            model.zoomToChosen()
        }
    }

    @Test func states() async throws {
        try await save(model(home: "Харківська область", language: .ukrainian, targets: 0, age: 300, problem: .offline), "map-lost", dark: true, size: CGSize(width: 1180, height: 768))
        try await save(model(home: "Полтавська область", language: .ukrainian, targets: 0), "map-no-targets", dark: false, size: CGSize(width: 1180, height: 768))
        try await save(model(home: "Полтавська область", language: .english, targets: nil), "en-map-targets-off", dark: true, size: CGSize(width: 1180, height: 768)) { $0.showHome() }
        try await save(model(home: "м. Київ", language: .ukrainian, targets: 60), "map-folded", dark: false, size: CGSize(width: 1180, height: 768)) { $0.isColumnOpen = false }
    }

    /// The longest names of raions with the longest ages, next to an alert in a part of my region.
    @Test(arguments: Snapshots.looks) func longNames(dark: Bool, language: AppLanguage) async throws {
        let records = [("Одеська", "Білгород-Дністровський район", 46.19, 30.34, "uav", 290.0), ("Хмельницька", "Кам’янець-Подільський район", 48.68, 26.58, "recon", 620)].flatMap { oblast, raion, lat, lon, type, oldest in
            [20, oldest].map { age -> [String: Any] in
                let time = SyntheticAttack.now.addingTimeInterval(-age).ISO8601Format()
                return ["id": "SYNTHETIC-\(type)-\(age)", "type": type, "region": "\(oblast) область", "locality": raion, "lat": lat, "lon": lon, "updatedAt": time, "confirmedAt": time,
                        "status": "active", "uncertaintyKm": 45, "positionQuality": "confirmed", "lifecycle": "tracking"]
            }
        }
        let model = model(home: Snapshots.longOblast, language: language, targets: 0, json: try Snapshots.partAlert("yellow"))
        try await save(model, (language == .english ? "en-" : "") + "map-long-names", dark: dark, size: CGSize(width: 1180, height: 768)) { $0.consume(SyntheticAttack.snapshot(of: records)) }
        #expect(model.rows.map(\.members.count) == [2, 2])
    }

    @Test func choiceFollowsTheData() async throws {
        let model = model(home: "м. Київ", language: .english, targets: 60)
        let snapshot = SyntheticAttack.snapshot(count: 60)
        #expect(!model.rows.isEmpty && !model.withoutPoint.isEmpty)
        let row = try #require(model.rows.first { $0.members.count == 1 })
        model.choose(row.members)
        #expect(model.chosenMarker?.members.contains(row.id) == true)
        model.step(1)
        #expect(model.chosen == Set(model.rows[model.rows.firstIndex(of: row)! + 1].members))
        model.choose(row.members)

        // It has left the data: nothing stays chosen, and the window says so.
        var later = snapshot
        later.targets.removeAll { $0.id == row.id }
        model.consume(later)
        #expect(model.chosen.isEmpty && model.lostAt != nil)
    }

    /// The nearest to my region are first, and no text says how far they are.
    @Test func rows() throws {
        for language in [AppLanguage.ukrainian, .english] {
            let model = model(home: "м. Київ", language: language, targets: 60)
            let home = testMap.geometry.center(of: region("м. Київ"))
            let distances = model.rows.map { row in model.list.layout.markers.first { $0.id == row.id }!.center.distance(to: home) }
            #expect(distances == distances.sorted())
            for row in model.rows + model.withoutPoint {
                let numbers = row.spoken.components(separatedBy: language == .english ? " km" : " км").count - 1
                #expect(numbers <= 1, "\(row.spoken)")
                // A bare number of minutes would read like the time until the target arrives.
                let ends = language == .english ? [" ago", "just now", "time unknown"] : [" тому", "щойно", "час невідомий"]
                #expect(ends.contains(where: row.spoken.hasSuffix), "\(row.spoken)")
                if language == .english { #expect(!row.spoken.unicodeScalars.contains { (0x400...0x52F).contains($0.value) }, "\(row.spoken)") }
            }
        }
    }
}

@Suite struct PlaceNamerTests {
    private let namer = PlaceNamer(file: detail, map: testMap)

    private func target(_ lat: Double, _ lon: Double, error: Double, locality: String? = nil, region: String? = nil) throws -> Target {
        let now = SyntheticAttack.now
        var record: [String: Any] = ["id": "A", "type": "recon", "lat": lat, "lon": lon, "updatedAt": now.ISO8601Format(), "confirmedAt": now.ISO8601Format(), "status": "active", "uncertaintyKm": error,
                                     "positionQuality": "confirmed", "lifecycle": "tracking"]
        record["locality"] = locality
        record["region"] = region
        let data = try JSONSerialization.data(withJSONObject: ["type": "snapshot", "ts": now.ISO8601Format(), "data": ["threats": [record]]])
        guard case .snapshot(let targets, 0) = try TargetDecoder(catalog: testMap.catalog).frame(data, clock: { _ in now }) else { throw CancellationError() }
        return targets[0]
    }

    private func name(_ target: Target, _ language: AppLanguage = .english) -> PlaceNamer.Name { namer.name(of: [target], serverNow: SyntheticAttack.now, l10n: L10n(language)) }

    @Test func aLargerErrorNamesALargerTown() throws {
        // Next to Vasylkiv, south of Kyiv.
        let near = name(try target(50.19, 30.33, error: 5))
        #expect(near.title == "Vasylkiv" && near.isTown && near.detail == "Kyiv Oblast")
        #expect(detail.settlements[try #require(near.settlement)].name == "Васильків")
        let far = name(try target(50.19, 30.33, error: 45))
        #expect(!far.isTown && far.title.hasSuffix("Raion") && far.settlement == nil)
    }

    @Test func theNameOfTheServiceIsFirst() throws {
        let one = name(try target(50.19, 30.33, error: 25, locality: "Боярка", region: "Київська область"), .ukrainian)
        #expect(one.title == "Боярка" && one.isTown)
        #expect(detail.settlements[try #require(one.settlement)].name == "Боярка")
    }

    @Test func aNameFarFromTheMarkIsNotRepeated() throws {
        // The service says Lviv, its point is next to Vasylkiv.
        #expect(name(try target(50.19, 30.33, error: 5, locality: "Львів")).title == "Vasylkiv")
    }

    @Test func limits() {
        #expect([4.0, 5, 12, 15, 20, 25, 26].map(PlaceNamer.leastPopulation) == [5000, 5000, 15_000, 15_000, 50_000, 50_000, nil])
    }
}
