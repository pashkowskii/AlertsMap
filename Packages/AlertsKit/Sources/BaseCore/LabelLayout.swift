import Foundation

/// Decides which names fit on the map. The first in the list win. Equal input gives equal output.
public struct LabelLayout: Sendable {
    public struct Box: Sendable, Equatable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { (self.x, self.y, self.width, self.height) = (x, y, width, height) }
        func overlaps(_ other: Box, room: Double) -> Bool {
            x < other.x + other.width + room && other.x < x + width + room && y < other.y + other.height + 1 && other.y < y + height + 1
        }
    }

    /// Side of a cell of the grid, larger than most names.
    private static let cell = 128.0
    private var taken: [SIMD2<Int32>: [Box]] = [:]
    public init() {}

    private func cells(_ box: Box) -> [SIMD2<Int32>] {
        let first = SIMD2(Int32((box.x / Self.cell).rounded(.down)), Int32((box.y / Self.cell).rounded(.down)))
        let last = SIMD2(Int32(((box.x + box.width) / Self.cell).rounded(.down)), Int32(((box.y + box.height) / Self.cell).rounded(.down)))
        return (first.y...last.y).flatMap { y in (first.x...last.x).map { SIMD2($0, y) } }
    }

    public func isFree(_ box: Box, room: Double = 5) -> Bool {
        let wide = Box(x: box.x - room, y: box.y - 1, width: box.width + 2 * room, height: box.height + 2)
        return !cells(wide).contains { taken[$0]?.contains { $0.overlaps(box, room: room) } ?? false }
    }

    public mutating func take(_ box: Box) { for cell in cells(box) { taken[cell, default: []].append(box) } }

    /// The place for a name beside its dot: right, left, above, below. nil if there is no room.
    public mutating func place(x: Double, y: Double, dot: Double, width: Double, height: Double) -> Box? {
        let gap = dot + 3
        let options = [
            Box(x: x + gap, y: y - height / 2, width: width, height: height), Box(x: x - gap - width, y: y - height / 2, width: width, height: height),
            Box(x: x - width / 2, y: y - gap - height + 2, width: width, height: height), Box(x: x - width / 2, y: y + gap - 2, width: width, height: height),
        ]
        let own = Box(x: x - dot, y: y - dot, width: 2 * dot, height: 2 * dot)
        guard isFree(own, room: 1), let box = options.first(where: { isFree($0) }) else { return nil }
        take(own)
        take(box)
        return box
    }
}
