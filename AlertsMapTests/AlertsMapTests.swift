import AlertsCore
import AppKit
import BaseCore
import Foundation
import Synchronization
import Testing
@testable import AlertsMap
@testable import TargetsCore

private let catalog = testMap.catalog
private let ukrainian = L10n(.ukrainian), english = L10n(.english)
private let kyiv = catalog.oblast(named: "м. Київ")!.id
private let kyivOblast = catalog.oblast(named: "Київська область")!.id

/// The alerts of one invented answer of the server.
private func home(_ id: RegionID, _ records: [[String: Any]]) -> HomeAlert? {
    let json = try! JSONSerialization.data(withJSONObject: ["alerts": records])
    let snapshot = AlertsSnapshot(payload: try! AlertsPayload(json: json), catalog: catalog, now: eveningTime)
    let report = AlertsReport(snapshot: snapshot, confirmedAt: .seconds(10), confirmedWall: eveningTime, problem: nil)
    guard case .alert(let alert) = HomeStatus.evaluate(report: report, home: id, catalog: catalog, uptime: .seconds(10)) else { return nil }
    return alert
}

@Suite struct AnnouncementTests {
    @Test func fullAnswerIsUnderstood() throws {
        // The invented evening has the format of the server, so this fails if the format is misread.
        let json = try #require(try JSONSerialization.jsonObject(with: evening) as? [String: Any])
        let records = try #require(json["alerts"] as? [[String: Any]])
        let zaporizhzhia = try #require(catalog.oblast(named: "Запорізька область")).id
        let alert = try #require(home(zaporizhzhia, records))
        let start = Announcement(.yellowStarted(alert), catalog: catalog, now: eveningTime, l10n: ukrainian)
        #expect(start.title == "Запорізька область: загроза дронів")
        #expect(start.body.hasPrefix("Жовтий рівень, початок о "))
        #expect(start.sound == .yellow)
        #expect(!start.isUrgent)

        var red = alert
        red.state.level = .red
        let urgent = Announcement(.redStarted(red), catalog: catalog, now: eveningTime, l10n: ukrainian)
        #expect(urgent.body.hasPrefix("Прямуйте в укриття. Початок о "))
        #expect(urgent.isUrgent && urgent.sound == .red)
        red.state.isLevelStated = false
        #expect(Announcement(.redStarted(red), catalog: catalog, now: eveningTime, l10n: ukrainian).body == "Рівень не вказано. Прямуйте в укриття.")
        #expect(Announcement(.raisedToRed(red), catalog: catalog, now: eveningTime, l10n: ukrainian).title == "Запорізька область: тепер загроза дронів")

        red.state.since = eveningTime.addingTimeInterval(-72 * 60)
        let end = Announcement(.ended(red), catalog: catalog, now: eveningTime, l10n: ukrainian)
        #expect(end.title == "Запорізька область: відбій тривоги")
        #expect(end.body == "Тривога тривала 1 год 12 хв.")

        red.state.coverage = .part(Array(catalog.regions.filter { $0.parent == zaporizhzhia }.map(\.id).prefix(1)))
        let part = Announcement(.partStarted(red), catalog: catalog, now: eveningTime, l10n: ukrainian)
        #expect(part.title == "Тривога в частині області")
        #expect(part.body.hasPrefix("Жовтий рівень. Запорізька область, дрони: "))
        #expect(part.sound == .part)
    }

