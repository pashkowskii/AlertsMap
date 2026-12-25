/// Decides what the banner above all windows shows. Only a red alert raises it.
/// Only the user or a confirmed end of red takes it down, so a lost connection never looks like the end.
public struct BannerWatch: Sendable {
    public enum Content: Sendable, Equatable { case red(HomeAlert), unknown }
    private var isRaised = false
    public private(set) var current: Content?

    public init() {}

    public mutating func dismiss() { (isRaised, current) = (false, nil) }

    public mutating func consume(_ status: HomeStatus, _ events: [HomeEvent]) -> Content? {
        current = next(status, events)
        return current
    }

    private mutating func next(_ status: HomeStatus, _ events: [HomeEvent]) -> Content? {
        if events.contains(where: \.isRed) { isRaised = true }
        guard isRaised else { return nil }
        switch status {
        case .alert(let alert) where alert.state.recentLevel == .red && !alert.state.isPart: return .red(alert)
        case .unknown: return .unknown
        case .alert, .clear:
            isRaised = false
            return nil
        }
    }
}

extension HomeEvent {
    public var isRed: Bool {
        switch self {
        case .redStarted, .raisedToRed: true
        default: false
        }
    }
}
