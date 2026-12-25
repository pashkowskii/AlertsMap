import AlertsCore
import AppKit
import IOSurface
import BaseCore

/// The colours of one appearance, ready for drawing on any thread.
nonisolated struct DetailStyle: Sendable, Equatable {
    let ground, abroad, abroadLine, water, forest, urban, mainRoad, mainRoadEdge, road, roadEdge, smallRoad, railway, oblast, raion, hatch: CGColor
    let red, amber, redLine, amberLine, redEdge, amberEdge, home, paper, card, label, labelSmall, labelFar, labelEdge: CGColor

    @MainActor init(_ appearance: NSAppearance) {
        var colors: [NSColor] = [
            Palette.ground, Palette.abroad, Palette.abroadLine, Palette.water, Palette.forest, Palette.urban, Palette.mainRoad, Palette.mainRoadEdge, Palette.road,
            Palette.roadEdge, Palette.smallRoad, Palette.railway, Palette.detailOblast, Palette.detailRaion, Palette.hatch, Palette.redMap, Palette.amberMap,
            Palette.redLine, Palette.amberLine, Palette.markerPaper, Palette.amberEdge, Palette.home, Palette.markerPaper, Palette.card, Palette.ink,
            Palette.labelSmall, Palette.labelFar, Palette.labelEdge,
        ]
        colors.reverse()
        func next() -> CGColor {
            var color = CGColor(gray: 0, alpha: 1)
            appearance.performAsCurrentDrawingAppearance { color = colors.removeLast().cgColor }
            return color
        }
        (ground, abroad, abroadLine, water, forest, urban) = (next(), next(), next(), next(), next(), next())
        (mainRoad, mainRoadEdge, road, roadEdge, smallRoad, railway) = (next(), next(), next(), next(), next(), next())
        (oblast, raion, hatch, red, amber, redLine, amberLine) = (next(), next(), next(), next(), next(), next(), next())
        (redEdge, amberEdge, home, paper, card) = (next(), next(), next(), next(), next())
        (label, labelSmall, labelFar, labelEdge) = (next(), next(), next(), next())
    }
}

/// One picture of a part of the map. The alerts are a part of the same picture, so an area is never shown without its colour.
nonisolated struct DetailRequest: Sendable, Equatable {
    /// The top left corner, in the units of map.bin.
    var origin = MapPoint(x: 0, y: 0)
    var unitsPerPoint = 1.0
    /// In points.
    var width = 1, height = 1
    var scale = 2.0
    var metresPerPoint = 1000.0
    /// The scale that decides how strongly the alerts cover the map, if it is another one.
    var alertMetres: Double?
    var areas = AlertAreas()
    var style: DetailStyle
    var l10n: L10n
    var hasLabels = true
    /// A place that must have its name.
    var wanted: Int?
}

/// A name with its place in the picture. A line of CoreText never changes, so all threads may draw it.
nonisolated struct PlacedName: @unchecked Sendable {
    let line: CTLine
    let ascent: Double
    let box: LabelLayout.Box
    let color: CGColor
    var dot: CGRect?
}

