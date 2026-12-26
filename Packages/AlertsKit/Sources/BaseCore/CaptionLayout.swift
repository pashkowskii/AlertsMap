import Foundation

/// Decides on which side of its mark a caption stands. The first captions choose first. Equal input gives equal output.
public struct CaptionLayout: Sendable {
    public typealias Box = LabelLayout.Box
    /// Marks and the captions that have a place. Covering them is worse than covering a name.
    private var taken: [Box]
    private let names: [Box]

    public init(marks: [Box], names: [Box]) { (taken, self.names) = (marks, names) }

    /// Below the mark if nothing is there, else above, right or left: where it covers the least.
    public mutating func place(around mark: Box, width: Double, height: Double, gap: Double) -> Box {
        let middle = (x: mark.x + mark.width / 2, y: mark.y + mark.height / 2)
        let options = [
            Box(x: middle.x - width / 2, y: mark.y + mark.height + gap, width: width, height: height), Box(x: middle.x - width / 2, y: mark.y - gap - height, width: width, height: height),
            Box(x: mark.x + mark.width + gap, y: middle.y - height / 2, width: width, height: height), Box(x: mark.x - gap - width, y: middle.y - height / 2, width: width, height: height),
        ]
        var best = options[0], least = Double.infinity
        for option in options {
            let covered = 4 * taken.reduce(0) { $0 + option.shared(with: $1) } + names.reduce(0) { $0 + option.shared(with: $1) }
            if covered < least { (best, least) = (option, covered) }
            if covered == 0 { break }
        }
        taken.append(best)
        return best
    }
}

private extension LabelLayout.Box {
    /// The area that two boxes have in common.
    func shared(with other: Self) -> Double {
        let wide = min(x + width, other.x + other.width) - max(x, other.x), high = min(y + height, other.y + other.height) - max(y, other.y)
        return wide > 0 && high > 0 ? wide * high : 0
    }
}
