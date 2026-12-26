import AppKit
import BaseCore
import TargetsCore

/// The marks and what belongs to the chosen one.
struct MarkScene: Equatable {
    var layout = MarkerLayout()
    var opacity = 1.0
    var chosen: String?
    var detail = MarkDetail()
    /// The age under a mark, by its id. Only the large map has room for it.
    var captions: [String: String] = [:]
    /// The panel is small, so there the others step back. On the large map that would hide other threats.
    var dimsOthers = true
    /// Circles of the errors are filled. Close to a town they are lines only, the names below must stay readable.
    var fillsCircles = true
    /// One outline around all circles that touch.
    var joinsCircles = true
}

struct MarkDetail: Equatable {
    struct Circle: Equatable { var center: MapPoint; var radius: Double }
    var circles: [Circle] = []
    var trails: [[MapPoint]] = []
    /// Where the targets were reported, if the marks have been moved along their courses since.
    var origins: [MapPoint] = []
}

/// Where the units of map.bin are in the view.
struct MarkPlacement: Equatable {
    var origin: CGPoint
    var pointsPerUnit: Double
    var markScale = 1.0
    var backingScale = 2.0

    func point(_ p: MapPoint) -> CGPoint { CGPoint(x: origin.x + p.x * pointsPerUnit, y: origin.y + p.y * pointsPerUnit) }
    var transform: CGAffineTransform { CGAffineTransform(a: pointsPerUnit, b: 0, c: 0, d: pointsPerUnit, tx: origin.x, ty: origin.y) }
}

/// The layers above both maps. Bottom to top: circles of errors, trails, one layer for each mark, rings of a new alert, my region.
final class MarkLayers {
    private let painter = MarkerPainter()
    private let halos = CAShapeLayer()
    private let trailEdge = CAShapeLayer(), trail = CAShapeLayer(), origins = CAShapeLayer()
    private let circleEdge = CAShapeLayer(), circle = CAShapeLayer()
    private let marks = CALayer(), pulses = CALayer(), home = CALayer()
    private var markLayers: [String: CALayer] = [:]
    private var captions: [String: NSImage] = [:]
    /// In the units of the map.
    private var haloPath: CGPath?
    private var scene = MarkScene()
    private(set) var placement: MarkPlacement
    private var homePoint: MapPoint?
    /// The names on the map below, in its units. The captions keep away from them.
    var names: [LabelLayout.Box] = [] { didSet { if names != oldValue { Self.still { placeCaptions() } } } }

    init(in root: CALayer, placement: MarkPlacement) {
        self.placement = placement
        for part in [halos, trailEdge, trail, circleEdge, circle, origins, marks, pulses, home] {
            part.actions = Self.still
            root.addSublayer(part)
        }
        halos.lineWidth = 1
        for (layer, width) in [(trailEdge, 3.6), (trail, 2.0)] {
            layer.lineWidth = width
            layer.lineCap = .round
            layer.lineDashPattern = [0, 5]
            layer.fillColor = nil
        }
        circleEdge.lineWidth = 3
        circle.lineWidth = 1.25
        circle.lineDashPattern = [3.5, 2.5]
        circle.fillColor = nil
        origins.lineWidth = 1.75
    }

    /// Layers must not animate by themselves.
    static let still: [String: any CAAction] = Dictionary(uniqueKeysWithValues: [
        "contents", "position", "bounds", "hidden", "opacity", "path", "sublayers", "transform", "fillColor", "strokeColor",
    ].map { ($0, NSNull()) })

    // MARK: Updates

    func show(_ new: MarkScene, isAnimated: Bool) {
        let old = scene
        scene = new
        Self.still {
            updateMarks(isAnimated: isAnimated)
            if new.layout.halos != old.layout.halos || new.joinsCircles != old.joinsCircles || haloPath == nil { haloPath = makeHaloPath() }
            drawShapes()
            applyColors()
        }
    }

    /// The map has moved under the marks.
    func move(to placement: MarkPlacement) {
        guard placement != self.placement else { return }
        let isZoomed = placement.pointsPerUnit != self.placement.pointsPerUnit
        let isRescaled = placement.markScale != self.placement.markScale || placement.backingScale != self.placement.backingScale
        self.placement = placement
        Self.still {
            if isRescaled { updateMarks(isAnimated: false) } else {
                for marker in scene.layout.markers {
                    guard let mark = markLayers[marker.id] else { continue }
                    mark.removeAnimation(forKey: "slide")
                    mark.position = snapped(placement.point(marker.center))
                }
                if isZoomed { placeCaptions() }
            }
            drawShapes()
            placeHome()
        }
    }

    /// The caller sets the appearance: `performAsCurrentDrawingAppearance`.
    /// Draws everything again, for another appearance or display.
    func redraw() {
        for layer in markLayers.values { layer.contents = nil }
        captions = [:]
        Self.still {
            updateMarks(isAnimated: false)
            applyColors()
            setHome(homePoint)
        }
    }

    private static func still(_ work: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        work()
        CATransaction.commit()
    }