    /// The title is the same for both levels, so a part that turns from yellow to red must say it in words.
    @Test func partSaysItsLevel() throws {
        var alert = try #require(home(kyivOblast, [LanguageTests.record(catalog[kyivOblast])]))
        alert.state.coverage = .part(Array(catalog.children(of: kyivOblast).prefix(1)))
        for (level, isStated, words) in [(AlertLevel.yellow, true, ("Жовтий рівень", "Yellow level")), (.red, true, ("Червоний рівень", "Red level")), (.red, false, ("Рівень не вказано", "Level not given"))] {
            (alert.state.level, alert.state.recentLevel, alert.state.isLevelStated) = (level, level, isStated)
            for (l10n, word) in [(ukrainian, words.0), (english, words.1)] {
                #expect(Announcement(.partStarted(alert), catalog: catalog, now: eveningTime, l10n: l10n).body.hasPrefix("\(word). "))
                let card = StatusContent(.alert(alert), home: kyivOblast, catalog: catalog, now: eveningTime, l10n: l10n)
                #expect(card.instruction == word)
                #expect(card.spoken.contains(word))
                let strip = StripContent(.alert(alert), home: kyivOblast, catalog: catalog, now: eveningTime, l10n: l10n)
                #expect(strip.lines.allSatisfy { $0.hasSuffix(word) })
            }
        }
        // A red alert of many weeks is not the news, the new yellow one is.
        (alert.state.level, alert.state.recentLevel, alert.state.isLevelStated) = (.red, .yellow, true)
        #expect(Announcement(.partStarted(alert), catalog: catalog, now: eveningTime, l10n: english).body.hasPrefix("Yellow level. "))
    }

    /// A lost connection must never sound like an alert or like its end.
    @Test func troubleHasNoSound() {
        for event in [HomeEvent.connectionLost, .tokenRejected, .tokenLocked] {
            let message = Announcement(event, catalog: catalog, now: eveningTime, l10n: ukrainian)
            #expect(message.sound == nil)
            #expect(message.topic == "feed")
            #expect(!message.body.contains("відбій"))
        }
    }
}

@Suite struct TargetTextTests {
    @Test func everyCardIsHonest() {
        let model = SyntheticAttack.model(count: 60)
        for marker in model.layout.markers {
            let card = TargetCardContent(heading: marker.heading, targets: model.targets(of: marker), serverNow: model.serverNow, l10n: ukrainian)
            let text = card?.spoken ?? ""
            #expect(card != nil)
            #expect(text.contains("Похибка близько "))
            for word in ["прибуття", "швидкість", "відстань", "відбій", "укриття", "nil"] { #expect(!text.localizedCaseInsensitiveContains(word)) }
        }
    }

    @Test func ageLooksBack() {
        let ages: [([TimeInterval], String?, String?)] = [
            ([], nil, nil), ([0, 59], "щойно", "just now"), ([185], "3 хв тому", "3 min ago"), ([200, 185], "3 хв тому", "3 min ago"),
            ([20, 250], "до 4 хв тому", "up to 4 min ago"), ([730, 300], "5–12 хв тому", "5–12 min ago"),
        ]
        for (seconds, inUkrainian, inEnglish) in ages {
            #expect(ukrainian.age(seconds) == inUkrainian)
            #expect(english.age(seconds) == inEnglish)
        }
    }

    @Test func countsMarksNotAircraft() {
        let model = SyntheticAttack.model(count: 60)
        let sum = TargetsLegend.counts(model.layout).reduce(0) { $0 + $1.count }
        #expect(sum == model.layout.markers.reduce(0) { $0 + $1.count })
        #expect(ukrainian.count(21, .drone) == "21 дрон")
        #expect(ukrainian.count(5, .fpv) == "5 FPV-дронів")
        #expect(ukrainian.count(3, .missile) == "3 ракети")
        #expect(ukrainian.count(11, .bomb) == "11 авіабомб")
        #expect(ukrainian.course(350) == "приблизно на північ")
        #expect(ukrainian.course(225) == "приблизно на південний захід")
    }
}

@Suite struct TokenStoreTests {
    @Test func keepsAndForgets() throws {
        let store = TokenStore(service: "io.github.pashkowskii.AlertsMap.tests")
        store.remove()
        #expect(store.load() == .missing)
        let first = try #require(APIToken("not-a-real-token-1")), second = try #require(APIToken("not-a-real-token-2"))
        #expect(store.save(first))
        #expect(store.save(second))
        #expect(store.load() == .found(second))
        store.remove()
        #expect(store.load() == .missing)
    }

