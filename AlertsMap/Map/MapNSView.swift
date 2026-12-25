import AlertsCore
import AppKit
import BaseCore
import SwiftUI
import TargetsCore

/// What is under the pointer.
struct MapHover: Equatable {
    var region: RegionID
    var point: CGPoint
}

/// The map of the panel: one picture of the regions, and the marks above it.
final class MapNSView: NSView {
    private let painter: MapPainter
    private let regions = CALayer()
    private let marks: MarkLayers
    private var pointer: CGPoint?
    private var hover: MapHover?
    private var hoveredMark: String?
    private var wasPinned = false
    private var pinnedMark: String?

    var onHover: (MapHover?) -> Void = { _ in }
    var onMark: (String?, _ isPinned: Bool) -> Void = { _, _ in }
    /// A double click, for the large map.
    var onOpen: (MapPoint) -> Void = { _ in }
    /// False while another page covers the map.
    var isActive = true { didSet { if isActive != oldValue { pointer = nil; findMark() } } }
    var scene = MapScene() { didSet { if scene != oldValue { redraw(animated: scene.snapshot != oldValue.snapshot || scene.mode != oldValue.mode) } } }
    var markScene = MarkScene() { didSet { if markScene != oldValue { redrawMarks(old: oldValue) } } }

    init(shapes: MapShapes) {
        painter = MapPainter(shapes: shapes)
        let root = CALayer()
        root.isGeometryFlipped = true
        regions.actions = MarkLayers.still
        root.addSublayer(regions)
        marks = MarkLayers(in: root, placement: MarkPlacement(origin: shapes.origin, pointsPerUnit: shapes.scale))
        super.init(frame: CGRect(origin: .zero, size: MapShapes.size))
        regions.frame = bounds
        layer = root
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { MapShapes.size }
    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    private var unitsPerPoint: Double { painter.shapes.unitsPerPoint }
    private var isAnimated: Bool { window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); redrawAll() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); redrawAll() }

    private func redrawAll() {
        marks.move(to: MarkPlacement(origin: painter.shapes.origin, pointsPerUnit: painter.shapes.scale, backingScale: scale))
        redraw(animated: false)
        effectiveAppearance.performAsCurrentDrawingAppearance { marks.redraw() }
    }

    private func redraw(animated: Bool) {
        let image = painter.image(scene, scale: scale, appearance: effectiveAppearance)
        if animated, window?.isVisible == true {
            let fade = CABasicAnimation(keyPath: "contents")
            fade.fromValue = regions.contents
            fade.duration = 0.25
            regions.add(fade, forKey: "contents")
        }
        regions.contents = image
        regions.contentsScale = scale
        let map = painter.shapes.map
        marks.setHome(scene.home.flatMap { AlertAreas.isOutlined(map.catalog[$0]) ? nil : map.geometry.center(of: $0) })
    }

    func pulse() {
        guard let id = scene.home, isAnimated else { return }
        marks.pulse(at: painter.shapes.map.geometry.center(of: id))
    }

    private func redrawMarks(old: MarkScene) {
        effectiveAppearance.performAsCurrentDrawingAppearance { marks.show(markScene, isAnimated: isAnimated) }
        if markScene.layout != old.layout { findMark() }
    }

    // MARK: Pointer

    override func mouseMoved(with event: NSEvent) {
        guard isActive else { return }
        pointer = convert(event.locationInWindow, from: nil)
        findMark()
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        pointer = nil
        findMark()
    }

    /// A click keeps the card open, the next click closes it.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointer = point
        if event.clickCount == 2 { return onOpen(painter.shapes.mapPoint(point)) }
        let hit = mark(at: pointer)
        pinnedMark = hit == pinnedMark ? nil : hit
        findMark()
    }
    func unpin() {
        pinnedMark = nil
        findMark()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func mark(at point: CGPoint?) -> String? {
        guard let point, markScene.opacity > 0 else { return nil }
        return markScene.layout.hit(painter.shapes.mapPoint(point), slop: 5, unitsPerPoint: unitsPerPoint)?.id
    }

    private func findMark() {
        if let pinned = pinnedMark, !markScene.layout.markers.contains(where: { $0.id == pinned }) { pinnedMark = nil }
        let mark = pinnedMark ?? mark(at: pointer)
        if mark != hoveredMark || (pinnedMark != nil) != wasPinned {
            hoveredMark = mark
            wasPinned = pinnedMark != nil
            // Not inside an update of the interface.
            Task { [onMark, mark, wasPinned] in onMark(mark, wasPinned) }
        }
        var new: MapHover?
        if mark == nil, let pointer, bounds.contains(pointer) {
            let communities = scene.mode == .confirmed ? (scene.snapshot?.direct.keys.filter { painter.shapes.map.catalog[$0].level == .hromada } ?? []) : []
            new = painter.shapes.region(at: pointer, communities: communities).map { MapHover(region: $0, point: pointer) }
        }
        // Inside one region nothing changes, so the interface has no work.
        guard new?.region != hover?.region else { return }
        hover = new
        Task { [onHover, new] in onHover(new) }
    }
}

struct MapView: NSViewRepresentable {
    let shapes: MapShapes
    let scene: MapScene
    var marks = MarkScene()
    let label: String
    /// Grows with every new alert at home.
    let pulses: Int
    var onHover: (MapHover?) -> Void = { _ in }
    var onMark: (String?, Bool) -> Void = { _, _ in }
    var onOpen: (MapPoint) -> Void = { _ in }
    var unpins = 0
    var isActive = true

    func makeNSView(context: Context) -> MapNSView {
        context.coordinator.pulses = pulses
        context.coordinator.unpins = unpins
        return MapNSView(shapes: shapes)
    }

    func updateNSView(_ view: MapNSView, context: Context) {
        view.onHover = onHover
        view.onMark = onMark
        view.onOpen = onOpen
        view.scene = scene
        view.markScene = marks
        view.setAccessibilityLabel(label)
        view.isActive = isActive
        if unpins != context.coordinator.unpins {
            context.coordinator.unpins = unpins
            view.unpin()
        }
        if pulses != context.coordinator.pulses {
            context.coordinator.pulses = pulses
            view.pulse()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MapNSView, context: Context) -> CGSize? { MapShapes.size }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var pulses = 0, unpins = 0 }
}
