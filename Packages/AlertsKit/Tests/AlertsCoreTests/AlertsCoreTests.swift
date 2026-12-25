import BaseCore
import Foundation
import Testing
import TestSupport
@testable import AlertsCore

let kyiv = id("м. Київ")
let kyivOblast = id("Київська область")
let bila = id("Київська область/Білоцерківський район/Білоцерківська громада")
let bilaRaion = id("Київська область/Білоцерківський район")

@Suite struct DecodingTests {
    @Test func readsAFullAnswer() throws {
        let payload = try AlertsPayload(json: evening)
        #expect(payload.rejectedCount == 0)
        #expect(payload.records.count == 15)
        let snapshot = AlertsSnapshot(payload: payload, catalog: catalog, now: now)
        #expect(snapshot.isComplete)
        #expect(snapshot.alerts.allSatisfy { !$0.regions.isEmpty })
        #expect(snapshot.alerts.filter { !$0.isLongRunning }.count == 5)
        #expect(snapshot.direct[id("Дніпропетровська область/Нікопольський район/Марганецька громада")]?.threat == .artillery)

        let zaporizhzhia = try #require(snapshot.state(of: id("Запорізька область"), catalog))
        #expect(zaporizhzhia.coverage == .whole)
        #expect(zaporizhzhia.level == .yellow)
        #expect(zaporizhzhia.threat == .drones)
        #expect(snapshot.state(of: kyiv, catalog) == nil)
        #expect(snapshot.state(of: id("Харківська область"), catalog) == nil)
    }

    @Test func damagedRecordMakesItIncomplete() throws {
        let payload = try AlertsPayload(json: json([wire("Білоцерківський район", uid: 73), ["id": 5], "?", 7, NSNull()]))
        #expect(payload.records.count == 1)
        #expect(payload.rejectedCount == 4)
        #expect(!AlertsSnapshot(payload: payload, catalog: catalog, now: now).isComplete)
    }