    /// Only "there is no token" may ask for a new one. Every other answer means that macOS did not let the app read it.
    @Test func refusalIsNotAMissingToken() {
        #expect(TokenStore.reading(errSecItemNotFound, nil) == .missing)
        for status in [errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed, errSecNotAvailable, errSecInternalError] {
            #expect(TokenStore.reading(status, nil) == .locked)
        }
        #expect(TokenStore.reading(errSecSuccess, Data("made-up".utf8)) == .found(APIToken("made-up")!))
    }

    @Test func lockedTokenIsUnknownAndNotCalm() {
        let status = HomeStatus.evaluate(report: AlertsReport(problem: .tokenLocked), home: kyiv, catalog: catalog, uptime: .seconds(10))
        let content = StatusContent(status, home: kyiv, catalog: catalog, now: eveningTime, l10n: english)
        #expect(content.look == .unknown(last: nil))
        #expect(content.headline == "Status unknown")
        #expect(content.instruction == "No access to the token")
        #expect(BadgeContent(status, now: eveningTime, l10n: english) == .unknown(nil, nil))
    }
}

@Suite struct FirstRunTests {
    /// The targets can be turned off in the first run, so nothing connects to NEPTUN before it is finished.
    @Test func targetsWaitForTheFirstRun() {
        let name = "io.github.pashkowskii.AlertsMap.tests.first-run", store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        defer { store.removePersistentDomain(forName: name) }
        let preferences = Preferences(store: store)
        #expect(preferences.showsTargets && !preferences.loadsTargets)
        preferences.isSetUp = true
        #expect(preferences.loadsTargets)
        preferences.showsTargets = false
        #expect(!preferences.loadsTargets)
    }
}

@Suite struct WakeTests {
    /// Waking up must not say that the connection was lost, unless it stays away.
    @Test func wakingUpIsQuiet() {
        let uptime = Mutex(Duration.seconds(1000))
        let time = TimeSource(uptime: { uptime.withLock { $0 } }, wall: { eveningTime }, sleep: { _, _ in try await Task.sleep(for: .seconds(3600)) })
        let model = AlertsModel(map: testMap, home: kyiv, time: time)
        var events: [HomeEvent] = []
        model.onChange = { events += $1 }
        let snapshot = AlertsSnapshot(payload: try! AlertsPayload(json: evening), catalog: catalog, now: eveningTime)
        model.consume(AlertsReport(snapshot: snapshot, confirmedAt: .seconds(1000), confirmedWall: eveningTime, problem: nil))
        model.fellAsleep()
        uptime.withLock { $0 = .seconds(9000) }
        model.evaluate()
        model.wokeUp()
        #expect(events.isEmpty)
        uptime.withLock { $0 = .seconds(9061) }
        model.evaluate()
        #expect(events == [.connectionLost])
    }
}

@Suite struct LanguageTests {
    private static let root = Picture.root
    private struct Catalog: Decodable {
        struct Entry: Decodable {
            struct Localization: Decodable {
                struct Unit: Decodable { var state, value: String }
                struct Form: Decodable { var stringUnit: Unit }
                struct Variations: Decodable { var plural: [String: Form] }
                var stringUnit: Unit?
                var variations: Variations?
                var units: [Unit] { [stringUnit].compactMap(\.self) + (variations?.plural.values.map(\.stringUnit) ?? []) }
            }
            var localizations: [String: Localization]
        }
        var strings: [String: Entry]
    }
    fileprivate static func record(_ oblast: Region) -> [String: Any] {
        ["id": 1, "location_title": oblast.name, "location_oblast": oblast.name, "location_type": "oblast", "location_uid": String(oblast.uid ?? 0),
         "started_at": "2026-12-24T17:00:00.000Z", "alert_type": "air_raid", "alert_level": "red"]
    }
    private static func isCyrillic(_ text: String) -> Bool { text.unicodeScalars.contains { (0x400...0x52F).contains($0.value) } }

