import AlertsCore
import AppKit
import BaseCore

/// Everything the picture of the regions depends on.
nonisolated struct MapScene: Equatable {
    enum Mode: Sendable { case confirmed, lastKnown, empty }
    var snapshot: AlertsSnapshot?
    var mode = Mode.empty
    var home: RegionID?
    /// The oblasts of the row under the pointer. Everything else steps back.
    var highlighted: Set<RegionID>?
}

/// Draws the regions into one picture. Solid means confirmed, dashed means that it is not.
struct MapPainter {
    let shapes: MapShapes
    private var catalog: RegionCatalog { shapes.map.catalog }

    func image(_ scene: MapScene, scale: CGFloat, appearance: NSAppearance) -> CGImage? {
        let size = MapShapes.size
        guard let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        // Points with y growing downwards, like in the panel.
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        appearance.performAsCurrentDrawingAppearance { draw(scene, in: context) }
        return context.makeImage()
    }

    private func draw(_ scene: MapScene, in context: CGContext) {
        drawLand(context)
        let areas = AlertAreas(scene, catalog)
        switch scene.mode {
        case .confirmed:
            fill(areas.yellow, .yellow, highlighted: scene.highlighted, context)
            fill(areas.red, .red, highlighted: scene.highlighted, context)
            stroke(shapes.raionBorders, Palette.raionLine, 0.55, context)
            stroke(shapes.oblastBorders, Palette.oblastLine, 0.75, context)
            stroke(shapes.land, Palette.coast, 1, context)
            drawInnerBorders(areas.yellow + areas.red, context)
        case .lastKnown, .empty:
            for (ids, color) in [(areas.yellow, Palette.amberLine), (areas.red, Palette.redLine)] where !ids.isEmpty {
                let path = shapes.joined(ids)
                context.saveGState()
                context.setLineDash(phase: 0, lengths: [6.5, 5.5])
                stroke(path, color, 4, context)
                context.restoreGState()
                context.addPath(path)
                context.setFillColor(Palette.land.cgColor)
                context.fillPath()
            }
            stroke(shapes.raionBorders, Palette.raionLine, 0.55, context)
            stroke(shapes.oblastBorders, Palette.oblastLine, 0.75, context)
            context.saveGState()
            context.setLineDash(phase: 0, lengths: [3.2, 2.8])
            stroke(shapes.land, Palette.coast, 1, context)
            context.restoreGState()
        }
        if let home = areas.home { drawHomeOutline(home, context) }
        if scene.mode == .confirmed { for id in areas.rings { drawRing(id, isDimmed: isDimmed(id, scene.highlighted), context) } }
    }

    private func isDimmed(_ id: RegionID, _ highlighted: Set<RegionID>?) -> Bool {
        guard let highlighted else { return false }
        return !highlighted.contains { catalog.contains($0, id) }
    }

    private func drawLand(_ context: CGContext) {
        context.saveGState()
        // Shadows ignore the scale of the context.
        let k = abs(context.ctm.a)
        context.setShadow(offset: CGSize(width: 0, height: -3 * k), blur: 5 * k, color: Palette.landShadow.cgColor)
        context.addPath(shapes.land)
        context.setFillColor(Palette.land.cgColor)
        context.fillPath()
        context.restoreGState()

        let occupied = catalog.oblasts.filter { $0.isStanding || $0.uid == 30 }.map(\.id)
        context.saveGState()
        context.addPath(shapes.joined(occupied))
        context.clip()
        let size = MapShapes.size
        let lines = CGMutablePath()
        for x in stride(from: -size.height, to: size.width, by: 4.7 * 2.0.squareRoot()) {
            lines.move(to: CGPoint(x: x, y: size.height))
            lines.addLine(to: CGPoint(x: x + size.height, y: 0))
        }
        stroke(lines, Palette.hatch, 1.2, context)
        context.restoreGState()
    }

    private func fill(_ ids: [RegionID], _ level: AlertLevel, highlighted: Set<RegionID>?, _ context: CGContext) {
        let dimmed = ids.filter { isDimmed($0, highlighted) }, clear = ids.filter { !isDimmed($0, highlighted) }
        for (part, alpha) in [(dimmed, 0.45), (clear, 1.0)] where !part.isEmpty {
            let path = shapes.joined(part)
            context.saveGState()
            context.setAlpha(alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            // The outline first: the fill covers its inner half and the borders between neighbours of one level.
            stroke(path, level == .red ? Palette.markerPaper : Palette.amberEdge, 2.8, context)
            let color = level == .red ? Palette.redMap : Palette.amberMap
            context.addPath(path)
            context.setFillColor(color.cgColor)
            context.fillPath()
            stroke(path, color, 0.5, context)
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    /// The borders inside the coloured areas are dark, white ones would vanish on amber.
    private func drawInnerBorders(_ ids: [RegionID], _ context: CGContext) {
        guard !ids.isEmpty else { return }
        context.saveGState()
        context.addPath(shapes.joined(ids))
        context.clip()
        stroke(shapes.raionBorders, Palette.insideLine.withAlphaComponent(0.18), 0.55, context)
        stroke(shapes.oblastBorders, Palette.insideLine, 0.75, context)
        context.restoreGState()
    }

    private func drawRing(_ id: RegionID, isDimmed: Bool, _ context: CGContext) {
        let center = shapes.point(shapes.map.geometry.center(of: id))
        let box = CGRect(x: center.x - 2.3, y: center.y - 2.3, width: 4.6, height: 4.6)
        context.saveGState()
        context.setAlpha(isDimmed ? 0.45 : 1)
        context.setFillColor(Palette.card.cgColor)
        context.fillEllipse(in: box)
        context.setStrokeColor(Palette.redLine.cgColor)
        context.setLineWidth(1.4)
        context.strokeEllipse(in: box)
        context.restoreGState()
    }

    private func drawHomeOutline(_ home: RegionID, _ context: CGContext) {
        stroke(shapes.path(home), Palette.markerPaper, 4.6, context)
        stroke(shapes.path(home), Palette.home, 2, context)
    }

    private func stroke(_ path: CGPath, _ color: NSColor, _ width: CGFloat, _ context: CGContext) {
        context.addPath(path)
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(width)
        context.strokePath()
    }
}
