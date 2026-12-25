import BaseCore
import Foundation

/// Everything known at the moment. Missing one report loses nothing.
public struct AlertsReport: Sendable, Equatable {
    public var snapshot: AlertsSnapshot?
    /// `TimeSource.uptime` at which the snapshot was certainly true: the start of the request that confirmed it.
    public var confirmedAt: Duration?
    public var confirmedWall: Date?
    /// Why the last request failed. nil after a success.
    public var problem: FeedProblem?

    public init(snapshot: AlertsSnapshot? = nil, confirmedAt: Duration? = nil, confirmedWall: Date? = nil, problem: FeedProblem? = nil) {
        self.snapshot = snapshot
        self.confirmedAt = confirmedAt
        self.confirmedWall = confirmedWall
        self.problem = problem
    }
}

/// Decides when to ask. One loop makes all requests, so two never run at once.
public actor AlertsPoller {
    public enum Reason: Sendable { case panelOpened, wake, userRequest }

    static let interval = Duration.seconds(15)
    static let fullEvery = 4
    static let requestsPerMinute = 8

    /// For one consumer.
    public nonisolated let reports: AsyncStream<AlertsReport>
    private let output: AsyncStream<AlertsReport>.Continuation
    private let client: AlertsClient
    private let catalog: RegionCatalog
    private let time: TimeSource

    private var token: APIToken?
    private var isTokenLocked = false
    private var report = AlertsReport()
    private var validator: String?
    private var answersSinceFull = 0
    private var isConfirmingEmptyList = false
    private var firstFailure: Duration?
    private var serverErrors = 0
    private var quickRetries: [Duration] = []
    private var requestTimes: [Duration] = []

    private var loop: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var isAsked = false

    public init(client: AlertsClient, catalog: RegionCatalog, time: TimeSource = .live) {
        self.client = client
        self.catalog = catalog
        self.time = time
        (reports, output) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Also called later, when the Keychain gives another answer.
    public func start(_ reading: TokenReading) {
        token = if case .found(let token) = reading { token } else { nil }
        isTokenLocked = reading == .locked
        guard loop == nil else { return askNow() }
        loop = Task { await run() }
    }

    public func stop() {
        loop?.cancel()
        nap?.cancel()
        loop = nil
        output.finish()
    }

    /// Tries a token without giving up the current one. The new one is used only if the server accepts it.
    public func adopt(_ candidate: APIToken) async -> FeedProblem? {
        let start = time.uptime(), wall = time.wall()
        requestTimes.append(start)
        let outcome = await client.fetchActive(token: candidate, ifModifiedSince: nil)
        if case .failed(let problem, _) = outcome { return problem }
        token = candidate
        apply(outcome, start: start, wall: wall)
        askNow()
        return nil
    }

    public func refresh(_ reason: Reason) {
        switch reason {
        case .panelOpened:
            if let last = requestTimes.last, time.uptime() - last < .seconds(5) { return }
        case .wake:
            client.resetConnection()
            // The network needs a moment after the Mac wakes up.
            quickRetries = [.seconds(1), .seconds(2), .seconds(4)]
        case .userRequest:
            break
        }
        askNow()
    }

    private func askNow() {
        isAsked = true
        nap?.cancel()
    }

    private func run() async {
        while !Task.isCancelled {
            isAsked = false
            let pause = await askOnce()
            if !isAsked { await sleep(max(pause, untilAllowed()), canBeCut: true) }
            // Asked to hurry: still never faster than the server allows.
            await sleep(untilAllowed(), canBeCut: false)
        }
    }

    /// Zero while fewer than eight requests were made in the last minute.
    private func untilAllowed() -> Duration {
        let now = time.uptime()
        requestTimes.removeAll { now - $0 >= .seconds(60) }
        guard requestTimes.count >= Self.requestsPerMinute else { return .zero }
        return .seconds(60) - (now - requestTimes[requestTimes.count - Self.requestsPerMinute])
    }

    private func sleep(_ duration: Duration, canBeCut: Bool) async {
        guard duration > .zero, !Task.isCancelled else { return }
        let nap = Task { [time] in _ = try? await time.sleep(duration, .milliseconds(200)) }
        if canBeCut { self.nap = nap }
        await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
        if canBeCut { self.nap = nil }
    }

    /// Makes one request and returns the pause before the next one.
    private func askOnce() async -> Duration {
        guard let token else {
            report.problem = isTokenLocked ? .tokenLocked : .tokenMissing
            output.yield(report)
            return .seconds(3600)
        }
        let start = time.uptime(), wall = time.wall()
        requestTimes.append(start)
        let reference = answersSinceFull < Self.fullEvery - 1 && report.snapshot?.isComplete == true && !isConfirmingEmptyList ? validator : nil
        let outcome = await client.fetchActive(token: token, ifModifiedSince: reference)
        // The token was replaced while we were waiting: this answer belongs to the old one.
        guard token == self.token, !Task.isCancelled else { return .zero }
        return apply(outcome, start: start, wall: wall)
    }

    @discardableResult
    private func apply(_ outcome: FetchOutcome, start: Duration, wall: Date) -> Duration {
        defer { output.yield(report) }
        switch outcome {
        case .modified(let payload, let validator, let age):
            succeeded()
            // Two regions have been under a permanent alert for years, so an empty list is more likely a mistake.
            if payload.records.isEmpty, payload.rejectedCount == 0, !isConfirmingEmptyList {
                isConfirmingEmptyList = true
                return .seconds(2)
            }
            isConfirmingEmptyList = payload.records.isEmpty
            answersSinceFull = 0
            self.validator = validator
            report.snapshot = AlertsSnapshot(payload: payload, catalog: catalog, now: wall)
            confirm(start: start, wall: wall, age: age)
            return Self.interval
        case .notModified(let age):
            succeeded()
            answersSinceFull += 1
            // Without a snapshot there is nothing to confirm. It cannot happen, but it must not look like calm.
            guard report.snapshot != nil else { validator = nil; return .seconds(5) }
            confirm(start: start, wall: wall, age: age)
            return Self.interval
        case .failed(let problem, let retryAfter):
            report.problem = problem
            answersSinceFull = Self.fullEvery
            switch problem {
            case .tokenRejected, .tokenMissing, .tokenLocked:
                return .seconds(60)
            case .rateLimited, .server, .malformed:
                serverErrors += 1
                let pause = min(Duration.seconds(5 * (1 << min(serverErrors, 4))), .seconds(60))
                return min(max(pause, retryAfter ?? .zero), .seconds(300))
            case .offline, .timedOut:
                if !quickRetries.isEmpty { return quickRetries.removeFirst() }
                let since = firstFailure ?? start
                firstFailure = since
                return start - since > .seconds(300) ? Self.interval : .seconds(5)
            }
        }
    }

    private func succeeded() {
        report.problem = nil
        firstFailure = nil
        serverErrors = 0
        quickRetries = []
    }

    private func confirm(start: Duration, wall: Date, age: Duration) {
        report.confirmedAt = start - age
        report.confirmedWall = wall.addingTimeInterval(-age.seconds)
    }
}
