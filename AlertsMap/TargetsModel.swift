import BaseCore
import Foundation
import Observation
import TargetsCore

/// The targets for the map. Nothing here can reach the alerts, the menu bar, the sounds or the notifications.
@Observable
final class TargetsModel {
    private(set) var layout = MarkerLayout()
    private(set) var link = TargetsSnapshot.Link.off
    private(set) var opacity = 0.0
    private(set) var isPartlyUnreadable = false
    private(set) var isTruncated = false
    /// The moment for which the marks are computed, on the clock of the server.
    private(set) var serverNow = Date()

    @ObservationIgnored private let map: MapFile
    @ObservationIgnored private let time: TimeSource
    /// How the marks are grouped: for the panel, for the large map at its scale, or for a list.
    @ObservationIgnored private(set) var grouping: MarkerLayout.Grouping
    /// The marks move once in five seconds in the panel. Close to a town a finer step is visible.
    @ObservationIgnored var pace = Duration.seconds(5)
    @ObservationIgnored private var snapshot = TargetsSnapshot()
    @ObservationIgnored private var byID: [String: Target] = [:]
    @ObservationIgnored private var lastLayout: Duration?
    @ObservationIgnored private var hasNews = false
    @ObservationIgnored var home: MapPoint?
    /// Nothing is computed while nobody looks.
    @ObservationIgnored var isVisible = false { didSet { if isVisible { update() } } }

    init(map: MapFile, grouping: MarkerLayout.Grouping, time: TimeSource = .live) {
        self.map = map
        self.grouping = grouping
        self.time = time
    }

    /// Another scale of the map. The old groups mean nothing there.
    func setGrouping(_ new: MarkerLayout.Grouping) {
        guard new != grouping else { return }
        grouping = new
        if isVisible { update(keepsGroups: false) }
    }

    /// How old the data is, for "Targets as of 19:46".
    var confirmedAt: Date? { snapshot.confirmedAt.map { time.wall().addingTimeInterval(-(time.uptime() - $0).seconds) } }

    func consume(_ snapshot: TargetsSnapshot) {
        self.snapshot = snapshot
        byID = Dictionary(uniqueKeysWithValues: snapshot.targets.map { ($0.id, $0) })
        hasNews = true
        tick()
    }

    /// Every second.
    /// During an attack reports come many times a second, they are shown at most once in two seconds.
    func tick() {
        guard isVisible, link != .off || snapshot.isOn else { return }
        // The first marks and a switched off layer do not wait.
        if layout.markers.isEmpty || !snapshot.isOn, hasNews { return update() }
        if let lastLayout, time.uptime() - lastLayout < (hasNews ? min(pace, .seconds(2)) : pace) - .milliseconds(200) { updateLink() } else { update() }
    }

    func targets(of marker: Marker) -> [Target] { marker.members.compactMap { byID[$0] } }
    func targets(_ ids: [String]) -> [Target] { ids.compactMap { byID[$0] } }

    private func updateLink() {
        let uptime = time.uptime()
        set(\.link, snapshot.link(uptime: uptime))
        set(\.opacity, snapshot.opacity(uptime: uptime))
    }

    private func update(keepsGroups: Bool = true) {
        let uptime = time.uptime()
        updateLink()
        set(\.isPartlyUnreadable, snapshot.isPartlyUnreadable)
        lastLayout = uptime
        hasNews = false
        guard opacity > 0, let serverNow = snapshot.serverNow(uptime: uptime) else {
            set(\.layout, MarkerLayout())
            return
        }
        self.serverNow = serverNow
        let new = MarkerLayout.make(
            snapshot.targets, serverNow: serverNow, projection: map.geometry.projection, grouping: grouping, home: home, previous: keepsGroups ? layout : nil
        )
        set(\.isTruncated, snapshot.isTruncated || new.isTruncated)
        set(\.layout, new)
    }

    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<TargetsModel, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    /// What is drawn only for the mark under the pointer: the true size of the error and earlier reports.
    func detail(of marker: Marker) -> MarkDetail { detail(of: targets(of: marker)) }

    /// `showsOrigins`: also where the moved marks were reported.
    func detail(of targets: [Target], showsOrigins: Bool = false) -> MarkDetail {
        var detail = MarkDetail()
        for target in targets {
            let now = target.reckoned(at: serverNow)
            guard let position = now.position else { continue }
            detail.circles.append(MarkDetail.Circle(
                center: map.geometry.projection.point(position), radius: now.radiusKm * map.geometry.projection.unitsPerKm(atLatitude: position.lat)
            ))
            detail.trails += target.trail.map { $0.map(map.geometry.projection.point) }
            if showsOrigins, now.movedKm > 0.5, let origin = target.position { detail.origins.append(map.geometry.projection.point(origin)) }
        }
        return detail
    }
}