/// Draws the large map. All threads of the processor paint their own strip of one picture.
nonisolated struct DetailPainter: Sendable {
    let file: DetailFile
    let map: MapFile
    private let occupied: [RegionID], oblasts: [RegionID], raions: [RegionID], communities: [RegionID]
    private let gaps: [MapGeometry.Line]

    init(file: DetailFile, map: MapFile) {
        (self.file, self.map) = (file, map)
        func all(_ level: RegionLevel) -> [RegionID] { map.catalog.regions.filter { $0.level == level }.map(\.id) }
        (oblasts, raions, communities) = (all(.oblast), all(.raion), all(.hromada))
        gaps = map.geometry.gaps
        occupied = map.catalog.oblasts.filter { $0.isStanding || $0.uid == 30 }.map(\.id)
    }

    /// `names` are drawn on top, the first at the bottom.
    func paint(_ request: DetailRequest, names: [PlacedName], into surface: IOSurface) {
        let width = surface.width, height = surface.height, bytesPerRow = surface.bytesPerRow
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        let data = surface.baseAddress, strips = min(ProcessInfo.processInfo.activeProcessorCount * 2, max(1, height / 48))
        // Every strip writes only its own rows.
        nonisolated(unsafe) let memory = data
        DispatchQueue.concurrentPerform(iterations: strips) { index in
            let top = height * index / strips, bottom = height * (index + 1) / strips
            guard let context = Self.context(memory + top * bytesPerRow, width, bottom - top, bytesPerRow: bytesPerRow) else { return }
            context.translateBy(x: 0, y: Double(bottom - top))
            context.scaleBy(x: request.scale, y: -request.scale)
            context.translateBy(x: 0, y: -Double(top) / request.scale)
            let strip = Strip(painter: self, request: request, context: context, top: Double(top) / request.scale, bottom: Double(bottom) / request.scale)
            strip.draw()
            strip.draw(names)
        }
    }

    private static func context(_ data: UnsafeMutableRawPointer, _ width: Int, _ height: Int, bytesPerRow: Int) -> CGContext? {
        CGContext(
            data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        )
    }

    /// How strongly the alerts cover the map: almost fully for the country, lightly for a town, without a jump between them.
    static func alertOpacity(metresPerPoint m: Double) -> (red: Double, amber: Double) {
        func value(_ points: [(Double, Double)]) -> Double {
            if m >= points[0].0 { return points[0].1 }
            for (a, b) in zip(points, points.dropFirst()) where m >= b.0 { return b.1 + (a.1 - b.1) * (log(m / b.0) / log(a.0 / b.0)) }
            return points.last!.1
        }
        return (value([(620, 0.92), (330, 0.45), (170, 0.36), (90, 0.2)]), value([(620, 0.94), (330, 0.56), (170, 0.46), (90, 0.27)]))
    }

    private struct Strip {
        let painter: DetailPainter, request: DetailRequest, context: CGContext
        let level: Int, metres: Double
        /// From the units of the file to points.
        let k: Double, x: Double, y: Double
        /// The strip in the units of the file, with room for thick lines.
        let minX, minY, maxX, maxY: Float
        let top: Double, bottom: Double

        init(painter: DetailPainter, request: DetailRequest, context: CGContext, top: Double, bottom: Double) {
            (self.painter, self.request, self.context, self.top, self.bottom) = (painter, request, context, top, bottom)
            metres = request.metresPerPoint
            level = metres > 450 ? 0 : metres > 150 ? 1 : 2
            let toMap = painter.file.toMap
            k = toMap.scale / request.unitsPerPoint
            x = (toMap.x - request.origin.x) / request.unitsPerPoint
            y = (toMap.y - request.origin.y) / request.unitsPerPoint
            minX = Float((-8 - x) / k)
            maxX = Float((Double(request.width) + 8 - x) / k)
            minY = Float((top - 8 - y) / k)
            maxY = Float((bottom + 8 - y) / k)
        }

        private func isVisible(_ item: DetailFile.Item) -> Bool { item.minX <= maxX && item.maxX >= minX && item.minY <= maxY && item.maxY >= minY }

        private func add(_ item: DetailFile.Item, to path: CGMutablePath, isClosed: Bool) {
            guard isVisible(item) else { return }
            // Shorter steps cannot be seen. Of the whole country only its overall shape can.
            let least = Float((level == 0 ? 1.5 : 0.7) / request.scale / k), square = least * least
            var points: [CGPoint] = []
            painter.file.forEachLine(of: item) { line in
                points.removeAll(keepingCapacity: true)
                var last = SIMD2<Float>(.infinity, .infinity)
                for (index, p) in line.enumerated() {
                    let step = p - last
                    guard index == 0 || index == line.count - 1 || step.x * step.x + step.y * step.y >= square else { continue }
                    last = p
                    points.append(CGPoint(x: Double(p.x) * k + x, y: Double(p.y) * k + y))
                }
                guard points.count > (isClosed ? 2 : 1) else { return }
                path.addLines(between: points)
                if isClosed { path.closeSubpath() }
            }
        }

        private func path(_ kind: DetailFile.Kind, level: Int) -> CGPath {
            let path = CGMutablePath()
            for item in painter.file.items(kind, level: level) { add(item, to: path, isClosed: kind.isArea) }
            return path
        }
        private func path(_ regions: [RegionID]) -> CGPath {
            let path = CGMutablePath()
            for id in regions { add(painter.file.item(of: id), to: path, isClosed: true) }
            return path
        }

        private func fill(_ path: CGPath, _ color: CGColor, opacity: Double = 1, rule: CGPathFillRule = .evenOdd) {
            guard !path.isEmpty else { return }
            context.setAlpha(opacity)
            context.addPath(path)
            context.setFillColor(color)
            context.fillPath(using: rule)
            context.setAlpha(1)
        }
        private func stroke(_ path: CGPath, _ color: CGColor, _ width: Double, opacity: Double = 1, dash: [Double] = []) {
            guard !path.isEmpty else { return }
            context.setAlpha(opacity)
            context.addPath(path)
            context.setStrokeColor(color)
            context.setLineWidth(width)
            context.setLineDash(phase: 0, lengths: dash.map { CGFloat($0) })
            context.strokePath()
            context.setAlpha(1)
        }
        /// 0 at `from` metres in a point, 1 at `to`.
        private func appears(_ from: Double, _ to: Double) -> Double { min(1, max(0, (from - metres) / (from - to))) }

        func draw() {
            let style = request.style, areas = request.areas
            // Round joins of thin lines cannot be seen, but cost most of the time.
            context.setLineJoin(.bevel)
            context.setFillColor(style.abroad)
            context.fill(CGRect(x: -10, y: -10, width: request.width + 20, height: request.height + 20))
            stroke(path(.abroad, level: 0), style.abroadLine, 1)

            for gap in painter.gaps {
                let path = CGMutablePath()
                path.addLines(between: gap.map { CGPoint(x: (Double($0.x) - request.origin.x) / request.unitsPerPoint, y: (Double($0.y) - request.origin.y) / request.unitsPerPoint) })
                path.closeSubpath()
                fill(path, style.ground)
                stroke(path, style.ground, 1.5)
            }
            let country = path(painter.oblasts)
            fill(country, style.ground)
            // Without it hairlines remain between the oblasts.
            stroke(country, style.ground, 0.8)
            fill(path(.forest, level: level), style.forest, opacity: level == 0 ? 0.8 : 1)
            fill(path(.urban, level: level), style.urban)
            drawHatch()

            let red = path(areas.red), yellow = path(areas.yellow)
            if areas.mode == .confirmed {
                let opacity = DetailPainter.alertOpacity(metresPerPoint: request.alertMetres ?? metres)
                fill(yellow, style.amber, opacity: opacity.amber)
                fill(red, style.red, opacity: opacity.red)
            }

            let sea = path(.sea, level: level)
            fill(sea, style.water, rule: .winding)
            stroke(sea, style.water, 0.8)
            fill(path(.water, level: level), style.water)
            stroke(path(.river, level: level), style.water, level == 0 ? 0.9 : level == 1 ? 1 : metres < 75 ? 1.8 : 1.3)

            let small = appears(110, 80)
            if small > 0 { stroke(path(painter.communities), style.raion, 0.6, opacity: small * 0.75) }
            stroke(path(painter.raions), style.raion, level == 0 ? 0.6 : 0.9)
            drawRoads()
            stroke(country, style.oblast, level == 0 ? 0.9 : 1.4)

            if areas.mode == .confirmed {
                // A second colour under the line keeps red apart from amber.
                stroke(yellow, style.amberEdge, 3, opacity: 0.75)
                stroke(yellow, style.amber, 1.6)
                stroke(red, style.redEdge, 3, opacity: 0.75)
                stroke(red, style.red, 1.6)
            } else {
                stroke(yellow, style.amberLine, 2, dash: [6.5, 5.5])
                stroke(red, style.redLine, 2, dash: [6.5, 5.5])
            }
            if let home = areas.home {
                let outline = path([home])
                stroke(outline, style.paper, 4.6)
                stroke(outline, style.home, 2.2)
            }
            if areas.mode == .confirmed { for id in areas.rings { drawRing(id) } }
        }

        private func drawRoads() {
            let style = request.style
            guard level > 0 else { return stroke(path(.trunk, level: 0), style.mainRoad, 0.8, opacity: 0.55) }
            if level == 2 { stroke(path(.tertiary, level: 2), style.smallRoad, metres < 75 ? 1.3 : 0.8, opacity: appears(150, 115)) }
            stroke(path(.rail, level: level), style.railway, level == 2 ? 0.9 : 0.6, opacity: level == 2 ? 1 : 0.8)
            let secondary = path(.secondary, level: level), primary = path(.primary, level: level), trunk = path(.trunk, level: level)
            if level == 1 {
                stroke(secondary, style.smallRoad, 0.8)
                stroke(primary, style.smallRoad, 1.3)
                stroke(trunk, style.mainRoadEdge, 2.5)
                stroke(trunk, style.mainRoad, 1.5)
            } else {
                stroke(secondary, style.smallRoad, 1.8)
                stroke(primary, style.roadEdge, 3.2)
                stroke(primary, style.road, 2.2)
                stroke(trunk, style.mainRoadEdge, 4)
                stroke(trunk, style.mainRoad, 2.8)
            }
        }

        /// Territories under a permanent formal alert.
        private func drawHatch() {
            let outline = path(painter.occupied)
            guard !outline.isEmpty else { return }
            context.saveGState()
            context.addPath(outline)
            context.clip(using: .evenOdd)
            // The lines belong to the map, not to the window, so they do not swim. Their step doubles with the scale.
            let step = 5 * 2.0.squareRoot() * exp2((log2(request.unitsPerPoint)).rounded()), points = step / request.unitsPerPoint
            let width = Double(request.width), height = Double(request.height), start = (request.origin.x + request.origin.y) / request.unitsPerPoint
            let lines = CGMutablePath()
            for at in stride(from: -start.truncatingRemainder(dividingBy: points) - points, to: width + height + points, by: points) {
                lines.move(to: CGPoint(x: at, y: 0))
                lines.addLine(to: CGPoint(x: at - height, y: height))
            }
            stroke(lines, request.style.hatch, 1.2, opacity: level == 0 ? 0.85 : level == 1 ? 0.4 : 0.22)
            context.restoreGState()
        }

        func draw(_ names: [PlacedName]) {
            context.setLineJoin(.round)
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            for name in names where name.box.y < bottom + 2 && name.box.y + name.box.height > top - 2 {
                if let dot = name.dot {
                    context.setFillColor(name.color)
                    context.setStrokeColor(request.style.labelEdge)
                    context.setLineWidth(1.4)
                    context.addEllipse(in: dot)
                    context.drawPath(using: .fillStroke)
                }
                // Whole pixels keep the letters sharp.
                let place = CGPoint(x: (name.box.x * request.scale).rounded() / request.scale, y: ((name.box.y + name.ascent) * request.scale).rounded() / request.scale)
                context.textPosition = place
                context.setTextDrawingMode(.stroke)
                context.setStrokeColor(request.style.labelEdge)
                context.setLineWidth(3)
                CTLineDraw(name.line, context)
                context.textPosition = place
                context.setTextDrawingMode(.fill)
                context.setFillColor(name.color)
                CTLineDraw(name.line, context)
            }
        }

        private func drawRing(_ id: RegionID) {
            let center = painter.map.geometry.center(of: id), side = 5.0 + 2 * appears(500, 200)
            let p = CGPoint(x: (center.x - request.origin.x) / request.unitsPerPoint, y: (center.y - request.origin.y) / request.unitsPerPoint)
            context.setFillColor(request.style.card)
            context.setStrokeColor(request.style.redLine)
            context.setLineWidth(1.6)
            context.setLineDash(phase: 0, lengths: [])
            context.addEllipse(in: CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side))
            context.drawPath(using: .fillStroke)
        }
    }
}