    private func updateMarks(isAnimated: Bool) {
        var gone = markLayers
        for marker in scene.layout.markers {
            let isNew = gone.removeValue(forKey: marker.id) == nil, isChosen = marker.id == scene.chosen
            let mark = markLayers[marker.id] ?? {
                let mark = CALayer()
                mark.actions = Self.still
                marks.addSublayer(mark)
                markLayers[marker.id] = mark
                return mark
            }()
            let markScale = scale(of: marker)
            let side = MarkerPainter.side(marker) * markScale, center = snapped(placement.point(marker.center)), from = mark.position
            mark.bounds.size = CGSize(width: side, height: side)
            mark.contentsScale = placement.backingScale
            mark.contents = painter.image(marker, scale: placement.backingScale * markScale)
            mark.position = center
            // Fast ones stay on top, a number must not be covered, and the chosen one is above all.
            mark.zPosition = isChosen ? 2 : marker.kind.isFast ? 1 : marker.count > 1 ? 0.5 : 0
            let isOther = scene.dimsOthers && scene.chosen != nil && !isChosen
            mark.opacity = Float(marker.opacity * scene.opacity * (isOther ? 0.28 : 1))
            setCaption(scene.captions[marker.id], of: mark)

            guard isAnimated else { mark.removeAllAnimations(); continue }
            if isNew {
                let group = CAAnimationGroup()
                group.animations = [animation("opacity", 0, mark.opacity), animation("transform.scale", 0.8, 1)]
                group.duration = 0.2
                mark.add(group, forKey: "appear")
            } else if from != center {
                let slide = animation("position", NSValue(point: mark.presentation()?.position ?? from), NSValue(point: center))
                slide.duration = hypot(from.x - center.x, from.y - center.y) > 60 ? 0 : 0.6
                slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                if slide.duration > 0 { mark.add(slide, forKey: "slide") }
            }
        }
        for (id, mark) in gone {
            markLayers[id] = nil
            guard isAnimated else { mark.removeFromSuperlayer(); continue }
            let fade = animation("opacity", mark.opacity, 0)
            fade.duration = 0.2
            mark.opacity = 0
            run(fade, on: mark) { mark.removeFromSuperlayer() }
        }
        placeCaptions()
    }

    private func scale(of marker: Marker) -> Double { placement.markScale * (marker.id == scene.chosen && !scene.dimsOthers ? 1.25 : 1) }

    private func setCaption(_ text: String?, of mark: CALayer) {
        guard let text else { mark.sublayers = nil; return }
        let caption = mark.sublayers?.first ?? {
            let caption = CALayer()
            caption.actions = Self.still
            mark.addSublayer(caption)
            return caption
        }()
        let image = captions[text] ?? Self.captionImage(text)
        captions[text] = image
        caption.contents = image.layerContents(forContentsScale: placement.backingScale)
        caption.contentsScale = placement.backingScale
        caption.bounds.size = image.size
    }

