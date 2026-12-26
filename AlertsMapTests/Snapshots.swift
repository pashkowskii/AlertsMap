import AlertsCore
import AppKit
import BaseCore
import SwiftUI
import Testing
@testable import TargetsCore
@testable import AlertsMap

/// Draws the real views into build/snapshots, to be looked at by a person.
enum Picture {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    static func save(_ view: some View, _ name: String, dark: Bool, settle: Duration = .milliseconds(50)) async throws {
        let backdrop = dark ? Color(white: 0.13) : Color(white: 0.93)
        let host = NSHostingView(rootView: view.padding(13).background(backdrop).fixedSize())
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: settle)
        try await draw(host, name, dark: dark)
    }

    static func draw(_ host: NSView, _ name: String, dark: Bool) async throws {
        host.window?.displayIfNeeded()
        CATransaction.flush()
        let size = host.bounds.size, scale = 2.0
        let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: scale, y: scale)
        let layer = try #require(host.layer)
        if host.isFlipped { context.translateBy(x: 0, y: size.height); context.scaleBy(x: 1, y: -1) }
        layer.render(in: context)
        let folder = root.appending(path: "build/snapshots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: folder.appending(path: "\(name)-\(dark ? "dark" : "light").png"))
    }
}

let testMap = AppController.loadMap()
let testShapes = MapShapes(map: testMap)
let evening = try! Data(contentsOf: Picture.root.appending(path: "Packages/AlertsKit/Tests/AlertsCoreTests/Fixtures/evening.json"))
nonisolated let eveningTime = ServerDate.parse("2026-12-24T17:41:00Z")!

@Suite(.serialized) struct Snapshots {
    /// Every page in both languages. The names of the English pictures start with "en-".
    nonisolated static let looks: [(Bool, AppLanguage)] = [(true, .ukrainian), (false, .ukrainian), (true, .english), (false, .english)]
    private static var language = AppLanguage.ukrainian
    private func save(_ view: some View, _ name: String, dark: Bool, settle: Duration = .milliseconds(50)) async throws {
        try await Picture.save(view, (Self.language == .english ? "en-" : "") + name, dark: dark, settle: settle)
    }

    private func model(_ json: Data?, home: String, age: Double = 6, problem: FeedProblem? = nil) -> (AlertsModel, PanelState) {
        let time = TimeSource(uptime: { .seconds(1000) }, wall: { eveningTime }, sleep: { _, _ in try await Task.sleep(for: .seconds(3600)) })
        let model = AlertsModel(map: testMap, home: testMap.catalog.region(forKey: home)?.id ?? testMap.catalog.oblast(named: home)?.id, time: time)
        let snapshot = json.flatMap { try? AlertsPayload(json: $0) }.map { AlertsSnapshot(payload: $0, catalog: testMap.catalog, now: eveningTime) }
        model.consume(AlertsReport(snapshot: snapshot, confirmedAt: snapshot == nil ? nil : .seconds(1000 - age),
                                   confirmedWall: snapshot == nil ? nil : eveningTime.addingTimeInterval(-age), problem: problem))
        let state = PanelState()
        state.now = eveningTime
        return (model, state)
    }

    @Test(arguments: looks) func panel(dark: Bool, language: AppLanguage) async throws {
        Self.language = language
        for (name, home, age, problem) in [("evening", "Київ", 6.0, nil), ("alert", "Харківська область", 6, nil), ("lost", "Харківська область", 300, FeedProblem.offline), ("locked", "Київ", 6, .tokenLocked)] as [(String, String, Double, FeedProblem?)] {
            let (model, state) = model(problem == .tokenLocked ? nil : evening, home: home, age: age, problem: problem)
            try await save(PanelView(model: model, targets: TargetsModel(map: testMap, grouping: .init(unitsPerPoint: testShapes.unitsPerPoint)), setup: Self.setup(home: "Київ"), shapes: testShapes, state: state), name, dark: dark)
        }
    }

