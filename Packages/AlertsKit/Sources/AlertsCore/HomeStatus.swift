import BaseCore
import Foundation

/// How much the last confirmed answer can be trusted. Counted apart from the requests,
/// so it also works when they hang.
public enum Freshness: Sendable, Equatable {
    case fresh, stale, lost
    static let staleAfter = Duration.seconds(45), lostAfter = Duration.seconds(300)

    public static func of(age: Duration?) -> Freshness {
        guard let age else { return .lost }
        return age <= staleAfter ? .fresh : age <= lostAfter ? .stale : .lost
    }

    public static func untilNextChange(age: Duration) -> Duration? {
        age <= staleAfter ? staleAfter - age : age <= lostAfter ? lostAfter - age : nil
    }
}

public struct HomeAlert: Sendable, Equatable {
    public var state: RegionState
    public var home: RegionID
}

/// Proof that there is no alert. Only this module can create it, so the interface cannot claim calm by mistake.
public struct ClearConfirmation: Sendable, Equatable {
    public let at: Date
    /// Communities at the front inside the region whose alert has lasted for weeks.
    public let exceptions: [RegionID]
    init(at: Date, exceptions: [RegionID]) { self.at = at; self.exceptions = exceptions }
}

public enum HomeStatus: Sendable, Equatable {
    public enum Reason: Sendable, Equatable { case loading, noConnection, incomplete, tokenRejected, tokenMissing, tokenLocked, homeNotSet }
    public enum Last: Sendable, Equatable { case nothing, calm(Date), alert(HomeAlert, Date) }

    case clear(ClearConfirmation)
    case alert(HomeAlert)
    case unknown(Reason, last: Last)

    public static func evaluate(report: AlertsReport, home: RegionID?, catalog: RegionCatalog, uptime: Duration) -> HomeStatus {
        guard let home else { return .unknown(.homeNotSet, last: .nothing) }
        guard let snapshot = report.snapshot, let confirmedAt = report.confirmedAt, let confirmedWall = report.confirmedWall else {
            return .unknown(reason(report.problem) ?? .loading, last: .nothing)
        }
        let alert = snapshot.state(of: home, catalog).map { HomeAlert(state: $0, home: home) }
        guard Freshness.of(age: uptime - confirmedAt) == .fresh else {
            let last: Last = alert.map { .alert($0, confirmedWall) } ?? (snapshot.isComplete ? .calm(confirmedWall) : .nothing)
            return .unknown(reason(report.problem) ?? .noConnection, last: last)
        }
        if let alert { return .alert(alert) }
        guard snapshot.isComplete else { return .unknown(.incomplete, last: .nothing) }
        let exceptions = Set(snapshot.inside(home, catalog).flatMap(\.regions)).filter { catalog.contains(home, $0) }.sorted()
        return .clear(ClearConfirmation(at: confirmedWall, exceptions: exceptions))
    }

    private static func reason(_ problem: FeedProblem?) -> Reason? {
        switch problem {
        case nil: nil
        case .tokenRejected: .tokenRejected
        case .tokenMissing: .tokenMissing
        case .tokenLocked: .tokenLocked
        default: .noConnection
        }
    }
}

/// Something the user should hear about.
public enum HomeEvent: Sendable, Equatable {
    case redStarted(HomeAlert), yellowStarted(HomeAlert), raisedToRed(HomeAlert), partStarted(HomeAlert)
    case ended(HomeAlert), connectionLost, tokenRejected, tokenLocked
}

/// Compares confirmed states only. "Red, unknown, calm" therefore still reports the end.
public struct HomeEventDetector: Sendable {
    /// Alerts that have lasted for weeks count as calm: only what comes on top of them is news.
    private var last: HomeAlert?
    private var isLossReported = false
    private var isTokenReported = false
    private var isLockReported = false

    public init() {}

    /// The new home has its own alerts. Those of the old one do not "end".
    public mutating func homeChanged() { last = nil }

    /// `age` is the age of the last confirmed answer, nil if there was none.
    /// `canReportLoss` is false while the Mac sleeps and shortly after: nothing could be confirmed then.
    public mutating func consume(_ status: HomeStatus, age: Duration?, canReportLoss: Bool = true) -> [HomeEvent] {
        switch status {
        case .unknown(let reason, _):
            // The alert may end unseen now, so its end must not claim how long it lasted.
            if Freshness.of(age: age) == .lost { last?.state.since = nil }
            if reason == .tokenRejected {
                defer { isTokenReported = true }
                return isTokenReported ? [] : [.tokenRejected]
            }
            if reason == .tokenLocked {
                defer { isLockReported = true }
                return isLockReported ? [] : [.tokenLocked]
            }
            // Only for a connection that worked before: at launch the panel says it itself.
            if reason == .noConnection, let age, Freshness.of(age: age) == .lost, canReportLoss, !isLossReported {
                isLossReported = true
                return [.connectionLost]
            }
            return []
        case .clear:
            isLossReported = false
            isTokenReported = false
            isLockReported = false
            defer { last = nil }
            return last.map { [.ended($0)] } ?? []
        case .alert(let alert):
            isLossReported = false
            isTokenReported = false
            isLockReported = false
            let old = last
            guard !alert.state.isLongRunning else {
                last = nil
                return old.map { [.ended($0)] } ?? []
            }
            last = alert
            // The time of the first alert, for "lasted 1 h 12 min".
            if let old, let since = old.state.since { last?.state.since = min(since, alert.state.since ?? since) }
            guard rank(alert) > rank(old) else { return [] }
            if alert.state.isPart { return [.partStarted(alert)] }
            if alert.state.recentLevel == .yellow { return [.yellowStarted(alert)] }
            return [old?.state.recentLevel == .yellow ? .raisedToRed(alert) : .redStarted(alert)]
        }
    }

    private func rank(_ alert: HomeAlert?) -> Int {
        guard let state = alert?.state else { return 0 }
        return (state.recentLevel == .red ? 2 : 0) + (state.isPart ? 1 : 2)
    }
}
