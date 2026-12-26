import AlertsCore
import AppKit
import BaseCore
import SwiftUI
import TargetsCore

/// The large map: moves at once with the fingers, and gets sharp pictures from another thread as fast as they are ready.
/// Below them lies one picture of the whole country, so no place is ever empty or without its alert colour.
final class DetailMapView: NSView {
    private let file: DetailFile
    private let map: MapFile
    private let renderer: DetailRenderer
    private let overview = CALayer(), picture = CALayer()
    private let marks: MarkLayers
    private var style: DetailStyle
    private var shown: DetailRequest?, shownOverview: DetailRequest?
    private var isPainting = false
    private var fades = false
    private var flight: (from: MapCamera, to: MapCamera, start: CFTimeInterval, duration: Double)?
    private var link: CADisplayLink?
    private var isAnnounced = true
    private var pointer: CGPoint?
    private var hover: MapHover?
    private var pressedAt: CGPoint?
    private var isDragging = false

    private(set) var camera: MapCamera { didSet { if camera != oldValue { cameraMoved() } } }
    var onCamera: (MapCamera) -> Void = { _ in }
    var onHover: (MapHover?) -> Void = { _ in }
    var onMark: (Marker?) -> Void = { _ in }
    /// The words for VoiceOver.
    var describeMark: (Marker) -> String = { _ in "" }
    var describeRegion: (RegionID) -> String = { _ in "" }

    var scene = MapScene() {
        didSet {
            guard scene != oldValue else { return }
            areas = AlertAreas(scene, map.catalog)
            if scene.home != oldValue.home { placeHome() }
        }
    }
    private var areas = AlertAreas() { didSet { if areas != oldValue { fades = true; paint() } } }
    var markScene = MarkScene() { didSet { if markScene != oldValue { effectiveAppearance.performAsCurrentDrawingAppearance { marks.show(markScene, isAnimated: isAnimated && flight == nil) } } } }
    var l10n: L10n { didSet { if l10n != oldValue { paint() } } }
    /// A settlement that is named in the open card.
    var wanted: Int? { didSet { if wanted != oldValue { paint() } } }
    /// The width that the column covers.
    var covered = 0.0 { didSet { if covered != oldValue { fitCamera() } } }

    init(file: DetailFile, map: MapFile, l10n: L10n, camera: MapCamera? = nil) {
        (self.file, self.map, self.l10n) = (file, map, l10n)
        renderer = DetailRenderer(painter: DetailPainter(file: file, map: map))
        self.camera = camera ?? MapCamera(projection: map.geometry.projection)
        style = DetailStyle(NSApp.effectiveAppearance)
        let root = CALayer()
        root.isGeometryFlipped = true
        root.masksToBounds = true
        for layer in [overview, picture] {
            layer.actions = MarkLayers.still
            root.addSublayer(layer)
        }
        overview.contentsGravity = .resize
        picture.contentsGravity = .resize
        marks = MarkLayers(in: root, placement: MarkPlacement(origin: .zero, pointsPerUnit: 1))
        super.init(frame: CGRect(x: 0, y: 0, width: 1180, height: 768))
        layer = root
        wantsLayer = true
        root.backgroundColor = style.abroad
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private var backingScale: CGFloat { window?.backingScaleFactor ?? 2 }
    private var isAnimated: Bool { window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    override func setFrameSize(_ newSize: NSSize) {
        let isSame = newSize == frame.size
        super.setFrameSize(newSize)
        // A layout without a change must not stop a flight.
        if !isSame { fitCamera() }
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); redrawAll() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); redrawAll() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { link?.invalidate(); link = nil; return }
        redrawAll()
        // The arrows move the map from the start.
        window.makeFirstResponder(self)
    }