    /// An alert in two raions of an oblast with a long name.
    static let longOblast = "Дніпропетровська область"
    static func partAlert(_ level: String?) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["alerts": ["Синельниківський район", "Криворізький район"].enumerated().map { index, raion in
            var record: [String: Any] = ["id": index, "location_title": raion, "location_oblast": longOblast, "location_type": "raion", "started_at": "2026-12-24T06:29:00.000Z", "alert_type": "air_raid"]
            record["alert_level"] = level
            return record
        }])
    }

    /// The level of such an alert is said in words in the panel, on the strip above the pages and on the narrower card of the large map.
    @Test(arguments: looks) func part(dark: Bool, language: AppLanguage) async throws {
        Self.language = language
        let l10n = L10n(language), oblast = Self.longOblast
        func panel(_ page: PanelPage) throws -> PanelView {
            let (model, state) = model(try Self.partAlert("yellow"), home: oblast)
            state.go(page)
            return PanelView(model: model, targets: SyntheticAttack.model(count: 0), setup: Self.setup(home: oblast), shapes: testShapes, state: state)
        }
        try await save(panel(.map), "part", dark: dark)
        try await save(panel(.settings), "page-settings-part", dark: dark, settle: .milliseconds(350))

        let models = try ["yellow", "red", nil].map { model(try Self.partAlert($0), home: oblast).0 }
        #expect(models.allSatisfy { if case .alert(let alert) = $0.status { alert.state.isPart } else { false } })
        try await save(VStack(spacing: 14) {
            ForEach(models.indices, id: \.self) { index in
                let model = models[index]
                StatusCard(content: StatusContent(model.status, home: model.home, catalog: model.catalog, now: eveningTime, l10n: l10n), isCompact: true).frame(width: BigMapModel.columnWidth)
                StatusStrip(content: StripContent(model.status, home: model.home, catalog: model.catalog, now: eveningTime, l10n: l10n)) {}.frame(width: PanelView.width - 20)
            }
        }.environment(\.l10n, l10n), "part-levels", dark: dark)
    }

    /// An invented attack: 60 reports on top of the invented alerts of one evening.
    @Test(arguments: looks) func attack(dark: Bool, language: AppLanguage) async throws {
        Self.language = language
        let (model, state) = model(evening, home: "Київ")
        let targets = SyntheticAttack.model(count: 60)
        try await save(PanelView(model: model, targets: targets, setup: Self.setup(home: "Київ"), shapes: testShapes, state: state), "attack", dark: dark)
        let group = try #require(targets.layout.markers.max { $0.count < $1.count }), missile = try #require(targets.layout.markers.first { $0.kind == .missile })
        for (name, mark) in [("attack-group", group), ("attack-missile", missile)] {
            state.mark = mark.id
            try await save(PanelView(model: model, targets: targets, setup: Self.setup(home: "Київ"), shapes: testShapes, state: state), name, dark: dark, settle: .milliseconds(300))
        }
    }

    @Test(arguments: looks) func banner(dark: Bool, language: AppLanguage) async throws {
        Self.language = language
        let l10n = L10n(language), record: [String: Any] = [
            "id": 1, "location_title": "м. Київ", "location_oblast": "м. Київ", "location_type": "oblast", "location_uid": "31",
            "started_at": "2026-12-24T17:29:00.000Z", "alert_type": "air_raid", "alert_level": "red",
        ]
        let json = try JSONSerialization.data(withJSONObject: ["alerts": [record]])
        guard case .alert(var alert) = model(json, home: "Київ").0.status else { Issue.record("no alert"); return }
        alert.state.threat = .ballistic
        let red = BannerContent(.red(alert), now: eveningTime, l10n: l10n)
        alert.state.isLevelStated = false
        let all = [red, BannerContent(.red(alert), now: eveningTime, l10n: l10n), BannerContent(.unknown, now: eveningTime, l10n: l10n), .check(l10n)]
        #expect(all.allSatisfy { !$0.spoken.contains("Ки") && !$0.spoken.contains("Kyiv") })
        try await save(VStack(spacing: 14) { ForEach(all, id: \.spoken) { BannerView(content: $0, l10n: l10n, openMap: {}, dismiss: {}) } }.padding(20), "banner", dark: dark)
        let lines: [Obstacle] = [.blocked, .notificationsOff, .notificationsNotAsked, .loginNotApproved]
        try await save(VStack(spacing: 14) { ForEach(lines, id: \.self) { ObstacleLine(obstacle: $0) {} } }.frame(width: 420).padding(10).environment(\.l10n, l10n), "obstacles", dark: dark)
    }

    @Test(arguments: [true, false]) func menuBar(dark: Bool) async throws {
        let badges: [BadgeContent] = [.calm, .unknown(nil, nil), .alert(.yellow, .drones, "8 год"), .alert(.red, .missiles, "12 хв"), .alert(.red, .ballistic, "0 хв"),
                                      .alert(.red, .guidedBombs, "47 хв"), .alert(.red, .unspecified, "1 год"), .unknown(.red, .missiles), .unknown(.yellow, .drones)]
        try await Picture.save(HStack(spacing: 14) {
            ForEach(badges.indices, id: \.self) { Image(nsImage: BadgeImage.make(badges[$0], land: testShapes.land)).foregroundStyle(.primary) }
        }, "menu-bar", dark: dark)
    }

    static func setup(home: String?, hasToken: Bool = true, isSetUp: Bool = true, location: LocationResult = .none, travel: RegionID? = nil) -> SetupModel {
        let store = UserDefaults(suiteName: "io.github.pashkowskii.AlertsMap.tests")!
        store.removePersistentDomain(forName: "io.github.pashkowskii.AlertsMap.tests")
        store.set(isSetUp, forKey: "isSetUp")
        store.set(language.rawValue, forKey: "language")
        let preferences = Preferences(store: store)
        let id = home.flatMap { testMap.catalog.search($0).regions.first?.id }
        let setup = SetupModel(preferences: preferences, map: testMap, notifier: Notifier(preferences: preferences),
                               store: TokenStore(service: "io.github.pashkowskii.AlertsMap.tests"), home: id, hasToken: hasToken)
        setup.show(location, travel: travel)
        if hasToken { setup.tokenChanged(AlertsReport(snapshot: nil, confirmedAt: .zero, confirmedWall: eveningTime, problem: nil)) }
        return setup
    }

    @Test(arguments: looks) func pages(dark: Bool, language: AppLanguage) async throws {
        Self.language = language
        func picture(_ name: String, _ page: PanelPage, home: String = "Київ", alerts: String? = nil, age: Double = 6, setup: SetupModel? = nil) async throws {
            let (model, state) = model(evening, home: alerts ?? home, age: age, problem: age > 60 ? .offline : nil)
            state.go(page)
            let setup = setup ?? Self.setup(home: home)
            let view = PanelView(model: model, targets: SyntheticAttack.model(count: 0), setup: setup, shapes: testShapes, state: state,
                                 menuIcon: BadgeImage.make(.unknown(nil, nil), land: testShapes.land))
            try await save(view, name, dark: dark, settle: .milliseconds(350))
        }
        try await picture("page-settings", .settings)
        try await picture("page-settings-alert", .settings, home: "Запорізька область", alerts: "Запорізька область")
        try await picture("page-settings-lost", .settings, home: "Запорізька область", alerts: "Запорізька область", age: 300)
        try await picture("page-sound", .sound)
        try await picture("page-token", .token)
        try await picture("page-region", .region)
        for (name, query) in [("page-region-results", "Біло"), ("page-region-similar", "Бровари"), ("page-region-nothing", "Щщщ")] {
            let setup = Self.setup(home: "Київ")
            setup.query = query
            try await picture(name, .region, setup: setup)
        }
        try await picture("setup-1", .setup, setup: Self.setup(home: nil, hasToken: false, isSetUp: false))
        try await picture("setup-2", .setup, setup: Self.setup(home: "Білоцерківська", hasToken: false, isSetUp: false))
        try await picture("setup-3", .setup, setup: Self.setup(home: "Київ", isSetUp: false))
        let catalog = testMap.catalog, bila = catalog.region(forKey: "Київська область/Білоцерківський район")!.id, bucha = catalog.region(forKey: "Київська область/Бучанський район")!.id
        let kyiv = catalog.search("Київ").regions[0].id
        for (name, result) in [("found", LocationResult.found(bila)), ("right", .confirmed(kyiv)), ("near", .near([kyiv, bucha])), ("outside", .outside), ("denied", .denied), ("failed", .failed)] {
            try await picture("location-\(name)", .region, setup: Self.setup(home: "Київ", location: result))
        }
        try await picture("location-setup", .setup, setup: Self.setup(home: nil, hasToken: false, isSetUp: false, location: .found(bila)))
        try await picture("location-travel", .map, setup: Self.setup(home: "Київ", travel: bila))
    }
}