    @Test func everyTextIsTranslated() throws {
        let data = try Data(contentsOf: Self.root.appending(path: "AlertsMap/Resources/Localizable.xcstrings"))
        let catalog = try JSONDecoder().decode(Catalog.self, from: data)
        #expect(catalog.strings.count > 280)
        for (key, entry) in catalog.strings {
            #expect(!Self.isCyrillic(key), "\(key)")
            let units = entry.localizations["uk"]?.units ?? []
            #expect(!units.isEmpty && units.allSatisfy { $0.state == "translated" && !$0.value.isEmpty }, "\(key)")
            if key.hasPrefix("%lld ") , entry.localizations["uk"]?.variations != nil { #expect(Set(entry.localizations["uk"]?.variations?.plural.keys.map(\.self) ?? []) == ["one", "few", "many", "other"]) }
        }
    }

    /// A text written into the code would stay in one language.
    @Test func noUkrainianInTheCode() throws {
        let allowed = ["\"Українська\""]
        let files = FileManager.default.enumerator(at: Self.root.appending(path: "AlertsMap"), includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count > 25)
        for file in files {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                let text = allowed.reduce(String(line)) { $0.replacingOccurrences(of: $1, with: "") }
                #expect(!Self.isCyrillic(text), "\(file.lastPathComponent): \(line)")
            }
        }
    }

    @Test func numbersAndTimes() {
        #expect([1, 3, 5, 11, 21, 22].map(ukrainian.oblasts) == ["1 область", "3 області", "5 областей", "11 областей", "21 область", "22 області"])
        #expect([1, 2].map(english.oblasts) == ["1 oblast", "2 oblasts"])
        #expect(english.count(1, .drone) == "1 drone")
        #expect(english.duration(8 * 3600 + 46 * 60) == "8 h 46 min")
        #expect(ukrainian.duration(8 * 3600 + 46 * 60) == "8 год 46 хв")
        // An evening time must never look like a morning one.
        let evening = Calendar.current.date(bySettingHour: 19, minute: 8, second: 0, of: eveningTime)!
        #expect(english.time(evening) == "19:08")
        #expect(ukrainian.time(evening) == "19:08")
        #expect(english.lowercasedFirst("MiG-31K airborne") == "MiG-31K airborne")
        #expect(ukrainian.lowercasedFirst("ППО") == "ППО")
        #expect(ukrainian.lowercasedFirst("Ракетна загроза") == "ракетна загроза")
    }