    /// `.resizeRedraw` would stretch the old picture while the window changes its size.
    private func fitCamera() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        flight = nil
        camera.resize(MapPoint(x: bounds.width, y: bounds.height), covered: covered)
    }

    private func redrawAll() {
        style = DetailStyle(effectiveAppearance)
        layer?.backgroundColor = style.abroad
        place()
        effectiveAppearance.performAsCurrentDrawingAppearance { marks.redraw() }
        placeHome()
        paint()
    }

    private func placeHome() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            marks.setHome(scene.home.flatMap { AlertAreas.isOutlined(map.catalog[$0]) ? nil : map.geometry.center(of: $0) })
        }
    }

    func pulse() {
        guard let home = scene.home, isAnimated else { return }
        marks.pulse(at: map.geometry.center(of: home))
    }

    // MARK: Camera

    /// Marks grow a little when the map comes closer. In steps, so the pictures of the marks can be kept.
    static func markScale(metresPerPoint m: Double) -> Double {
        let share = min(1, max(0, log(600 / m) / log(600 / 60)))
        return ((1.2 + 0.35 * share) * 20).rounded() / 20
    }

    private func cameraMoved() {
        place()
        paint()
        guard isAnnounced else { return }
        isAnnounced = false
        // The interface around the map does not need every frame.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self else { return }
            isAnnounced = true
            onCamera(camera)
        }
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, request) in [(overview, shownOverview), (picture, shown)] {
            guard let request else { continue }
            let origin = camera.point(request.origin), ratio = request.unitsPerPoint / camera.unitsPerPoint
            // In its own scale a picture stays on whole pixels, so it is sharp.
            let isExact = abs(ratio - 1) < 1e-9, scale = backingScale
            layer.frame = CGRect(
                x: isExact ? (origin.x * scale).rounded() / scale : origin.x, y: isExact ? (origin.y * scale).rounded() / scale : origin.y,
                width: Double(request.width) * ratio, height: Double(request.height) * ratio
            )
        }
        CATransaction.commit()
        let zero = camera.point(MapPoint(x: 0, y: 0))
        effectiveAppearance.performAsCurrentDrawingAppearance {
            marks.move(to: MarkPlacement(
                origin: CGPoint(x: zero.x, y: zero.y), pointsPerUnit: 1 / camera.unitsPerPoint, markScale: Self.markScale(metresPerPoint: camera.metresPerPoint), backingScale: backingScale
            ))
        }
    }

    func fly(_ change: (inout MapCamera) -> Void) {
        var target = flight?.to ?? camera
        change(&target)
        guard target != camera else { return }
        guard isAnimated else {
            fades = true
            camera = target
            return
        }
        flight = (camera, target, CACurrentMediaTime(), 0.3)
        if link == nil {
            link = displayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }
        link?.isPaused = false
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let flight else { link.isPaused = true; return }
        let t = min(1, (CACurrentMediaTime() - flight.start) / flight.duration), eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        camera = MapCamera.between(flight.from, flight.to, eased)
        if t >= 1 { self.flight = nil; link.isPaused = true }
    }

    private func stopFlight() { flight = nil }

    // MARK: Pictures

    private func request(isOverview: Bool) -> DetailRequest {
        var request = DetailRequest(style: style, l10n: l10n)
        request.areas = areas
        request.wanted = wanted
        if isOverview {
            let size = map.geometry.projection.size
            request.unitsPerPoint = size.x / 1000
            (request.width, request.height, request.scale) = (1500, Int(size.y / request.unitsPerPoint) + 500, 1)
            request.origin = MapPoint(x: -250 * request.unitsPerPoint, y: -250 * request.unitsPerPoint)
            request.metresPerPoint = 1100
            request.alertMetres = switch camera.level { case .country: 1100; case .oblast: 250; case .town: 90 }
            request.hasLabels = false
            request.wanted = nil
        } else {
            // Some room around the window, so a short move needs no new picture.
            let room = (x: (bounds.width * 0.08).rounded(), y: (bounds.height * 0.08).rounded())
            request.origin = camera.mapPoint(MapPoint(x: -room.x, y: -room.y))
            request.unitsPerPoint = camera.unitsPerPoint
            (request.width, request.height, request.scale) = (Int(bounds.width.rounded(.up) + 2 * room.x), Int(bounds.height.rounded(.up) + 2 * room.y), backingScale)
            request.metresPerPoint = camera.metresPerPoint
        }
        return request
    }

    private func isEnough(_ shown: DetailRequest?, _ new: DetailRequest, isOverview: Bool) -> Bool {
        guard let shown else { return false }
        if isOverview { return shown == new }
        var moved = new
        moved.origin = shown.origin
        guard shown == moved else { return false }
        let left = (new.origin.x - shown.origin.x) / new.unitsPerPoint, top = (new.origin.y - shown.origin.y) / new.unitsPerPoint
        return abs(left) < bounds.width * 0.05 && abs(top) < bounds.height * 0.05
    }

    /// One picture at a time. When it is ready, the newest state decides whether another one is needed.
    private func paint() {
        guard window != nil, !isPainting, bounds.width > 1 else { return }
        let sharp = request(isOverview: false), wide = request(isOverview: true)
        let needsWide = !isEnough(shownOverview, wide, isOverview: true), needsSharp = !isEnough(shown, sharp, isOverview: false)
        guard needsWide || needsSharp else { fades = false; return }
        let isOverview = !needsSharp || shownOverview == nil, next = isOverview ? wide : sharp
        isPainting = true
        Task { [weak self, renderer] in
            let picture = await renderer.picture(next)
            guard let self else { return }
            isPainting = false
            show(picture, next, isOverview: isOverview)
            paint()
        }
    }

    private func show(_ new: (surface: IOSurface, names: [LabelLayout.Box])?, _ request: DetailRequest, isOverview: Bool) {
        guard let (surface, names) = new else { return }
        let layer = isOverview ? overview : picture
        if fades, !isOverview, isAnimated || flight == nil, shown != nil, window?.isVisible == true {
            let fade = CABasicAnimation(keyPath: "contents")
            fade.fromValue = layer.contents
            fade.duration = 0.2
            layer.add(fade, forKey: "contents")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = surface
        CATransaction.commit()
        if isOverview { shownOverview = request } else { shown = request }
        place()
        guard !isOverview else { return }
        let units = request.unitsPerPoint
        marks.names = names.map { .init(x: request.origin.x + $0.x * units, y: request.origin.y + $0.y * units, width: $0.width * units, height: $0.height * units) }
    }

    var hasPicture: Bool { shownOverview != nil }
    func finishPainting() async {
        repeat { try? await Task.sleep(for: .milliseconds(20)) } while isPainting
    }

    /// The window is closed.
    func discard() {
        (overview.contents, picture.contents) = (nil, nil)
        Task { [renderer] in await renderer.discard() }
    }

    // MARK: Pointer

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func scrollWheel(with event: NSEvent) {
        let at = point(event)
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) {
            pan(byX: event.scrollingDeltaX, y: event.scrollingDeltaY)
        } else {
            // A wheel has only one direction, so it zooms.
            let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.12)
            pinch(by: exp(min(max(delta, -0.6), 0.6)), at: at)
        }
    }

    override func magnify(with event: NSEvent) {
        pinch(by: 1 + event.magnification, at: point(event))
    }

    func pinch(by factor: Double, at anchor: CGPoint) {
        stopFlight()
        camera.zoom(by: factor, at: MapPoint(x: anchor.x, y: anchor.y))
        lookUnderPointer(nil)
    }

    func pan(byX x: Double, y: Double) {
        stopFlight()
        camera.move(byX: x, y: y)
        lookUnderPointer(nil)
    }

    override func smartMagnify(with event: NSEvent) { zoom(by: camera.level == .town ? 0.25 : 3, at: point(event)) }

    func zoom(by factor: Double, at anchor: CGPoint? = nil) { fly { $0.zoom(by: factor, at: anchor.map { MapPoint(x: $0.x, y: $0.y) }) } }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        stopFlight()
        pressedAt = point(event)
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressedAt else { return }
        let at = point(event)
        if !isDragging, hypot(at.x - pressedAt.x, at.y - pressedAt.y) < 4 { return }
        if !isDragging { isDragging = true; NSCursor.closedHand.push(); lookUnderPointer(nil) }
        camera.move(byX: at.x - pressedAt.x, y: at.y - pressedAt.y)
        self.pressedAt = at
    }

    override func mouseUp(with event: NSEvent) {
        let at = point(event)
        pressedAt = nil
        if isDragging {
            isDragging = false
            NSCursor.pop()
        } else if event.clickCount == 2 {
            zoom(by: event.modifierFlags.contains(.option) ? 0.5 : 2, at: at)
        } else if event.clickCount == 1 {
            onMark(mark(at: at))
        }
    }

    override func mouseMoved(with event: NSEvent) { lookUnderPointer(point(event)) }
    override func mouseEntered(with event: NSEvent) { lookUnderPointer(point(event)) }
    override func mouseExited(with event: NSEvent) { lookUnderPointer(nil) }

    private func mark(at point: CGPoint) -> Marker? {
        guard markScene.opacity > 0 else { return nil }
        let place = camera.mapPoint(MapPoint(x: point.x, y: point.y))
        return markScene.layout.hit(place, slop: 5, unitsPerPoint: camera.unitsPerPoint * marks.placement.markScale)
    }

    func region(at point: MapPoint) -> RegionID? {
        let communities = scene.mode == .confirmed ? (scene.snapshot?.direct.keys.filter { map.catalog[$0].level == .hromada } ?? []) : []
        return file.region(at: point, in: map.catalog, communities: communities)
    }

    private func lookUnderPointer(_ point: CGPoint?) {
        pointer = point
        var new: MapHover?
        if let point, bounds.contains(point), point.x > covered, mark(at: point) == nil {
            new = region(at: camera.mapPoint(MapPoint(x: point.x, y: point.y))).map { MapHover(region: $0, point: point) }
        }
        // Inside one region nothing changes, so the interface has no work.
        guard new?.region != hover?.region else { return }
        hover = new
        onHover(new)
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let step = (x: bounds.width / 4, y: bounds.height / 4)
        switch event.keyCode {
        case 123: fly { $0.move(byX: step.x, y: 0) }
        case 124: fly { $0.move(byX: -step.x, y: 0) }
        case 126: fly { $0.move(byX: 0, y: step.y) }
        case 125: fly { $0.move(byX: 0, y: -step.y) }
        case 24, 69: zoom(by: 2)
        case 27, 78: zoom(by: 0.5)
        default: super.keyDown(with: event)
        }
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? {
        guard let window else { return [] }
        func element(_ label: String, _ center: MapPoint, _ side: Double) -> NSAccessibilityElement? {
            let p = camera.point(center)
            guard bounds.contains(CGPoint(x: p.x, y: p.y)) else { return nil }
            let frame = window.convertToScreen(convert(CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side), to: nil))
            return NSAccessibilityElement.element(withRole: .staticText, frame: frame, label: label, parent: self) as? NSAccessibilityElement
        }
        let regions = (areas.red + areas.yellow).compactMap { element(describeRegion($0), map.geometry.center(of: $0), 44) }
        let targets = markScene.opacity > 0 ? markScene.layout.markers.compactMap { element(describeMark($0), $0.center, 30) } : []
        return regions + targets
    }
}