/// Invented reports. They must never appear outside the tests.
enum SyntheticAttack {
    static let now = ServerDate.parse("2030-01-01T00:00:00Z")!
    private static let places: [(String, String, Double, Double)] = [
        ("Одеська", "Чорноморськ", 46.301, 30.655), ("Одеська", "Ізмаїл", 45.351, 28.836), ("Одеська", "Березівка", 47.204, 30.909),
        ("Миколаївська", "Вознесенськ", 47.565, 31.336), ("Миколаївська", "Баштанка", 47.408, 32.438), ("Херсонська", "Берислав", 46.843, 33.428),
        ("Кіровоградська", "Знам’янка", 48.713, 32.665), ("Черкаська", "Сміла", 49.222, 31.887), ("Київська", "Бориспіль", 50.352, 30.955),
        ("Київська", "Біла Церква", 49.796, 30.131), ("Чернігівська", "Ніжин", 51.048, 31.887), ("Чернігівська", "Прилуки", 50.594, 32.387),
        ("Сумська", "Конотоп", 51.240, 33.206), ("Сумська", "Ромни", 50.751, 33.475), ("Полтавська", "Миргород", 49.964, 33.612),
        ("Полтавська", "Кременчук", 49.066, 33.410), ("Харківська", "Чугуїв", 49.837, 36.681), ("Харківська", "Ізюм", 49.209, 37.248),
        ("Дніпропетровська", "Павлоград", 48.535, 35.870), ("Дніпропетровська", "Кривий Ріг", 47.910, 33.391), ("Запорізька", "Оріхів", 47.567, 35.786),
        ("Донецька", "Краматорськ", 48.739, 37.584), ("Вінницька", "Гайсин", 48.810, 29.390), ("Житомирська", "Коростень", 50.959, 28.639),
        ("Хмельницька", "Старокостянтинів", 49.756, 27.204), ("Львівська", "Стрий", 49.262, 23.856),
    ]