    @Test(arguments: ["", "[]", "{}", "null", #"{"alerts":null}"#, #"{"alerts":{}}"#, "<html>"])
    func refusesOtherDocuments(_ text: String) {
        #expect(throws: AlertsPayload.NotAlerts.self) { try AlertsPayload(json: Data(text.utf8)) }
    }

    @Test func unknownLevelIsRed() {
        for level in [nil, "orange"] {
            let alert = snapshot([wire("Білоцерківський район", uid: 73, level: level)]).alerts[0]
            #expect(alert.level == .red)
            #expect(!alert.isLevelStated)
        }
    }

    @Test func finishedAlertIsNotActive() throws {
        var record = wire("Білоцерківський район", uid: 73)
        record["finished_at"] = "2026-12-24T17:00:00.000Z"
        #expect(snapshot([record]).alerts.isEmpty)
    }

    @Test(arguments: [
        ("red", ["cruise_missiles"], [AlertThreat.missiles]), ("red", ["drones", "ballistic_missiles"], [.ballistic, .drones]),
        ("red", [], [.unspecified]), ("yellow", [], [.drones]), ("red", ["something_new"], [.unspecified]),
        ("red", ["mig31k_departure"], [.mig31k]), ("red", ["guided_aerial_bombs"], [.guidedBombs]),
        ("red", ["strategic_aircraft_activity"], [.aircraft]), ("red", ["air_defense"], [.airDefence]),
    ])
    func readsThreats(_ level: String, _ names: [String], _ expected: [AlertThreat]) {
        #expect(snapshot([wire("Білоцерківський район", uid: 73, level: level, threats: names.map { ($0, level) })]).alerts[0].threats == expected)
    }

    @Test func threatOfAnotherLevelIsOld() {
        #expect(snapshot([wire("Білоцерківський район", uid: 73, level: "yellow", threats: [("cruise_missiles", "red")])]).alerts[0].threats == [.drones])
    }

    @Test(arguments: [("artillery_shelling", AlertThreat.artillery), ("urban_fights", .urbanFighting), ("chemical", .chemical), ("nuclear", .nuclear), ("new", .unspecified)])
    func readsKinds(_ kind: String, _ expected: AlertThreat) {
        #expect(snapshot([wire("Білоцерківський район", uid: 73, kind: kind)]).alerts[0].threats == [expected])
    }
}

@Suite struct PlaceTests {
    private func regions(_ record: [String: Any]) -> [String] { snapshot([record]).alerts[0].regions.map { catalog[$0].key } }

    @Test func findsEveryRegionOfTheService() {
        for region in catalog.regions where region.uid != nil {
            let type = region.level == .oblast ? "oblast" : "raion"
            let oblast = catalog[catalog.oblast(of: region.id)].name
            #expect(regions(wire(region.name, type: type, uid: region.uid)) == [region.key])
            #expect(regions(wire(region.name, type: type, oblast: oblast)) == [region.key])
        }
    }

    @Test func findsCommunities() {
        let name = "Білоцерківська територіальна громада"
        #expect(regions(wire(name, type: "hromada", uid: 1, oblast: "Київська область", raion: "Білоцерківський район")) == [catalog[bila].key])
        #expect(regions(wire(name, type: "hromada", uid: 1, oblast: "Київська область")) == [catalog[bila].key])
        #expect(regions(wire("м. Біла Церква", type: "city", oblast: "Київська область", raion: "Білоцерківський район")) == ["Київська область/Білоцерківський район"])
        #expect(regions(wire("м. Нікополь", type: "city", oblast: "Дніпропетровська область")) == ["Дніпропетровська область/Нікопольський район/Нікопольська громада"])
        #expect(regions(wire("м. Київ", type: "city", oblast: "м. Київ")) == ["м. Київ"])
    }

    /// The same name twice in one district: both are marked.
    @Test func marksBothTwins() {
        let twins = Dictionary(grouping: catalog.regions.filter { $0.level == .hromada }, by: { [catalog[$0.parent!].key, $0.name] }).filter { $0.value.count > 1 }
        #expect(twins.count == 3)
        #expect(Set(catalog.regions.map(\.key)).count == catalog.regions.count)
        for (_, pair) in twins {
            let raion = catalog[pair[0].parent!]
            let record = wire(pair[0].name, type: "hromada", oblast: catalog[raion.parent!].name, raion: raion.name)
            #expect(snapshot([record]).alerts[0].regions.count == pair.count)
        }
    }

    @Test func unknownCommunityMarksItsDistrict() {
        #expect(regions(wire("Нова громада", type: "hromada", oblast: "Київська область", raion: "Білоцерківський район")) == [catalog[bilaRaion].key])
    }

    @Test func unknownPlaceCountsForItsOblast() {
        let result = snapshot([wire("Щось", type: "hromada", oblast: "Київська область")])
        #expect(result.isComplete)
        #expect(result.state(of: bila, catalog)?.level == .red)
        #expect(result.state(of: kyiv, catalog) == nil)
        #expect(AlertRow.rows(for: result, home: nil, catalog: catalog).contains { if case .unplaced = $0 { true } else { false } })
    }

    @Test func unknownPlaceAnywhereIsIncomplete() {
        #expect(!snapshot([wire("Щось", type: "hromada")]).isComplete)
        #expect(!snapshot([wire("Новий район", oblast: "Нова область")]).isComplete)
    }

    @Test func foreignAlertIsListedOnly() {
        var record = wire("Lubelskie", type: "oblast")
        record["country"] = "PL"
        let result = snapshot([record])
        #expect(result.isComplete)
        #expect(result.direct.isEmpty)
        #expect(AlertRow.rows(for: result, home: kyiv, catalog: catalog).count == 1)
    }
}

@Suite struct RegionStateTests {
    @Test func oblastCoversItsParts() {
        let result = snapshot([wire("Київська область", type: "oblast", uid: 14)])
        for region in [kyivOblast, bilaRaion, bila] { #expect(result.state(of: region, catalog)?.coverage == .whole) }
        #expect(result.state(of: kyiv, catalog) == nil)
    }

    @Test func districtIsAPartOfItsOblast() {
        let result = snapshot([wire("Білоцерківський район", uid: 73, level: "yellow")])
        #expect(result.state(of: kyivOblast, catalog)?.coverage == .part([bilaRaion]))
        #expect(result.state(of: bila, catalog)?.coverage == .whole)
    }

    @Test func strongerPartIsNotHidden() throws {
        let result = snapshot([wire("Київська область", type: "oblast", uid: 14, level: "yellow"), wire("Білоцерківський район", uid: 73, level: "red")])
        let state = try #require(result.state(of: kyivOblast, catalog))
        #expect(state.level == .red)
        #expect(state.coverage == .part([bilaRaion]))
        #expect(result.state(of: bila, catalog)?.level == .red)
        #expect(result.state(of: id("Київська область/Обухівський район"), catalog)?.level == .yellow)
    }

    @Test func oldAlertDoesNotHideANewOne() throws {
        let community = "Дніпропетровська область/Нікопольський район/Марганецька громада"
        let old = wire("Марганецька територіальна громада", type: "hromada", oblast: "Дніпропетровська область", raion: "Нікопольський район", kind: "artillery_shelling", minutesAgo: 60 * 24 * 50)
        let only = try #require(snapshot([old]).state(of: id(community), catalog))
        #expect(only.isLongRunning && only.threat == .artillery)
        let both = try #require(snapshot([old, wire("Нікопольський район", uid: 47, level: "yellow", minutesAgo: 5)]).state(of: id(community), catalog))
        #expect(both.threat == .drones && both.level == .red && both.recentLevel == .yellow)
        #expect(both.since == now.addingTimeInterval(-300))
        // For the whole oblast a condition of many weeks in one community is not an alert.
        #expect(snapshot([old]).state(of: id("Дніпропетровська область"), catalog) == nil)
    }
}

@Suite struct ListTests {
    private let oblasts = catalog.oblasts.filter { !$0.isStanding }

    @Test func usualEvening() throws {
        let rows = AlertRow.rows(for: AlertsSnapshot(payload: try AlertsPayload(json: evening), catalog: catalog, now: now), home: kyiv, catalog: catalog)
        #expect(rows.map(\.id) == ["oblast\(id("Запорізька область").index)", "longRunning", "standing"])
        guard case .longRunning(let places) = rows[1] else { Issue.record("no old alerts"); return }
        // Five communities, one of them has a twin in the same district.
        #expect(places.count == 6)
    }

    @Test func groupsAMassAttack() {
        let records = oblasts.prefix(12).enumerated().map { index, region in
            wire(region.name, type: "oblast", uid: region.uid, level: index < 5 ? "red" : "yellow", minutesAgo: Double(index))
        }
        let rows = AlertRow.rows(for: snapshot(records), home: nil, catalog: catalog)
        #expect(rows.map(\.id) == ["group1", "group0"])
        guard case .group(_, _, let red) = rows[0], case .group(_, _, let yellow) = rows[1] else { return }
        #expect(red.count == 5 && yellow.count == 7)
        #expect(red.map(\.state.since!) == red.map(\.state.since!).sorted(by: >))
        #expect(AlertRow.rows(for: snapshot(Array(records.prefix(6))), home: nil, catalog: catalog).count == 6)
    }

    @Test func homeIsFirst() {
        let records = [wire("м. Київ", type: "oblast", uid: 31, level: "red"), wire("Білоцерківський район", uid: 73, level: "yellow")]
        #expect(AlertRow.rows(for: snapshot(records), home: bila, catalog: catalog).first?.id == "oblast\(kyivOblast.index)")
        #expect(AlertRow.rows(for: snapshot(records), home: nil, catalog: catalog).first?.id == "oblast\(kyiv.index)")
    }
}

@Suite struct LockedTokenTests {
    @Test func isUnknownAndReportedOnce() {
        let status = HomeStatus.evaluate(report: AlertsReport(problem: .tokenLocked), home: kyiv, catalog: catalog, uptime: .seconds(1000))
        #expect(status == .unknown(.tokenLocked, last: .nothing))
        var detector = HomeEventDetector()
        #expect(detector.consume(status, age: nil) == [.tokenLocked])
        #expect(detector.consume(status, age: nil).isEmpty)
        // A rejected token is other news.
        #expect(detector.consume(.unknown(.tokenRejected, last: .nothing), age: nil) == [.tokenRejected])
    }
}

@Suite struct HomeStatusTests {
    private func report(_ records: [Any], age: Double = 0, problem: FeedProblem? = nil) -> AlertsReport {
        AlertsReport(snapshot: snapshot(records), confirmedAt: .seconds(1000 - age), confirmedWall: now, problem: problem)
    }
    private func status(_ report: AlertsReport, home: RegionID? = kyiv) -> HomeStatus {
        HomeStatus.evaluate(report: report, home: home, catalog: catalog, uptime: .seconds(1000))
    }
    private var isClear: (HomeStatus) -> Bool { { if case .clear = $0 { true } else { false } } }

    @Test func calmNeedsFreshCompleteData() {
        #expect(isClear(status(report([]))))
        #expect(isClear(status(report([], age: 45))))
        #expect(status(report([], age: 46)) == .unknown(.noConnection, last: .calm(now)))
        #expect(status(report([["id": 1]])) == .unknown(.incomplete, last: .nothing))
        #expect(status(AlertsReport()) == .unknown(.loading, last: .nothing))
        #expect(status(AlertsReport(problem: .tokenRejected)) == .unknown(.tokenRejected, last: .nothing))
        #expect(status(AlertsReport(problem: .offline)) == .unknown(.noConnection, last: .nothing))
        #expect(status(report([]), home: nil) == .unknown(.homeNotSet, last: .nothing))
    }

    @Test func alertShowsEvenWhenIncomplete() {
        guard case .alert(let alert) = status(report([wire("м. Київ", type: "oblast", uid: 31), ["id": 1]])) else { Issue.record("no alert"); return }
        #expect(alert.state.level == .red)
    }

    @Test func remembersTheLastAlert() {
        guard case .unknown(.noConnection, .alert(let alert, let at)) = status(report([wire("м. Київ", type: "oblast", uid: 31)], age: 120, problem: .timedOut)) else { Issue.record("no last alert"); return }
        #expect(alert.state.level == .red && at == now)
    }

    /// The main safety rule: calm is shown only for a fresh and complete answer without an alert for the home region.
    @Test func neverCalmByMistake() {
        var random = SystemRandomNumberGenerator()
        let problems: [FeedProblem?] = [nil, .offline, .timedOut, .tokenRejected, .rateLimited, .server(500), .malformed, .tokenMissing]
        let homes = catalog.regions.map(\.id)
        for _ in 0..<3000 {
            let home = homes.randomElement(using: &random)!
            var records: [Any] = []
            for _ in 0..<Int.random(in: 0...4) {
                let region = catalog.regions.randomElement(using: &random)!
                let names = catalog.chain(of: region.id).map { catalog[$0].name }
                let level = ["red", "yellow", "new", nil].randomElement(using: &random)!
                switch region.level {
                case .oblast: records.append(wire(region.name, type: "oblast", oblast: region.name, level: level))
                case .raion: records.append(wire(region.name, type: "raion", oblast: names[1], level: level))
                case .hromada: records.append(wire(region.name, type: "hromada", oblast: names[2], raion: names[1], level: level))
                }
            }
            let hasDamage = Int.random(in: 0...3) == 0
            if hasDamage { records.append(["id": 3]) }
            let age = Double.random(in: 0...90)
            let report = report(records, age: age, problem: problems.randomElement(using: &random)!)
            guard isClear(status(report, home: home)) else { continue }
            #expect(!hasDamage && age <= 45)
            for alert in report.snapshot!.alerts {
                let touches = alert.regions.contains { catalog.contains($0, home) || catalog.contains(home, $0) }
                #expect(!touches)
            }
        }
    }
}

@Suite struct EventTests {
    private func alert(_ level: AlertLevel, part: Bool = false, old: Bool = false) -> HomeStatus {
        .alert(HomeAlert(state: RegionState(level: level, isLevelStated: true, threat: .missiles, since: now, coverage: part ? .part([bilaRaion]) : .whole, recentLevel: old ? nil : level), home: kyivOblast))
    }
    private let calm = HomeStatus.clear(ClearConfirmation(at: now, exceptions: []))
    private let lost = HomeStatus.unknown(.noConnection, last: .nothing)

    private func names(_ steps: [(HomeStatus, Double?)]) -> [String] {
        var detector = HomeEventDetector()
        return steps.flatMap { detector.consume($0.0, age: $0.1.map { .seconds($0) }) }.map { String(describing: $0).components(separatedBy: "(")[0] }
    }

    @Test func reportsEveryChange() {
        #expect(names([(calm, 0), (alert(.yellow), 0), (alert(.yellow), 0), (alert(.red), 0), (calm, 0)]) == ["yellowStarted", "raisedToRed", "ended"])
        #expect(names([(alert(.red), 0)]) == ["redStarted"])
        #expect(names([(calm, 0), (alert(.yellow, part: true), 0), (alert(.yellow), 0)]) == ["partStarted", "yellowStarted"])
        #expect(names([(alert(.yellow), 0), (alert(.red, part: true), 0), (alert(.red), 0), (alert(.yellow), 0)]) == ["yellowStarted", "partStarted", "redStarted"])
        #expect(names([(alert(.red), 0), (alert(.yellow), 0), (alert(.red), 0)]) == ["redStarted", "raisedToRed"])
    }

    @Test func lossDoesNotEndAnAlert() {
        #expect(names([(alert(.red), 0), (lost, 60), (lost, 301), (lost, 400), (calm, 0)]) == ["redStarted", "connectionLost", "ended"])
        #expect(names([(alert(.red), 0), (lost, 60), (alert(.red), 0)]) == ["redStarted"])
        #expect(names([(lost, nil), (lost, nil)]) == [])
    }

    /// While the Mac sleeps nothing can be confirmed. That is not a lost connection.
    @Test func sleepIsNotALoss() {
        var detector = HomeEventDetector()
        _ = detector.consume(calm, age: .zero)
        #expect(detector.consume(lost, age: .seconds(4000), canReportLoss: false).isEmpty)
        #expect(detector.consume(lost, age: .seconds(4060)) == [.connectionLost])
    }

    /// The end was not seen, so nobody knows how long the alert lasted.
    @Test func unseenEndHasNoDuration() {
        var detector = HomeEventDetector()
        _ = detector.consume(alert(.red), age: .zero)
        _ = detector.consume(lost, age: .seconds(4000), canReportLoss: false)
        guard case .ended(let end)? = detector.consume(calm, age: .zero).first else { Issue.record("No end"); return }
        #expect(end.state.since == nil)
    }

    @Test func tokenIsReportedOnce() {
        let rejected = HomeStatus.unknown(.tokenRejected, last: .nothing)
        #expect(names([(rejected, nil), (rejected, nil), (calm, 0), (rejected, nil)]) == ["tokenRejected", "tokenRejected"])
    }

    @Test func oldAlertIsNotNews() {
        #expect(names([(alert(.red, old: true), 0), (alert(.red), 0), (alert(.red, old: true), 0)]) == ["redStarted", "ended"])
    }

    @Test func newHomeStartsAgain() {
        var detector = HomeEventDetector()
        _ = detector.consume(alert(.red), age: .zero)
        detector.homeChanged()
        #expect(detector.consume(calm, age: .zero).isEmpty)
    }

    /// What the banner shows after every step: "red", "unknown" or nothing.
    private func banner(_ steps: [HomeStatus], dismissAfter: Int? = nil) -> [String] {
        var detector = HomeEventDetector(), watch = BannerWatch()
        return steps.enumerated().map { index, status in
            let content = watch.consume(status, detector.consume(status, age: .zero))
            if index == dismissAfter { watch.dismiss() }
            return switch content { case .red: "red"; case .unknown: "unknown"; case nil: "" }
        }
    }

    @Test func bannerIsForRedOnly() {
        #expect(banner([calm, alert(.yellow), alert(.red, part: true), calm, lost]) == ["", "", "", "", ""])
        #expect(banner([alert(.yellow), alert(.red), alert(.red), alert(.yellow), calm]) == ["", "red", "red", "", ""])
        #expect(banner([alert(.red, old: true), alert(.red)]) == ["", "red"])
    }

    /// A lost connection must not look like the end of the alert.
    @Test func bannerWaitsForAConfirmedEnd() {
        #expect(banner([alert(.red), lost, lost, alert(.red), lost, calm]) == ["red", "unknown", "unknown", "red", "unknown", ""])
        #expect(banner([lost, calm, lost]) == ["", "", ""])
    }

    @Test func closedBannerReturnsOnlyWithANewAlert() {
        #expect(banner([alert(.red), alert(.red), lost, calm, alert(.red)], dismissAfter: 0) == ["red", "", "", "", "red"])
        #expect(banner([alert(.red), alert(.yellow), alert(.red)], dismissAfter: 0) == ["red", "", "red"])
    }
}