    /// Every sentence about an alert, for every threat and level, for a city, an oblast, a district and a community.
    @Test func englishHasNoUkrainian() throws {
        let homes = [kyiv, kyivOblast, catalog.raion(named: "Білоцерківський район", in: kyivOblast)!.id, catalog.search("Ірпінська").regions[0].id]
        for region in homes {
            for threat in AlertThreat.allCases {
                for level in [AlertLevel.red, .yellow] {
                    for coverage in [RegionState.Coverage.whole, .part(Array(catalog.children(of: kyivOblast).prefix(3)))] {
                        var alert = try #require(home(region, [Self.record(catalog[catalog.oblast(of: region)])]))
                        (alert.state.threat, alert.state.level, alert.state.coverage, alert.state.since) = (threat, level, coverage, eveningTime.addingTimeInterval(-3000))
                        for status in [HomeStatus.alert(alert), .unknown(.noConnection, last: .alert(alert, eveningTime)), .unknown(.tokenRejected, last: .calm(eveningTime)), .unknown(.tokenLocked, last: .nothing)] {
                            let full = StatusContent(status, home: region, catalog: catalog, now: eveningTime, l10n: english)
                            let strip = StripContent(status, home: region, catalog: catalog, now: eveningTime, l10n: english)
                            for text in [full.spoken, strip.title, strip.instruction ?? ""] + strip.lines { #expect(!Self.isCyrillic(text), "\(text)") }
                        }
                        for event in [HomeEvent.redStarted(alert), .raisedToRed(alert), .yellowStarted(alert), .partStarted(alert), .ended(alert), .connectionLost, .tokenRejected, .tokenLocked] {
                            let message = Announcement(event, catalog: catalog, now: eveningTime, l10n: english)
                            #expect(!Self.isCyrillic(message.title + message.body), "\(message.title) \(message.body)")
                        }
                    }
                }
            }
        }
        let start = Announcement(.redStarted(try #require(home(kyiv, [Self.record(catalog[kyiv])]))), catalog: catalog, now: eveningTime, l10n: english)
        #expect(start.title == "Kyiv: air raid alert")
    }

    /// Whoever does not see the colours hears the level of every alert that has one.
    @Test func levelIsSpoken() throws {
        let snapshot = AlertsSnapshot(payload: try AlertsPayload(json: evening), catalog: catalog, now: eveningTime)
        let levels = ["red level", "yellow level", "level not given"]
        let rows = RowContent.make(AlertRow.rows(for: snapshot, home: kyiv, catalog: catalog), home: kyiv, catalog: catalog, now: eveningTime, l10n: english)
        #expect(rows.contains { $0.look != .neutral } && rows.contains { $0.look == .neutral })
        for row in rows + rows.flatMap(\.members) {
            #expect(levels.contains(where: row.spoken(english).contains) == (row.look != .neutral), "\(row.spoken(english))")
        }
        let model = AlertsModel(map: testMap, home: kyiv, time: SyntheticAttack.time)
        model.consume(AlertsReport(snapshot: snapshot, confirmedAt: .seconds(1000), confirmedWall: eveningTime, problem: nil))
        let zaporizhzhia = try #require(catalog.oblast(named: "Запорізька область")).id
        #expect(model.label(zaporizhzhia, isSpoken: true, now: eveningTime, l10n: english).contains(": yellow level, "))
        #expect(!model.label(zaporizhzhia, now: eveningTime, l10n: english).contains("level"))
    }

    @Test func englishListAndTargets() throws {
        let snapshot = AlertsSnapshot(payload: try AlertsPayload(json: evening), catalog: catalog, now: eveningTime)
        for row in RowContent.make(AlertRow.rows(for: snapshot, home: kyiv, catalog: catalog), home: kyiv, catalog: catalog, now: eveningTime, l10n: english) {
            for text in [row.title, row.subtitle, row.trailing ?? ""] + row.members.flatMap({ [$0.title, $0.subtitle] }) { #expect(!Self.isCyrillic(text), "\(text)") }
        }
        let model = SyntheticAttack.model(count: 60)
        for marker in model.layout.markers {
            let text = TargetCardContent(heading: marker.heading, targets: model.targets(of: marker), serverNow: model.serverNow, l10n: english)?.spoken ?? ""
            #expect(text.contains("Accuracy about "))
            #expect(!Self.isCyrillic(text), "\(text)")
        }
    }
}

@Suite struct ObstacleTests {
    @Test func onlyRealObstacles() {
        #expect(Obstacle.first(problem: nil, permission: .allowed, needsLoginApproval: false) == nil)
        #expect(Obstacle.first(problem: .offline, permission: .allowed, needsLoginApproval: false) == nil)
        // macOS has not answered yet: no warning by guess.
        #expect(Obstacle.first(problem: nil, permission: nil, needsLoginApproval: false) == nil)
        #expect(Obstacle.first(problem: .server(403), permission: .denied, needsLoginApproval: true) == .blocked)
        #expect(Obstacle.first(problem: nil, permission: .denied, needsLoginApproval: true) == .notificationsOff)
        #expect(Obstacle.first(problem: nil, permission: .notAsked, needsLoginApproval: false) == .notificationsNotAsked)
        #expect(Obstacle.first(problem: nil, permission: .allowed, needsLoginApproval: true) == .loginNotApproved)
    }

    /// The owner decides about the volume: a child may be asleep. Nothing in the app may touch it.
    @Test func neverChangesTheVolume() throws {
        let forbidden = ["AudioObjectSetPropertyData", "VolumeScalar", "PropertyMute", "CoreAudio", "currentDevice", "set volume", "NSAppleScript", "osascript"]
        let files = FileManager.default.enumerator(at: Picture.root.appending(path: "AlertsMap"), includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in forbidden { #expect(!text.contains(word), "\(file.lastPathComponent): \(word)") }
        }
    }
}
