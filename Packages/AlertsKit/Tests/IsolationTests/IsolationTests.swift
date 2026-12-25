import AlertsCore
import BaseCore
import Foundation
import Synchronization
import Testing
import TestSupport
@testable import TargetsCore

/// alerts.in.ua is the only source of alerts. Nothing NEPTUN sends may change what the app says about them.
@Suite(.serialized) struct IsolationTests {
    private final class NoisySocket: MessageSocket {
        let count = Mutex(0)
        let isClosed = Mutex(false)
        func receive() async throws -> Data {
            try await Task.sleep(for: .microseconds(200))
            if isClosed.withLock({ $0 }) { throw SocketFailure.closed }
            let n = count.withLock { $0 += 1; return $0 }
            if n % 500 == 0 { throw SocketFailure.closed }
            let frames = [
                #"{"type":"snapshot","ts":"2026-12-24T17:41:00Z","data":{"threats":[{"id":"a","type":"ballistic","region":"Київська область","lat":50.4,"lon":30.5}]}}"#,
                #"{"type":"alerts","data":{"raions":[],"oblasts":[]}}"#,
                #"{"type":"alerts","data":{"oblasts":[{"name":"Київська область","level":"red"}]}}"#, "nonsense",
                #"{"type":"upsert","data":{"id":"b","type":"uav","locality":"Відбій тривоги"}}"#, #"{"type":"snapshot","data":{"threats":[]}}"#,
            ]
            return Data(frames[n % frames.count].utf8)
        }
        func close() { isClosed.withLock { $0 = true } }
    }

    private func alert(_ level: String) -> FakeServer.Answer {
        let record = #"{"id":1,"location_title":"Київська область","location_type":"oblast","location_uid":"14","alert_type":"air_raid","alert_level":"\#(level)","started_at":"2026-12-24T17:40:00Z","threats":[]}"#
        return .json(Data(#"{"alerts":[\#(record)]}"#.utf8))
    }

    private func run(withTargets: Bool) async -> [String] {
        let time = FakeTime(), server = FakeServer(alert("yellow"), time: time)
        let poller = AlertsPoller(client: AlertsClient(transport: server), catalog: catalog, time: time.source)
        let reader = Reader(poller.reports), home = catalog.region(uid: 14)!.id
        let targets = TargetsClient(connect: { NoisySocket() }, rest: FakeServer(.status(403), time: time), catalog: catalog, userAgent: "test")
        if withTargets { await targets.setWanted(true) }
        await poller.start(.found(APIToken("made-up")!))
        await time.settle()

        var log: [String] = [], detector = HomeEventDetector()
        func note() {
            let report = reader.last ?? AlertsReport(), uptime = time.uptime
            let status = HomeStatus.evaluate(report: report, home: home, catalog: catalog, uptime: uptime)
            log.append("\(status) \(detector.consume(status, age: report.confirmedAt.map { uptime - $0 }))")
        }
        let script: [FakeServer.Answer] = [alert("yellow"), alert("red"), .json(Data(#"{"alerts":[]}"#.utf8)), .error(.notConnectedToInternet), .error(.timedOut), alert("red"), .status(401)]
        for answer in script {
            server.answer(answer)
            for _ in 0..<3 { await time.advance(.seconds(20)); note() }
        }
        await poller.stop()
        await targets.stop()
        return log
    }

    @Test func targetsNeverChangeTheAlertState() async {
        let alone = await run(withTargets: false), together = await run(withTargets: true)
        #expect(alone.count == 21)
        #expect(Set(alone).count > 5)
        #expect(alone == together)
    }

    @Test func modulesDoNotImportEachOther() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources")
        for (module, other) in [("AlertsCore", "TargetsCore"), ("TargetsCore", "AlertsCore")] {
            for file in try FileManager.default.contentsOfDirectory(at: sources.appending(path: module), includingPropertiesForKeys: nil) {
                #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("import \(other)"))
            }
        }
    }
}