    static func snapshot(count: Int) -> TargetsSnapshot {
        var random = Random(state: 20_261_224)
        let records: [[String: Any]] = (0..<count).map { i in
            let place = places[Int.random(in: 0..<places.count, using: &random)]
            let type = i % 20 == 3 ? "ballistic" : i % 9 == 0 ? "missile" : i % 15 == 4 ? "kab" : i % 30 == 7 ? "unknown" : i % 12 == 5 ? "recon" : i % 14 == 9 ? "fpv" : "uav"
            let bearing = Double.random(in: 240...330, using: &random), isApproximate = i % 7 == 6
            let speed = type == "missile" ? 800.0 : type == "kab" ? 900 : 170
            let time = now.addingTimeInterval(-Double.random(in: 20...400, using: &random)).ISO8601Format()
            var record: [String: Any] = [
                "id": "SYNTHETIC-\(i)", "type": type, "region": "\(place.0) область", "locality": place.1, "sourceCount": 1 + i % 4,
                "lat": place.2 + Double.random(in: -0.4...0.4, using: &random), "lon": place.3 + Double.random(in: -0.6...0.6, using: &random),
                "updatedAt": time, "confirmedAt": time, "status": i % 25 == 24 ? "stale" : "active", "uncertaintyKm": i % 13 == 1 ? 45 : 25,
                "positionQuality": isApproximate ? "approx" : "confirmed", "lifecycle": isApproximate ? "uncertain" : "tracking",
            ]
            if !isApproximate, type != "ballistic", type != "recon", type != "fpv" {
                record["heading"] = bearing
                record["velocity"] = ["bearingDeg": bearing, "speedKmh": speed]
            }
            if i % 29 == 28 { record["areaOnly"] = true }
            return record
        }
        return snapshot(of: records)
    }

    static func snapshot(of records: [[String: Any]]) -> TargetsSnapshot {
        let frame: [String: Any] = ["type": "snapshot", "ts": now.ISO8601Format(), "data": ["threats": records]]
        let data = try! JSONSerialization.data(withJSONObject: frame)
        var snapshot = TargetsSnapshot()
        guard case .snapshot(let targets, 0)? = try? TargetDecoder(catalog: testMap.catalog).frame(data, clock: { _ in now }) else { return snapshot }
        snapshot.isOn = true
        snapshot.targets = targets.sorted { $0.id < $1.id }
        snapshot.confirmedAt = .seconds(995)
        snapshot.serverStart = now.addingTimeInterval(-1000)
        return snapshot
    }

    static let time = TimeSource(uptime: { .seconds(1000) }, wall: { eveningTime }, sleep: { _, _ in try await Task.sleep(for: .seconds(3600)) })

    static func model(count: Int) -> TargetsModel {
        let model = TargetsModel(map: testMap, grouping: .init(unitsPerPoint: testShapes.unitsPerPoint), time: time)
        model.home = testMap.catalog.oblast(named: "м. Київ").map { testMap.geometry.center(of: $0.id) }
        model.isVisible = true
        model.consume(snapshot(count: count))
        return model
    }

    /// The same numbers on every run.
    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
