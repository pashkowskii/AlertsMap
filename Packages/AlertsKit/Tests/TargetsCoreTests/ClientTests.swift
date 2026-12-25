import BaseCore
import Foundation
import Synchronization
import Testing
import TestSupport
@testable import TargetsCore

final class FakeSocket: MessageSocket {
    private struct State { var queue: [Result<Data, SocketFailure>] = []; var waiting: CheckedContinuation<Data, any Error>?; var isClosed = false }
    private let state = Mutex(State())
    var isClosed: Bool { state.withLock { $0.isClosed } }

    func send(_ data: Data) { deliver(.success(data)) }
    func fail(_ failure: SocketFailure = .closed) { deliver(.failure(failure)) }
    private func deliver(_ result: Result<Data, SocketFailure>) {
        let waiting = state.withLock { state in
            if state.waiting == nil { state.queue.append(result) }
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume(with: result.mapError { $0 })
    }

    func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let ready: Result<Data, SocketFailure>? = state.withLock { state in
                if state.isClosed { return .failure(.closed) }
                if !state.queue.isEmpty { return state.queue.removeFirst() }
                state.waiting = continuation
                return nil
            }
            if let ready { continuation.resume(with: ready.mapError { $0 }) }
        }
    }

    func close() {
        let waiting = state.withLock { state in
            state.isClosed = true
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume(throwing: SocketFailure.closed)
    }
}

@Suite(.serialized) final class ClientTests: Sendable {
    private let time = FakeTime(base)
    private let sockets = Mutex<[(socket: FakeSocket, at: Duration)]>([])
    private var last: FakeSocket { sockets.withLock { $0.last!.socket } }
    private var openings: [Double] { sockets.withLock { $0.map { ($0.at - .seconds(1000)).seconds } } }

    private func make(rest answer: FakeServer.Answer = .error(.notConnectedToInternet), failing: SocketFailure? = nil) -> (TargetsClient, Reader<TargetsSnapshot>, FakeServer) {
        let server = FakeServer(answer, time: time)
        let client = TargetsClient(connect: { [sockets = self] in
            let socket = FakeSocket()
            if let failing { socket.fail(failing) }
            sockets.sockets.withLock { $0.append((socket, sockets.time.uptime)) }
            return socket
        }, rest: server, catalog: catalog, userAgent: "AlertsMap/test", time: time.source, jitter: { 1 })
        return (client, Reader(client.snapshots), server)
    }

    /// The server time of the fake clock.
    private var now: Date { base.addingTimeInterval((time.uptime - .seconds(1000)).seconds) }

    private func live() async -> (TargetsClient, Reader<TargetsSnapshot>, FakeServer) {
        let made = make()
        await made.0.setWanted(true)
        await time.settle()
        last.send(snapshotFrame([record()], at: now))
        #expect(await eventually { made.1.last?.targets.count == 1 })
        return made
    }

    @Test func nothingHappensUntilWanted() async {
        let (client, _, server) = make()
        await client.retryNow(dropsConnection: true)
        await client.setWanted(false)
        #expect(openings.isEmpty && server.requests.isEmpty)
    }

    @Test func silenceClosesTheConnection() async {
        let (client, reader, _) = await live()
        await time.advance(.seconds(29))
        #expect(openings.count == 1)
        last.send(frame("heartbeat", at: now))
        await time.settle()
        await time.advance(.seconds(29))
        #expect(openings.count == 1)
        await time.advance(.seconds(3))
        #expect(openings.count == 2)
        #expect(reader.last?.targets.count == 1)
        #expect(reader.last?.link(uptime: time.uptime) == .reconnecting)
        await client.stop()
    }

    @Test func waitsLongerAfterEachFailure() async {
        let (client, reader, server) = make(failing: .closed)
        await client.setWanted(true)
        await time.advance(.seconds(125))
        #expect(openings == [0, 1, 3, 7, 15, 30, 60, 120])
        #expect(reader.last?.link(uptime: time.uptime) == .unavailable)
        #expect(server.requests.count == 9)
        await client.stop()
    }

    @Test func obeysARefusal() async {
        let (client, reader, _) = make(failing: .refused(retryAfter: .seconds(90)))
        await client.setWanted(true)
        await time.advance(.seconds(89))
        #expect(openings == [0])
        #expect(reader.last?.link(uptime: time.uptime) == .refused)
        await client.stop()
    }

