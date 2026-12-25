import BaseCore
import Foundation
import Synchronization
import Testing
import TestSupport
@testable import AlertsCore

@Suite(.serialized) struct PollerTests {
    private let time = FakeTime()
    private let token = APIToken("made-up")!
    private static let dated = ["Last-Modified": "Thu, 24 Dec 2026 17:40:00 GMT", "Date": "Thu, 24 Dec 2026 17:41:00 GMT"]

    private final class Reader: Sendable {
        let all = Mutex<[AlertsReport]>([])
        var last: AlertsReport { all.withLock { $0.last ?? AlertsReport() } }
    }

    private func start(_ server: FakeServer, token: APIToken?) async -> (AlertsPoller, Reader) {
        let poller = AlertsPoller(client: AlertsClient(transport: server), catalog: catalog, time: time.source)
        let reader = Reader()
        Task { for await report in poller.reports { reader.all.withLock { $0.append(report) } } }
        await poller.start(token.map { .found($0) } ?? .missing)
        await time.settle()
        return (poller, reader)
    }

    @Test func asksEvery15SecondsAndFullyEveryFourthTime() async {
        let server = FakeServer(.json(evening, headers: Self.dated), time: time)
        let (poller, reader) = await start(server, token: token)
        server.answer(.status(304))
        await time.advance(.seconds(31))
        server.next(.status(304), .json(evening, headers: Self.dated))
        await time.advance(.seconds(60))
        #expect(server.times == [0, 15, 30, 45, 60, 75, 90])
        #expect(server.requests.map { $0.value(forHTTPHeaderField: "If-Modified-Since") != nil } == [false, true, true, true, false, true, true])
        #expect(server.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer made-up" })
        #expect(reader.last.problem == nil)
        #expect(reader.last.confirmedAt == .seconds(1090))
        await poller.stop()
    }

    /// macOS does not let the app read the token. Nothing is asked, and the answer of the user is used at once.
    @Test func lockedTokenIsNotAMissingOne() async {
        let server = FakeServer(.json(evening, headers: Self.dated), time: time)
        let poller = AlertsPoller(client: AlertsClient(transport: server), catalog: catalog, time: time.source)
        let reader = Reader()
        Task { for await report in poller.reports { reader.all.withLock { $0.append(report) } } }
        await poller.start(.locked)
        await time.settle()
        #expect(reader.last.problem == .tokenLocked)
        #expect(server.requests.isEmpty)
        await poller.start(.found(token))
        await time.settle()
        #expect(server.requests.count == 1)
        #expect(reader.last.problem == nil && reader.last.confirmedAt == .seconds(1000))
        await poller.start(.missing)
        await time.advance(.seconds(20))
        #expect(reader.last.problem == .tokenMissing)
        await poller.stop()
    }

    @Test func doesNotTrustAReferenceOfThisSecond() async {
        let server = FakeServer(.json(evening, headers: ["Last-Modified": "Thu, 24 Dec 2026 17:41:00 GMT", "Date": "Thu, 24 Dec 2026 17:41:01 GMT"]), time: time)
        let (poller, _) = await start(server, token: token)
        await time.advance(.seconds(15))
        #expect(server.requests.count == 2)
        #expect(server.requests.allSatisfy { $0.value(forHTTPHeaderField: "If-Modified-Since") == nil })
        await poller.stop()
    }

    @Test func survivesTwoLostRequestsWithoutAGap() async {
        let server = FakeServer(.json(evening), time: time)
        let (poller, reader) = await start(server, token: token)
        server.next(.error(.timedOut), .error(.notConnectedToInternet))
        await time.advance(.seconds(26))
        #expect(server.times == [0, 15, 20, 25])
        #expect(reader.all.withLock { $0.map(\.problem) } == [nil, .timedOut, .offline, nil])
        await poller.stop()
    }

