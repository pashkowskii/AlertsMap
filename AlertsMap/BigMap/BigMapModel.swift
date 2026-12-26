import AlertsCore
import AppKit
import BaseCore
import Observation
import TargetsCore

/// What the window of the large map shows. It lives as long as the window.
@Observable
final class BigMapModel {
    static let columnWidth = 340.0
    let alerts: AlertsModel
    let setup: SetupModel
    /// Grouped for the scale of the map.
    let marks: TargetsModel
    /// Grouped once for the list, so its rows do not change with the scale.
    let list: TargetsModel
    @ObservationIgnored let map: DetailMapView
    @ObservationIgnored private let namer: PlaceNamer

    var now = Date()
    var isFullScreen = false { didSet { updateCovered() } }
    var isColumnOpen: Bool { didSet { UserDefaults.standard.set(!isColumnOpen, forKey: "mapColumnIsFolded"); updateCovered() } }
    var hover: MapHover?
    /// Grows with every new alert at home.
    var pulses = 0
    private(set) var level = MapCamera.Level.country
    private(set) var scale = (kilometres: 100, points: 100.0)
    /// The region in the middle of the map: an oblast, closer a raion.
    private(set) var area: RegionID?
    private(set) var isClosest = false
    private(set) var isFarthest = true

    private(set) var chosen: Set<String> = []
    /// When the chosen target left the data. The window says so for ten seconds.
    private(set) var lostAt: Date?
    private(set) var rows: [TargetRow] = []
    /// Reports with an area only.
    private(set) var withoutPoint: [TargetRow] = []
    private(set) var isErrorLargerThanMap = false
    /// Rows must not move away from under the pointer.
    @ObservationIgnored var isListHeld = false
    @ObservationIgnored private var order: [String: Double] = [:]
    @ObservationIgnored private var sortedAt: Date?
    @ObservationIgnored private var listed: (layout: MarkerLayout, minute: Int, l10n: L10n)?

    var l10n: L10n { setup.preferences.l10n }

    init(alerts: AlertsModel, setup: SetupModel, file: DetailFile, camera: MapCamera? = nil, time: TimeSource = .live) {
        (self.alerts, self.setup) = (alerts, setup)
        let geometry = alerts.map.geometry
        namer = PlaceNamer(file: file, map: alerts.map)
        map = DetailMapView(file: file, map: alerts.map, l10n: setup.preferences.l10n, camera: camera)
        marks = TargetsModel(map: alerts.map, grouping: .init(unitsPerPoint: 1), time: time)
        let perKm = geometry.projection.unitsPerKm(atLatitude: 49)
        list = TargetsModel(map: alerts.map, grouping: .init(unitsPerPoint: perKm, crowd: .max, circlesFromKm: .infinity), time: time)
        isColumnOpen = !UserDefaults.standard.bool(forKey: "mapColumnIsFolded")
        updateCovered()
        cameraMoved(map.camera)
        homeMoved()
        map.onCamera = { [weak self] in self?.cameraMoved($0) }
        map.onHover = { [weak self] in self?.hover = $0 }
        map.onMark = { [weak self] marker in
            guard let self else { return }
            let isSame = marker.map { !chosen.isDisjoint(with: $0.members) } ?? true
            choose(isSame ? [] : marker?.members ?? [])
        }
        map.describeMark = { [weak self] in self?.card(of: self?.marks.targets(of: $0) ?? [], heading: $0.heading)?.spoken ?? "" }
        map.describeRegion = { [weak self] region in self.map { $0.alerts.label(region, isSpoken: true, now: $0.now, l10n: $0.l10n) } ?? "" }
    }

    private func updateCovered() { map.covered = isColumnOpen ? Self.columnWidth + 16 : 0 }

    // MARK: Time and data

    func setVisible(_ isVisible: Bool) {
        marks.isVisible = isVisible
        list.isVisible = isVisible
        if isVisible { tick() }
    }

    func consume(_ snapshot: TargetsSnapshot) {
        marks.consume(snapshot)
        list.consume(snapshot)
        update()
    }

