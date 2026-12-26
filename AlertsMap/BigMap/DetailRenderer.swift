import AppKit
import BaseCore
import CoreText
import CoreVideo
import IOSurface

/// Makes pictures of the map away from the main thread, one after another. Keeps the names it has already prepared.
actor DetailRenderer {
    private struct Look: Hashable { var text: String; var size: CGFloat; var weight: CGFloat; var spacing: CGFloat }
    private struct Name { let line: CTLine; let width: Double; let ascent: Double; let descent: Double }
    private let painter: DetailPainter
    private var names: [Look: Name] = [:]
    private var surfaces: [IOSurface] = []
    /// Not yet on the display, so nothing else marks it as used.
    private var latest: IOSurface?
    private var cleaning: Task<Void, Never>?

    init(painter: DetailPainter) { self.painter = painter }

    /// The display reads the picture from the same memory. An ordinary image would first be copied on the main thread.
    /// `names`: where the names of the places are in the picture, in points.
    func picture(_ request: DetailRequest) -> (surface: IOSurface, names: [LabelLayout.Box])? {
        guard let surface = surface(Int(Double(request.width) * request.scale), Int(Double(request.height) * request.scale)) else { return nil }
        let names = request.hasLabels ? place(request) : []
        painter.paint(request, names: names, into: surface)
        cleaning?.cancel()
        cleaning = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { await self?.releaseUnused() }
        }
        return (surface, names.map(\.box))
    }

    /// While the map moves, two large pictures take turns. A map that rests needs only one.
    private func releaseUnused() {
        // The lines of names lie between the free pieces and would keep them.
        names = [:]
        surfaces.removeAll { !$0.isInUse && $0 != latest }
        Self.returnFreeMemory()
    }

    /// Drawing leaves about 100 MB of free pieces, which the allocator would keep.
    static func returnFreeMemory() { malloc_zone_pressure_relief(nil, 0) }

    func discard() {
        cleaning?.cancel()
        (surfaces, latest, names) = ([], nil, [:])
    }

    /// Memory that is no longer on the display is used again.
    private func surface(_ width: Int, _ height: Int) -> IOSurface? {
        guard width > 0, height > 0 else { return nil }
        if let free = surfaces.first(where: { $0.width == width && $0.height == height && !$0.isInUse && $0 != latest }) { latest = free; return free }
        let surface = IOSurface(properties: [
            .width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4), .pixelFormat: kCVPixelFormatType_32BGRA,
        ])
        if let surface, let profile = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() { IOSurfaceSetValue(surface as IOSurfaceRef, kIOSurfaceColorSpace, profile) }
        surfaces.removeAll { !$0.isInUse && $0 != latest }
        if let surface { surfaces.append(surface) }
        latest = surface
        return surface
    }

    private func name(_ look: Look) -> Name {
        if let name = names[look] { return name }
        if names.count > 3000 { names = [:] }
        let font = NSFont.systemFont(ofSize: look.size, weight: NSFont.Weight(look.weight))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: look.text, attributes: [
            .font: font, .kern: look.spacing, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let name = Name(line: line, width: width - look.spacing, ascent: ascent, descent: descent)
        names[look] = name
        return name
    }

    private func place(_ request: DetailRequest) -> [PlacedName] {
        var layout = LabelLayout(), result: [PlacedName] = []
        let metres = request.metresPerPoint, places = painter.file.settlements
        func point(_ p: MapPoint) -> CGPoint { CGPoint(x: (p.x - request.origin.x) / request.unitsPerPoint, y: (p.y - request.origin.y) / request.unitsPerPoint) }
        let view = CGRect(x: 0, y: 0, width: request.width, height: request.height).insetBy(dx: -60, dy: -20)

        func place(_ settlement: Settlement) {
            let at = point(settlement.point)
            guard view.contains(at) else { return }
            let isCapital = settlement.kind == .capital, people = settlement.population
            let size: CGFloat = people > 700_000 ? 15 : isCapital || people > 200_000 ? 13 : people > 40_000 ? 12 : people > 5000 ? 11.5 : 11
            let weight: NSFont.Weight = isCapital || people > 200_000 ? .semibold : people > 5000 ? .medium : .regular
            let name = name(Look(text: settlement.title(in: request.l10n.names), size: size, weight: weight.rawValue, spacing: 0))
            let dot = isCapital || people > 200_000 ? 3.0 : people > 5000 ? 2.3 : 1.7
            guard let box = layout.place(x: at.x, y: at.y, dot: dot, width: name.width, height: name.ascent + name.descent) else { return }
            result.append(PlacedName(
                line: name.line, ascent: name.ascent, box: box, color: people > 5000 ? request.style.label : request.style.labelSmall,
                dot: CGRect(x: at.x - dot, y: at.y - dot, width: 2 * dot, height: 2 * dot)
            ))
        }

        if let wanted = request.wanted, places.indices.contains(wanted) { place(places[wanted]) }
        for (title, lat, lon) in Self.farNames(request.l10n) {
            let at = point(painter.map.geometry.projection.point(GeoPoint(lat: lat, lon: lon)))
            guard metres > 180, view.contains(at) else { continue }
            let name = name(Look(text: title, size: 13, weight: NSFont.Weight.regular.rawValue, spacing: 2.5))
            let box = LabelLayout.Box(x: at.x - name.width / 2, y: at.y - 8, width: name.width, height: name.ascent + name.descent)
            guard layout.isFree(box) else { continue }
            layout.take(box)
            result.append(PlacedName(line: name.line, ascent: name.ascent, box: box, color: request.style.labelFar))
        }
        // The closer, the smaller places appear. The main cities of the oblasts are always first.
        let least = metres > 700 ? Int.max : metres > 450 ? 150_000 : Int(8000 * pow(metres / 230, 3))
        for settlement in places where settlement.kind == .capital { place(settlement) }
        for settlement in places {
            // The largest are first in the file.
            if settlement.population < least { break }
            if settlement.kind != .capital { place(settlement) }
        }
        return result
    }

    private static func farNames(_ l10n: L10n) -> [(String, Double, Double)] {
        [
            (l10n("Black Sea"), 45.35, 31.4), (l10n("Sea of Azov"), 46.15, 36.7), (l10n("Poland"), 51.0, 22.4), (l10n("Belarus"), 52.3, 28.2), (l10n("Russia"), 51.6, 37.4),
            (l10n("Moldova"), 47.1, 28.5), (l10n("Romania"), 46.6, 25.4), (l10n("Slovakia"), 48.95, 21.4), (l10n("Hungary"), 47.7, 21.6),
        ]
    }
}
