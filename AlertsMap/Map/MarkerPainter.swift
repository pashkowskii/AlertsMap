import AppKit
import TargetsCore

/// Draws a mark: the type in a disc, and the direction as a separate pointer outside it.
/// A strike drone with a known course is only its silhouette, turned along the course.
/// The same picture is used many times, so it is kept.
final class MarkerPainter {
    private struct Look: Hashable {
        var kind: TargetKind
        var count: Int
        /// In steps of five degrees, -1 without a direction.
        var heading: Int
        var isStale, isAdvisory: Bool
        var scale: CGFloat
    }
    private var cache: [Look: CGImage] = [:]
    /// The disc plus room for the pointer on every side.
    static func side(_ marker: Marker) -> CGFloat { (2 * (marker.halfSize.width + 11.5)).rounded(.up) }

    func image(_ marker: Marker, scale: CGFloat) -> CGImage? {
        let look = Look(
            kind: marker.kind, count: marker.count, heading: marker.heading.map { Int(($0 / 5).rounded()) * 5 % 360 } ?? -1,
            isStale: marker.isStale, isAdvisory: marker.isAdvisory, scale: scale
        )
        if let image = cache[look] { return image }
        if cache.count > 400 { cache = [:] }
        let side = Self.side(marker)
        guard let context = CGContext(
            data: nil, width: Int(side * scale), height: Int(side * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: side / 2, y: side / 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw(marker, heading: look.heading < 0 ? nil : CGFloat(look.heading), in: context)
        NSGraphicsContext.restoreGraphicsState()
        let image = context.makeImage()
        cache[look] = image
        return image
    }

    static func strikeDrone(size: CGFloat) -> NSImage {
        NSImage(size: CGSize(width: size, height: size), flipped: false) { rect in
            drawStrikeDrone(in: rect.insetBy(dx: size * 0.04, dy: size * 0.04), edge: size * 0.075)
            return true
        }
    }

    /// White with a dark edge, so it reads on every colour of the map in both themes.
    private static func drawStrikeDrone(in rect: CGRect, edge: CGFloat) {
        guard let glyph = NSImage(named: TargetKind.uav.icon) else { return }
        let dark = glyph.tinted(Palette.markerInk), light = glyph.tinted(Palette.markerPaper)
        for step in 0..<16 {
            let angle = Double(step) * .pi / 8
            dark.draw(in: rect.offsetBy(dx: cos(angle) * edge, dy: sin(angle) * edge))
        }
        light.draw(in: rect)
    }

    /// The origin is the middle of the mark, y grows upwards.
    private func draw(_ marker: Marker, heading: CGFloat?, in context: CGContext) {
        if marker.isSilhouette, let heading {
            context.rotate(by: -heading * .pi / 180)
            Self.drawStrikeDrone(in: CGRect(x: -9, y: -9, width: 18, height: 18), edge: 1.5)
            return
        }
        let half = CGSize(width: marker.halfSize.width, height: marker.halfSize.height)
        let isLight = marker.kind.isFast && !marker.isAdvisory
        let fill = marker.isAdvisory ? Palette.markerCalm : isLight ? Palette.markerPaper : Palette.markerInk
        let ink = isLight ? Palette.markerInk : Palette.markerPaper
        let body = CGPath(
            roundedRect: CGRect(x: -half.width, y: -half.height, width: 2 * half.width, height: 2 * half.height),
            cornerWidth: half.height, cornerHeight: half.height, transform: nil
        )

        if let heading, !marker.isStale {
            // Zero is north, and the angle grows clockwise.
            let angle = heading * .pi / 180, direction = CGVector(dx: sin(angle), dy: cos(angle))
            let distance = Self.edge(half, direction) + 5.6
            context.saveGState()
            context.translateBy(x: direction.dx * distance, y: direction.dy * distance)
            context.rotate(by: -angle)
            let pointer = CGMutablePath()
            pointer.addLines(between: [CGPoint(x: 0, y: 3.6), CGPoint(x: 4, y: -3.4), CGPoint(x: 0, y: -1.7), CGPoint(x: -4, y: -3.4)])
            pointer.closeSubpath()
            context.setLineJoin(.round)
            context.addPath(pointer)
            context.setStrokeColor(ink.cgColor)
            context.setLineWidth(2.5)
            context.strokePath()
            context.addPath(pointer)
            context.setFillColor(fill.cgColor)
            context.fillPath()
            context.restoreGState()
        }

        context.addPath(body)
        context.setFillColor(fill.cgColor)
        context.fillPath()
        context.addPath(body)
        context.setStrokeColor(ink.cgColor)
        context.setLineWidth(1.25)
        if marker.isStale { context.setLineDash(phase: 0, lengths: [2.5, 2]) }
        context.strokePath()

        let isCounted = marker.count > 1
        let size: CGFloat = isLight ? 15 : isCounted ? 11.5 : 11
        var center = CGPoint.zero
        if isCounted {
            center.x = -half.width + 4 + size / 2
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .bold)
            let text = NSAttributedString(string: String(marker.count), attributes: [.font: font, .foregroundColor: ink])
            let left = center.x + size / 2 + (isLight ? 3 : 2)
            text.draw(at: CGPoint(x: left + (half.width - 5 - left - text.size().width) / 2, y: font.descender - font.capHeight / 2))
        }
        guard let glyph = NSImage(named: marker.kind.icon)?.tinted(ink) else { return }
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        // A drone, a bomb and a question mark look the same from all sides or would look wrong when turned.
        switch marker.kind {
        case .missile, .ballistic: context.rotate(by: -(heading ?? 45) * .pi / 180)
        case .mig31k: context.rotate(by: -(heading ?? 0) * .pi / 180)
        default: break
        }
        glyph.draw(in: CGRect(x: -size / 2, y: -size / 2, width: size, height: size))
        context.restoreGState()
    }

    /// Where the pointer is, from the middle of the mark. Here y grows downwards.
    static func pointer(of marker: Marker) -> CGRect? {
        guard let heading = marker.heading, !marker.isSilhouette, !marker.isStale else { return nil }
        let angle = heading * .pi / 180, direction = CGVector(dx: sin(angle), dy: cos(angle))
        let distance = edge(CGSize(width: marker.halfSize.width, height: marker.halfSize.height), direction) + 5.6
        return CGRect(x: direction.dx * distance, y: -direction.dy * distance, width: 0, height: 0).insetBy(dx: -4, dy: -4)
    }

    /// From the middle of a capsule to its edge in this direction.
    private static func edge(_ half: CGSize, _ direction: CGVector) -> CGFloat {
        let straight = half.width - half.height
        var low: CGFloat = 0, high = half.width
        for _ in 0..<12 {
            let t = (low + high) / 2
            let outside = hypot(max(abs(direction.dx * t) - straight, 0), direction.dy * t) > half.height
            if outside { high = t } else { low = t }
        }
        return high
    }
}