    /// Every second while the window can be seen.
    func tick() {
        now = alerts.now
        marks.tick()
        list.tick()
        update()
    }

    func homeMoved() {
        let point = homePoint
        marks.home = alerts.home.flatMap { AlertAreas.isOutlined(alerts.catalog[$0]) ? nil : point }
        order = [:]
        sortedAt = nil
        listed = nil
    }
    private var homePoint: MapPoint? { alerts.home.map { alerts.map.geometry.center(of: $0) } }

    private func update() {
        if let lostAt, now.timeIntervalSince(lostAt) > 10 { self.lostAt = nil }
        if !chosen.isEmpty {
            let left = Set(list.targets(Array(chosen)).map(\.id))
            if left.isEmpty { chosen = []; lostAt = now } else if left != chosen { chosen = left }
        }
        updateRows()
        updateWanted()
    }

    private func updateRows() {
        // An age is said in minutes, so nothing else changes in between.
        let minute = Int(list.serverNow.timeIntervalSince1970 / 10)
        if let listed, listed.layout == list.layout, listed.minute == minute, listed.l10n == l10n { return }
        listed = (list.layout, minute, l10n)
        let isSorting = !isListHeld && sortedAt.map { now.timeIntervalSince($0) >= 30 } ?? true
        var distances: [String: Double] = [:]
        let home = homePoint
        var new: [(row: TargetRow, rank: Double)] = []
        for marker in list.layout.markers {
            let targets = list.targets(of: marker)
            guard let row = TargetRow(targets, heading: marker.isSilhouette ? marker.heading : nil, namer: namer, serverNow: list.serverNow, l10n: l10n) else { continue }
            // Without a region the newest reports are first.
            let distance = home.map { marker.center.distance(to: $0) } ?? targets.map { $0.age(at: list.serverNow) }.min() ?? 0
            let rank = isSorting ? distance : order[row.id] ?? (isListHeld ? .infinity : distance)
            distances[row.id] = rank
            new.append((row, rank))
        }
        order = distances
        if isSorting { sortedAt = now }
        let sorted = new.sorted { ($0.rank, $0.row.id) < ($1.rank, $1.row.id) }.map(\.row)
        if sorted != rows { rows = sorted }
        let others = list.targets(list.layout.withoutPoint).compactMap { TargetRow([$0], heading: nil, namer: namer, serverNow: list.serverNow, l10n: l10n) }
        if others != withoutPoint { withoutPoint = others }
    }

    // MARK: Choice

    var chosenTargets: [Target] { list.targets(chosen.sorted()) }

    /// The mark that holds most of the chosen targets.
    var chosenMarker: Marker? {
        guard !chosen.isEmpty else { return nil }
        return marks.layout.markers.map { ($0, $0.members.count(where: chosen.contains)) }.filter { $0.1 > 0 }.max { ($0.1, $1.0.id) < ($1.1, $0.0.id) }?.0
    }

    func choose(_ ids: some Sequence<String>) {
        chosen = Set(ids)
        lostAt = nil
        updateWanted()
        if let center = middle { map.fly { $0.reveal(center) } }
    }

    /// The next row of the list, or the one before.
    func step(_ by: Int) {
        let all = rows + withoutPoint
        guard !all.isEmpty else { return }
        let current = all.firstIndex { !chosen.isDisjoint(with: $0.members) }
        choose(all[current.map { min(max($0 + by, 0), all.count - 1) } ?? 0].members)
    }

    /// The middle of the chosen targets and the radius that holds their circles.
    private var middle: MapPoint? { circles.map { $0.center } }
    private var circles: (center: MapPoint, radius: Double)? {
        let all = marks.detail(of: chosenTargets).circles
        guard !all.isEmpty else { return nil }
        let center = MapPoint(x: all.reduce(0) { $0 + $1.center.x } / Double(all.count), y: all.reduce(0) { $0 + $1.center.y } / Double(all.count))
        return (center, all.map { $0.radius + $0.center.distance(to: center) }.max() ?? 0)
    }
    var canZoomToChosen: Bool { circles != nil }

