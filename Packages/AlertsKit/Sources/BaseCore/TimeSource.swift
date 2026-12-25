import Foundation

/// Clocks and sleeping. Tests replace it.
public struct TimeSource: Sendable {
    /// Monotonic, keeps counting while the Mac sleeps.
    public var uptime: @Sendable () -> Duration
    public var wall: @Sendable () -> Date
    public var sleep: @Sendable (_ duration: Duration, _ tolerance: Duration) async throws -> Void

    public init(
        uptime: @escaping @Sendable () -> Duration,
        wall: @escaping @Sendable () -> Date,
        sleep: @escaping @Sendable (_ duration: Duration, _ tolerance: Duration) async throws -> Void
    ) {
        self.uptime = uptime
        self.wall = wall
        self.sleep = sleep
    }

    public static let live: TimeSource = {
        let clock = ContinuousClock()
        let start = clock.now
        return TimeSource(
            uptime: { start.duration(to: clock.now) },
            wall: { Date() },
            sleep: { try await clock.sleep(for: $0, tolerance: $1) }
        )
    }()
}

extension Duration {
    public var seconds: Double {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
