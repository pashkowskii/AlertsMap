import Foundation
import Testing
@testable import BaseCore

private let resources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../AlertsMap/Resources")
private let bytes = try! Data(contentsOf: resources.appending(path: "detail.bin"), options: .alwaysMapped)
private let detail = try! DetailFile(data: bytes, map: map)
private func at(_ lat: Double, _ lon: Double) -> MapPoint { map.geometry.projection.point(GeoPoint(lat: lat, lon: lon)) }

@Suite struct DetailFileTests {
    @Test func placesAreWhereTheyShouldBe() throws {
        #expect(detail.settlements.count > 29_000)
        for (name, lat, lon) in [("Київ", 50.45, 30.52), ("Севастополь", 44.60, 33.53), ("Ужгород", 48.62, 22.30), ("Шептицький", 50.39, 24.24), ("Васильків", 50.18, 30.32)] {
            let place = try #require(detail.settlements.first { $0.name == name })
            #expect(place.point.distance(to: at(lat, lon)) < 60, "\(name)")
        }
        #expect(detail.settlements.filter { $0.kind == .capital }.count == 26)
        #expect(zip(detail.settlements, detail.settlements.dropFirst()).allSatisfy { $0.population >= $1.population })
        #expect(!detail.settlements.contains { $0.name.lowercased().contains { "ыэъё".contains($0) } })
    }

    /// The fine borders belong to the same regions as the borders of the panel.
    @Test func bordersMatchThePanel() {
        for region in map.catalog.regions where region.level != .hromada {
            #expect(detail.contains(region.id, map.geometry.center(of: region.id)), "\(region.key)")
        }
        let missed = map.catalog.regions.filter { $0.level == .hromada && !detail.contains($0.id, map.geometry.center(of: $0.id)) }
        // Two small communities beside Kyiv lost their real shape in the borders of the panel.
        #expect(Set(missed.map(\.town)) == ["Коцюбинське", "Борщагівка"])
        for (name, lat, lon) in [("Коцюбинська громада", 50.4906, 30.3326), ("Борщагівська громада", 50.4077, 30.3700)] {
            #expect(map.catalog.regions.contains { $0.name == name && detail.contains($0.id, at(lat, lon)) }, "\(name)")
        }
        #expect(detail.region(at: at(50.45, 30.52), in: map.catalog).map { map.catalog[$0].name } == "м. Київ")
        #expect(detail.region(at: at(49.80, 30.13), in: map.catalog).map { map.catalog[$0].name } == "Білоцерківський район")
        #expect(detail.region(at: at(52.23, 21.01), in: map.catalog) == nil)
        #expect(detail.region(at: at(46.2, 31.5), in: map.catalog) == nil)
    }

    @Test func everyShapeCanBeRead() {
        for kind in DetailFile.Kind.allCases where kind != .region {
            for level in 0..<DetailFile.levels {
                for item in detail.items(kind, level: level) {
                    var points = 0, isOutside = false
                    detail.forEachLine(of: item) { line in
                        points += line.count
                        isOutside = isOutside || line.contains { $0.x < item.minX || $0.x > item.maxX || $0.y < item.minY || $0.y > item.maxY }
                    }
                    #expect(points > 1 && !isOutside, "\(kind) \(level)")
                }
            }
        }
    }

    @Test func damagedFilesAreRefused() {
        for length in [0, 3, 43, 44, 5000, bytes.count - 1] { #expect(throws: DetailFile.Damaged.self) { try DetailFile(data: bytes.prefix(length), map: map) } }
        for (offset, value) in [(0, UInt8(0)), (4, 0xFF), (16, 1), (44, 99), (45, 9)] {
            var broken = Data(bytes)
            broken[offset] = value
            #expect(throws: DetailFile.Damaged.self, "\(offset)") { try DetailFile(data: broken, map: map) }
        }
    }
}

@Suite struct CameraTests {
    private func camera(_ width: Double = 1440, _ height: Double = 900, covered: Double = 356) -> MapCamera {
        var camera = MapCamera(projection: map.geometry.projection)
        camera.resize(MapPoint(x: width, y: height), covered: covered)
        return camera
    }

    @Test func startsWithTheWholeCountry() {
        for (width, height) in [(900.0, 600.0), (1440, 900), (3440, 1440)] {
            let camera = camera(width, height), size = map.geometry.projection.size
            let first = camera.point(MapPoint(x: 0, y: 0)), last = camera.point(size)
            #expect(first.x >= 356 && first.y >= 0 && last.x <= width && last.y <= height)
            #expect(camera.level == .country && camera.isFitting)
        }
    }