    private func updateWanted() {
        map.wanted = chosen.isEmpty ? nil : namer.name(of: chosenTargets, serverNow: list.serverNow, l10n: l10n).settlement
        let isLarger = circles.map { 2 * $0.radius / map.camera.unitsPerPoint > min(map.camera.size.x - map.camera.covered, map.camera.size.y) } ?? false
        if isLarger != isErrorLargerThanMap { isErrorLargerThanMap = isLarger }
    }

    func card(of targets: [Target], heading: Double?) -> TargetCardContent? {
        guard var content = TargetCardContent(heading: heading, targets: targets, serverNow: list.serverNow, l10n: l10n) else { return nil }
        let name = namer.name(of: targets, serverNow: list.serverNow, l10n: l10n)
        content.place = name.isTown ? l10n("Near \(name.title)") : name.title
        content.area = name.detail
        return content
    }

    /// Whether a hollow dot shows where the target was reported.
    var isChosenMoved: Bool { !marks.detail(of: chosenTargets, showsOrigins: true).origins.isEmpty }

    // MARK: Camera

    private func cameraMoved(_ camera: MapCamera) {
        let newLevel = camera.level, bar = camera.scaleBar(longest: 110)
        if newLevel != level { level = newLevel }
        if bar.kilometres != scale.kilometres || abs(bar.points - scale.points) > 0.5 { scale = bar }
        if camera.isFitting != isFarthest { isFarthest = camera.isFitting }
        let isNear = camera.metresPerPoint <= MapCamera.closest * 1.001
        if isNear != isClosest { isClosest = isNear }

        var region = newLevel == .country ? nil : map.region(at: camera.center)
        if let found = region { region = newLevel == .oblast ? alerts.catalog.oblast(of: found) : alerts.catalog.chain(of: found).first { alerts.catalog[$0].level != .hromada } }
        if region != area { area = region }

        // In steps, so the groups do not change with every frame of a gesture.
        let units = pow(2, (log2(camera.unitsPerPoint * DetailMapView.markScale(metresPerPoint: camera.metresPerPoint)) * 4).rounded() / 4)
        marks.pace = camera.metresPerPoint < 200 ? .seconds(1) : .seconds(5)
        marks.setGrouping(.init(unitsPerPoint: units, crowd: newLevel == .country ? 30 : .max, circlesFromKm: 0))
        updateWanted()
    }

    func showCountry() { map.fly { $0.showCountry() } }
    func show(_ region: RegionID) { map.fly { [geometry = alerts.map.geometry] in $0.show(geometry.box(of: region)) } }
    func showHome() { if let home = alerts.home { show(home) } }
    func zoomToChosen() { if let circles { map.fly { $0.show(center: circles.center, radius: circles.radius) } } }
    func zoom(in isIn: Bool) { map.zoom(by: isIn ? 2 : 0.5) }

    // MARK: What the map draws

    /// A translation takes too long to look it up for every mark in every frame, and there are only a few different ages.
    @ObservationIgnored private var ages: (l10n: L10n?, texts: [ClosedRange<Int>: String]) = (nil, [:])
    private func age(of targets: [Target], _ now: Date, _ l10n: L10n) -> String? {
        let minutes = targets.filter { $0.reportedAt != nil }.map { Int(max(0, $0.age(at: now)) / 60) }
        guard let newest = minutes.min(), let oldest = minutes.max() else { return nil }
        if let known = ages.texts[newest...oldest] { return known }
        let text = l10n.age(of: targets, serverNow: now)
        ages.texts[newest...oldest] = text
        return text
    }

    var scene: MarkScene {
        var scene = MarkScene(layout: marks.layout, opacity: marks.opacity, chosen: chosenMarker?.id)
        if !chosen.isEmpty { scene.detail = marks.detail(of: marks.targets(chosen.sorted()), showsOrigins: true) }
        if level != .country {
            let l10n = l10n, now = marks.serverNow
            if ages.l10n != l10n { ages = (l10n, [:]) }
            for marker in marks.layout.markers { scene.captions[marker.id] = age(of: marks.targets(of: marker), now, l10n) }
        }
        scene.dimsOthers = false
        scene.fillsCircles = level != .town
        return scene
    }
}