    @Test func slowsDownWhenOfflineForLong() async {
        let server = FakeServer(.error(.notConnectedToInternet), time: time)
        let (poller, _) = await start(server, token: token)
        await time.advance(.seconds(600))
        let times = server.times
        #expect(times.last! - times[times.count - 2] == 15)
        for start in times { #expect(times.count { $0 >= start && $0 < start + 60 } <= AlertsPoller.requestsPerMinute) }
        await poller.stop()
    }

    @Test func obeysTheServer() async {
        let server = FakeServer(.status(429, headers: ["Retry-After": "90"]), time: time)
        let (poller, reader) = await start(server, token: token)
        await time.advance(.seconds(89))
        #expect(server.times == [0])
        #expect(reader.last.problem == .rateLimited)
        server.answer(.status(503))
        await time.advance(.seconds(60))
        #expect(server.times == [0, 90, 110])
        #expect(reader.last.problem == .server(503))
        await poller.stop()
    }

    @Test func rejectedTokenKeepsTheLastSnapshot() async {
        let server = FakeServer(.json(evening), time: time)
        let (poller, reader) = await start(server, token: token)
        server.answer(.status(401))
        await time.advance(.seconds(74))
        #expect(server.times == [0, 15])
        #expect(reader.last.problem == .tokenRejected)
        #expect(reader.last.snapshot != nil && reader.last.confirmedAt == .seconds(1000))
        await poller.stop()
    }

    @Test func adoptsOnlyAWorkingToken() async {
        let server = FakeServer(.status(401), time: time)
        let (poller, reader) = await start(server, token: nil)
        #expect(server.requests.isEmpty)
        #expect(reader.last.problem == .tokenMissing)
        #expect(await poller.adopt(token) == .tokenRejected)
        server.answer(.json(evening))
        #expect(await poller.adopt(token) == nil)
        await time.settle()
        #expect(reader.last.snapshot?.isComplete == true)
        await time.advance(.seconds(15))
        #expect(server.requests.count >= 3)
        await poller.stop()
    }

    @Test func emptyListIsAskedAgain() async {
        let server = FakeServer(.json(evening), time: time)
        let (poller, reader) = await start(server, token: token)
        server.answer(.json(json([]), headers: Self.dated))
        await time.advance(.seconds(15))
        #expect(reader.last.snapshot?.alerts.isEmpty == false)
        await time.advance(.seconds(2))
        #expect(reader.last.snapshot?.alerts.isEmpty == true)
        #expect(server.times == [0, 15, 17])
        await poller.stop()
    }

    @Test func incompleteAnswerIsAskedInFull() async {
        let server = FakeServer(.json(json([["id": 1]]), headers: Self.dated), time: time)
        let (poller, reader) = await start(server, token: token)
        await time.advance(.seconds(15))
        #expect(server.requests.last?.value(forHTTPHeaderField: "If-Modified-Since") == nil)
        #expect(reader.last.snapshot?.isComplete == false)
        await poller.stop()
    }

    @Test func wakesUpFast() async {
        let server = FakeServer(.json(evening), time: time)
        let (poller, reader) = await start(server, token: token)
        time.jump(.seconds(3600))
        server.next(.error(.notConnectedToInternet), .error(.notConnectedToInternet))
        await poller.refresh(.wake)
        await time.advance(.seconds(3))
        #expect(server.resets == 1)
        #expect(server.times == [0, 3600, 3601, 3603])
        #expect(reader.last.problem == nil)
        await poller.stop()
    }

    @Test func panelAsksOnlyWhenNeeded() async {
        let server = FakeServer(.json(evening), time: time)
        let (poller, _) = await start(server, token: token)
        await time.advance(.seconds(3))
        await poller.refresh(.panelOpened)
        await time.advance(.seconds(4))
        #expect(server.times == [0])
        await poller.refresh(.panelOpened)
        await time.settle()
        #expect(server.times == [0, 7])
        // Pressing the button all the time does not break the limit.
        for _ in 0..<60 { await poller.refresh(.userRequest); await time.advance(.seconds(1)) }
        let times = server.times
        for start in times { #expect(times.count { $0 >= start && $0 < start + 60 } <= AlertsPoller.requestsPerMinute) }
        await poller.stop()
    }

    @Test func cachedAnswerIsOlder() async {
        let server = FakeServer(.json(evening, headers: ["Age": "20"]), time: time)
        let (poller, reader) = await start(server, token: token)
        #expect(reader.last.confirmedAt == .seconds(980))
        await poller.stop()
    }
}

@Suite struct ClientTests {
    @Test func tokenNeverShows() {
        let token = APIToken("  secret-value\n")!
        #expect("\(token)" == "<token>")
        #expect(String(reflecting: token) == "<token>")
        var dumped = ""
        dump(token, to: &dumped)
        #expect(!dumped.contains("secret"))
        #expect(token.secret == "secret-value")
        for bad in ["", "  ", "a b", "a\nb", "токен"] { #expect(APIToken(bad) == nil) }
    }

    @Test(arguments: [(500, FeedProblem.server(500)), (403, .server(403)), (302, .server(302)), (401, .tokenRejected), (429, .rateLimited)])
    func readsErrors(_ code: Int, _ problem: FeedProblem) async {
        let client = AlertsClient(transport: FakeServer(.status(code), time: FakeTime()))
        #expect(await client.fetchActive(token: APIToken("t")!, ifModifiedSince: nil) == .failed(problem, retryAfter: nil))
    }

    @Test func htmlIsNotCalm() async {
        let client = AlertsClient(transport: FakeServer(.json(Data("<html>".utf8)), time: FakeTime()))
        #expect(await client.fetchActive(token: APIToken("t")!, ifModifiedSince: nil) == .failed(.malformed, retryAfter: nil))
    }
}
