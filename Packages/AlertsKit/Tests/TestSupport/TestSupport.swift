import BaseCore
import Foundation
import Synchronization

public let map = try! MapFile(data: Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../../../AlertsMap/Resources/map.bin")))
public let catalog = map.catalog

/// Waits for work that has no clock of its own.
public func eventually(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<3000 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(1))
    }
    return false
}

/// Time that moves only when the test says so.
public final class FakeTime: Sendable {
    private struct Sleeper { let id: Int; let until: Duration; let continuation: CheckedContinuation<Void, any Error> }
    private struct State { var now = Duration.seconds(1000); var sleepers: [Sleeper] = []; var next = 0; var cancelled: Set<Int> = [] }
    private let state = Mutex(State())
    private let start: Date

    public init(_ start: Date = ServerDate.parse("2026-12-24T17:41:00Z")!) { self.start = start }

    public var uptime: Duration { state.withLock { $0.now } }

    public var source: TimeSource {
        TimeSource(
            uptime: { self.uptime },
            wall: { self.start.addingTimeInterval(self.uptime.seconds - 1000) },
            sleep: { duration, _ in
                let id = self.state.withLock { $0.next += 1; return $0.next }
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { continuation in
                        let isCancelled = self.state.withLock { state in
                            if state.cancelled.contains(id) { return true }
                            state.sleepers.append(Sleeper(id: id, until: state.now + duration, continuation: continuation))
                            return false
                        }
                        if isCancelled { continuation.resume(throwing: CancellationError()) }
                    }
                } onCancel: {
                    let sleeper = self.state.withLock { state -> Sleeper? in
                        state.cancelled.insert(id)
                        guard let index = state.sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                        return state.sleepers.remove(at: index)
                    }
                    sleeper?.continuation.resume(throwing: CancellationError())
                }
            }
        )
    }

    /// Lets every task run until all of them wait again: something sleeps, and nothing new for several rounds in a row.
    /// Without a sleeper an answer is still being read, which can take long on a busy Mac.
    public func settle() async {
        var quiet = 0, seen = -1, rounds = 0
        while quiet < 8, rounds < 3000 {
            try? await Task.sleep(for: .milliseconds(1))
            let (steps, isAsleep) = state.withLock { ($0.next + $0.cancelled.count, !$0.sleepers.isEmpty) }
            quiet = steps == seen && isAsleep ? quiet + 1 : 0
            seen = steps
            rounds += 1
        }
    }

    public func advance(_ duration: Duration) async {
        let target = uptime + duration
        await settle()
        while true {
            let sleeper = state.withLock { state -> Sleeper? in
                guard let index = state.sleepers.indices.min(by: { state.sleepers[$0].until < state.sleepers[$1].until }),
                      state.sleepers[index].until <= target else { return nil }
                let sleeper = state.sleepers.remove(at: index)
                state.now = max(state.now, sleeper.until)
                return sleeper
            }
            guard let sleeper else { break }
            sleeper.continuation.resume()
            await settle()
        }
        state.withLock { $0.now = target }
        await settle()
    }

    /// The Mac slept: time passed, but nothing ran.
    public func jump(_ duration: Duration) { state.withLock { $0.now += duration } }
}

/// A server that answers with what the test prepared, and remembers the requests.
public final class FakeServer: HTTPTransport {
    public enum Answer: Sendable { case json(Data, headers: [String: String] = [:]), status(Int, headers: [String: String] = [:]), error(URLError.Code) }
    private struct State { var answer: Answer; var queue: [Answer] = []; var requests: [(at: Duration, request: URLRequest)] = []; var resets = 0 }
    private let state: Mutex<State>
    public let time: FakeTime

    public init(_ answer: Answer, time: FakeTime) { state = Mutex(State(answer: answer)); self.time = time }

    public var requests: [URLRequest] { state.withLock { $0.requests.map(\.request) } }
    public var times: [Double] { state.withLock { $0.requests.map { ($0.at - .seconds(1000)).seconds } } }
    public var resets: Int { state.withLock { $0.resets } }
    public func answer(_ answer: Answer) { state.withLock { $0.answer = answer } }
    public func next(_ answers: Answer...) { state.withLock { $0.queue += answers } }
    public func reset() { state.withLock { $0.resets += 1 } }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let at = time.uptime
        let answer = state.withLock { state in
            state.requests.append((at, request))
            return state.queue.isEmpty ? state.answer : state.queue.removeFirst()
        }
        func response(_ code: Int, _ headers: [String: String]) -> HTTPURLResponse {
            HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!
        }
        switch answer {
        case .json(let data, let headers): return (data, response(200, headers))
        case .status(let code, let headers): return (Data(), response(code, headers))
        case .error(let code): throw URLError(code)
        }
    }
}

/// The last value of a stream and all before it.
public final class Reader<Value: Sendable>: Sendable {
    private let values = Mutex<[Value]>([])
    public init(_ stream: AsyncStream<Value>) {
        Task { for await value in stream { values.withLock { $0.append(value) } } }
    }
    public var all: [Value] { values.withLock { $0 } }
    public var last: Value? { values.withLock { $0.last } }
}