    @Test func zoomKeepsThePlaceUnderThePointer() {
        var camera = camera()
        let pointer = MapPoint(x: 900, y: 400)
        camera.zoom(by: 3, at: pointer)
        let place = camera.mapPoint(pointer)
        for factor in [1.3, 2, 0.8, 1.7] {
            camera.zoom(by: factor, at: pointer)
            #expect(camera.mapPoint(pointer).distance(to: place) < 0.01)
        }
        #expect(camera.point(camera.mapPoint(pointer)).distance(to: pointer) < 1e-6)
    }

    @Test func hasLimits() {
        var camera = camera()
        camera.zoom(by: 1e9)
        #expect(abs(camera.metresPerPoint - MapCamera.closest) < 0.01 && camera.level == .town)
        for _ in 0..<50 { camera.move(byX: 5000, y: 5000) }
        #expect(camera.center.x >= 0 && camera.center.y >= 0)
        camera.zoom(by: 1e-9)
        #expect(camera.isFitting)
        #expect(camera.center.distance(to: MapPoint(x: map.geometry.projection.size.x / 2, y: map.geometry.projection.size.y / 2)) < 1)
        camera.zoom(by: .nan)
        camera.zoom(by: 0)
        #expect(camera.isFitting)
    }

    @Test func showsWhatIsAskedFor() {
        var camera = camera()
        let kyiv = at(50.45, 30.52), radius = 15 * map.geometry.projection.unitsPerKm(atLatitude: 50.45)
        camera.show(center: kyiv, radius: radius)
        #expect(abs(2 * radius / camera.unitsPerPoint - 450) < 1)
        camera.show(center: kyiv, radius: radius / 100)
        #expect(camera.metresPerPoint >= MapCamera.closest - 0.01)
        camera.reveal(at(50.45, 32.0))
        let point = camera.point(at(50.45, 32.0))
        #expect(point.x > 356 && point.x < 1440 && point.y > 0 && point.y < 900)
        let bar = camera.scaleBar(longest: 120)
        #expect(bar.points <= 120 && bar.points > 40)
    }

    @Test func flightStartsAndEndsExactly() {
        let a = camera()
        var b = a
        b.show(center: at(49.8, 30.1), radius: 200)
        #expect(MapCamera.between(a, b, 0) == a && MapCamera.between(a, b, 1) == b)
        let half = MapCamera.between(a, b, 0.5)
        #expect(half.unitsPerPoint < a.unitsPerPoint && half.unitsPerPoint > b.unitsPerPoint)
    }
}

@Suite struct CaptionLayoutTests {
    private let mark = LabelLayout.Box(x: 100, y: 100, width: 20, height: 20)
    private func place(marks: [LabelLayout.Box] = [], names: [LabelLayout.Box] = []) -> LabelLayout.Box {
        var layout = CaptionLayout(marks: [mark] + marks, names: names)
        return layout.place(around: mark, width: 60, height: 16, gap: 4)
    }

    @Test func belowUnlessSomethingIsThere() {
        let below = LabelLayout.Box(x: 80, y: 124, width: 60, height: 16), above = LabelLayout.Box(x: 80, y: 80, width: 60, height: 16)
        let right = LabelLayout.Box(x: 124, y: 102, width: 60, height: 16), left = LabelLayout.Box(x: 36, y: 102, width: 60, height: 16)
        #expect(place() == below)
        #expect(place(names: [below]) == above)
        #expect(place(marks: [below], names: [above]) == right)
        #expect(place(marks: [below, above, right]) == left)
        // Without a free side a name is covered, not a mark.
        #expect(place(marks: [below, right, left], names: [above]) == above)
    }

    @Test func captionsDoNotCoverEachOther() {
        let other = LabelLayout.Box(x: 135, y: 95, width: 20, height: 20)
        var layout = CaptionLayout(marks: [mark, other], names: [])
        let boxes = [mark, other].map { layout.place(around: $0, width: 60, height: 16, gap: 4) } + [mark, other]
        for (index, box) in boxes.enumerated() { for other in boxes.dropFirst(index + 1) { #expect(!box.overlaps(other, room: 0)) } }
    }
}

@Suite struct LabelLayoutTests {
    @Test func namesDoNotOverlap() {
        var layout = LabelLayout(), boxes: [LabelLayout.Box] = []
        for index in 0..<400 {
            let x = Double(index * 37 % 900), y = Double(index * 53 % 600)
            if let box = layout.place(x: x, y: y, dot: 2, width: Double(30 + index * 7 % 80), height: 14) { boxes.append(box) }
        }
        #expect(boxes.count > 50)
        for (index, box) in boxes.enumerated() { for other in boxes.dropFirst(index + 1) { #expect(!box.overlaps(other, room: 0)) } }
    }
}