    /// A caption is wider than its mark, so it goes where it does not cover another mark or a name.
    private func placeCaptions() {
        guard !scene.captions.isEmpty else { return }
        func box(_ rect: CGRect) -> LabelLayout.Box { .init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height) }
        // The marks on top choose first.
        let all = scene.layout.markers.compactMap { marker in markLayers[marker.id].map { (marker: marker, layer: $0, body: body(of: marker)) } }
            .sorted { ($1.layer.zPosition, $0.marker.id) < ($0.layer.zPosition, $1.marker.id) }
        var taken = all.map { box($0.body) }
        for one in all {
            guard let pointer = MarkerPainter.pointer(of: one.marker) else { continue }
            let scale = scale(of: one.marker)
            taken.append(box(pointer.applying(CGAffineTransform(scaleX: scale, y: scale)).offsetBy(dx: one.body.midX, dy: one.body.midY)))
        }
        let names = names.map { name in
            let corner = placement.point(MapPoint(x: name.x, y: name.y))
            return LabelLayout.Box(x: corner.x, y: corner.y, width: name.width * placement.pointsPerUnit, height: name.height * placement.pointsPerUnit)
        }
        var layout = CaptionLayout(marks: taken, names: names)
        for one in all {
            guard let caption = one.layer.sublayers?.first else { continue }
            let size = caption.bounds.size, place = layout.place(around: box(one.body), width: size.width, height: size.height, gap: 4 * scale(of: one.marker))
            let corner = CGPoint(x: place.x - one.body.midX + one.layer.bounds.midX, y: place.y - one.body.midY + one.layer.bounds.midY)
            caption.frame = CGRect(origin: snapped(corner), size: size)
        }
    }

    /// The mark in the view, without its pointer.
    private func body(of marker: Marker) -> CGRect {
        let center = snapped(placement.point(marker.center)), scale = scale(of: marker)
        return CGRect(origin: center, size: .zero).insetBy(dx: -marker.halfSize.width * scale, dy: -marker.halfSize.height * scale)
    }

    private static func captionImage(_ text: String) -> NSImage {
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: Palette.markerPaper])
        let size = CGSize(width: ceil(string.size().width) + 10, height: 16)
        return NSImage(size: size, flipped: false) { rect in
            Palette.markerInk.withAlphaComponent(0.82).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
            string.draw(at: CGPoint(x: 5, y: (16 - string.size().height) / 2))
            return true
        }
    }

    // MARK: Shapes

    private func makeHaloPath() -> CGPath {
        let circles = scene.layout.halos.map { CGPath(ellipseIn: CGRect(x: $0.center.x - $0.radius, y: $0.center.y - $0.radius, width: 2 * $0.radius, height: 2 * $0.radius), transform: nil) }
        guard scene.joinsCircles else {
            let path = CGMutablePath()
            for circle in circles { path.addPath(circle) }
            return path
        }
        // One shape, so many circles do not add up to a solid spot.
        return circles.reduce(CGPath(rect: .zero, transform: nil)) { $0.isEmpty ? $1 : $0.union($1) }
    }

    private func ellipse(_ center: MapPoint, _ radius: Double) -> CGPath {
        // The circle of a small error must stay visible around its mark.
        let c = placement.point(center), r = max(radius * placement.pointsPerUnit, 12.5 * placement.markScale)
        return CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
    }

    private func drawShapes() {
        var transform = placement.transform
        halos.path = haloPath?.copy(using: &transform)
        halos.opacity = Float(scene.opacity) * (scene.chosen != nil && scene.dimsOthers ? 0.4 : 1)

        let circles = CGMutablePath(), trails = CGMutablePath(), dots = CGMutablePath()
        // The circles of a large group would cover everything.
        for one in scene.detail.circles.prefix(12) { circles.addPath(ellipse(one.center, one.radius)) }
        for points in scene.detail.trails.prefix(12) { trails.addLines(between: points.map(placement.point)) }
        for origin in scene.detail.origins.prefix(12) { let p = placement.point(origin); dots.addEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)) }
        let merged = scene.detail.circles.count > 1 ? circles.normalized() : circles
        (circleEdge.path, circle.path, trailEdge.path, trail.path, origins.path) = (merged, merged, trails, trails, dots)
    }

    private func applyColors() {
        halos.fillColor = scene.fillsCircles ? Palette.halo.cgColor : nil
        halos.strokeColor = Palette.haloLine.cgColor
        trailEdge.strokeColor = Palette.markerPaper.cgColor
        trail.strokeColor = Palette.markerInk.cgColor
        circleEdge.fillColor = Palette.markerInk.withAlphaComponent(scene.dimsOthers ? 0.28 : 0.12).cgColor
        circleEdge.strokeColor = Palette.markerInk.withAlphaComponent(0.8).cgColor
        circle.strokeColor = Palette.markerPaper.cgColor
        origins.fillColor = Palette.markerInk.cgColor
        origins.strokeColor = Palette.markerPaper.cgColor
    }

    // MARK: My region

    /// nil if my region has an outline instead.
    func setHome(_ point: MapPoint?) {
        homePoint = point
        home.isHidden = point == nil
        guard point != nil else { return }
        let side: CGFloat = 15
        let image = NSImage(size: CGSize(width: side, height: side), flipped: false) { rect in
            for (inset, color) in [(0.8, Palette.markerInk.withAlphaComponent(0.55)), (1.8, Palette.markerPaper), (4.0, Palette.home)] {
                color.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset)).fill()
            }
            return true
        }
        home.contents = image.layerContents(forContentsScale: placement.backingScale)
        home.contentsScale = placement.backingScale
        home.bounds.size = CGSize(width: side, height: side)
        placeHome()
    }

    private func placeHome() { if let homePoint { home.position = placement.point(homePoint) } }

    /// Two rings from this point, then silence.
    func pulse(at point: MapPoint) {
        let center = placement.point(point)
        for index in 0..<2 {
            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: CGRect(x: -34, y: -34, width: 68, height: 68), transform: nil)
            ring.position = center
            ring.fillColor = nil
            ring.strokeColor = Palette.markerPaper.cgColor
            ring.lineWidth = 2
            ring.opacity = 0
            pulses.addSublayer(ring)
            let group = CAAnimationGroup()
            group.animations = [animation("transform.scale", 8.0 / 34, 1), animation("opacity", 0.6, 0)]
            group.duration = 0.9
            group.beginTime = CACurrentMediaTime() + Double(index) * 0.3
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            run(group, on: ring) { ring.removeFromSuperlayer() }
        }
    }

    // MARK: Tools

    private func snapped(_ p: CGPoint) -> CGPoint {
        let scale = placement.backingScale
        return CGPoint(x: (p.x * scale).rounded() / scale, y: (p.y * scale).rounded() / scale)
    }

    private func animation(_ key: String, _ from: Any, _ to: Any) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        return animation
    }

    private func run(_ animation: CAAnimation, on layer: CALayer, then: @escaping () -> Void) {
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated(then) }
        layer.add(animation, forKey: "run")
        CATransaction.commit()
    }
}
