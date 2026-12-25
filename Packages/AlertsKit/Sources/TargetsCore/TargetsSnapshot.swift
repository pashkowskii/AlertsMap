import BaseCore
import Foundation

/// Everything the map shows about targets. It says nothing about alerts.
public struct TargetsSnapshot: Sendable, Equatable {
    public enum Link: Sendable, Equatable { case off, connecting, live, reconnecting, outOfDate, unavailable, refused }

    public var isOn = false
    /// Sorted by id.
    public var targets: [Target] = []
    public var isTruncated = false
    public var isPartlyUnreadable = false
    /// `TimeSource.uptime` of the last sign that the data is current.
    public var confirmedAt: Duration?
    public var hasFailed = false
    public var isRefused = false
    /// The time of the server at uptime zero. The clock of the Mac is not used, it may be wrong.
    var serverStart: Date?

    public init() {}

    public func serverNow(uptime: Duration) -> Date? { serverStart?.addingTimeInterval(uptime.seconds) }

    public func link(uptime: Duration) -> Link {
        guard isOn else { return .off }
        guard let confirmedAt else { return isRefused ? .refused : hasFailed ? .unavailable : .connecting }
        return switch uptime - confirmedAt {
        case ...(.seconds(30)): .live
        case .seconds(180)...: isRefused ? .refused : .unavailable
        case _ where isRefused: .refused
        case ...(.seconds(60)): .reconnecting
        default: .outOfDate
        }
    }

    /// How visible the marks may be: old data steps back, very old data disappears.
    public func opacity(uptime: Duration) -> Double {
        guard isOn, let confirmedAt else { return 0 }
        let age = uptime - confirmedAt
        return age < .seconds(60) ? 1 : age < .seconds(180) ? 0.5 : 0
    }
}