    @Test func requestsReplaceTheStreamWhileItIsDown() async {
        let body = data(["epoch": "a", "seq": 5, "serverTime": base.ISO8601Format(), "threats": [record()]])
        let (client, reader, server) = make(rest: .json(body, headers: ["ETag": "\"1\""]), failing: .closed)
        await client.setWanted(true)
        #expect(await eventually { reader.last?.targets.count == 1 })
        #expect(reader.last?.link(uptime: time.uptime) == .live)
        await time.settle()
        // An older answer of the same server run is dropped, a new run is accepted.
        server.answer(.json(data(["epoch": "a", "seq": 4, "threats": []])))
        await time.advance(.seconds(16))
        #expect(reader.last?.targets.count == 1)
        #expect(server.requests.last?.value(forHTTPHeaderField: "If-None-Match") == "\"1\"")
        server.answer(.json(data(["epoch": "b", "seq": 1, "threats": []])))
        await time.advance(.seconds(15))
        #expect(await eventually { reader.last?.targets.isEmpty == true })
        for request in server.requests {
            #expect(request.url == Neptun.threats)
            let headers = (request.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() }
            #expect(headers.allSatisfy { ["user-agent", "if-none-match"].contains($0) })
        }
        await client.stop()
    }

    @Test func threeBadMessagesCloseTheConnection() async {
        let (client, reader, _) = await live()
        let first = last
        for _ in 0..<3 { first.send(Data("nonsense".utf8)) }
        #expect(await eventually { first.isClosed })
        #expect(reader.last?.targets.count == 1)
        await client.stop()
    }

    @Test func manyChangesGiveFewUpdates() async {
        let (client, reader, _) = await live()
        await time.advance(.seconds(3))
        let before = reader.all.count
        for i in 0..<1000 { last.send(frame("upsert", record(["id": "t\(i)", "updatedAt": ago(1)]), at: now)) }
        try? await Task.sleep(for: .milliseconds(300))
        await time.advance(.seconds(2.1))
        #expect(await eventually { reader.last?.targets.count == 500 })
        #expect(reader.all.count - before <= 2)
        await client.stop()
    }

    @Test func closesAMinuteAfterThePanel() async {
        let (client, reader, _) = await live()
        await client.setWanted(false)
        await time.advance(.seconds(20))
        await client.setWanted(true)
        last.send(frame("heartbeat", at: now))
        await time.settle()
        #expect(openings.count == 1)
        await client.setWanted(false)
        for _ in 0..<4 { await time.advance(.seconds(14)); last.send(frame("heartbeat", at: now)); await time.settle() }
        #expect(!last.isClosed)
        await time.advance(.seconds(5))
        #expect(last.isClosed)
        #expect(await eventually { reader.last == TargetsSnapshot() })
        #expect(openings.count == 1)
    }

    @Test func wakesUpWithANewConnection() async {
        let (client, reader, _) = await live()
        await client.stop()
        #expect(await eventually { reader.last?.targets.isEmpty == true })
        time.jump(.seconds(1200))
        await client.retryNow(dropsConnection: true)
        await time.settle()
        #expect(openings.count == 2)
        await client.stop()
    }

    @Test func networkChangeReconnectsAtOnce() async {
        let (client, _, _) = await live()
        await client.retryNow(dropsConnection: true)
        #expect(await eventually { openings.count == 2 })
        #expect(openings == [0, 0])
        await client.stop()
    }

    @Test func wrongClockOfTheMacDoesNotMatter() async {
        let (client, reader, _) = make()
        await client.setWanted(true)
        await time.settle()
        // The server is ten minutes ahead of the Mac.
        let ahead = base.addingTimeInterval(600)
        last.send(snapshotFrame([record(["updatedAt": ahead.ISO8601Format(), "confirmedAt": ahead.ISO8601Format()])], at: ahead))
        #expect(await eventually { reader.last?.targets.first?.confirmedAt == ahead })
        #expect(reader.last?.serverNow(uptime: time.uptime) == ahead)
        await client.stop()
    }

    @Test func oldDataStepsBackAndDisappears() {
        var snapshot = TargetsSnapshot()
        #expect(snapshot.link(uptime: .zero) == .off)
        snapshot.isOn = true
        #expect(snapshot.link(uptime: .zero) == .connecting)
        snapshot.confirmedAt = .zero
        #expect([10, 45, 61, 181].map { snapshot.link(uptime: .seconds($0)) } == [.live, .reconnecting, .outOfDate, .unavailable])
        #expect([10, 45, 61, 181].map { snapshot.opacity(uptime: .seconds($0)) } == [1, 1, 0.5, 0])
    }
}
