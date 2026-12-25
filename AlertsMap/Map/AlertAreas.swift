import AlertsCore
import BaseCore

/// Which regions are coloured, for the map of the panel and for the large one.
nonisolated struct AlertAreas: Sendable, Equatable {
    var mode = MapScene.Mode.empty
    var red: [RegionID] = [], yellow: [RegionID] = []
    /// Old alerts in communities near the front. They are rings, so they do not compete with new ones.
    var rings: [RegionID] = []
    /// My region, if it is large enough for an outline.
    var home: RegionID?

    init() {}

    init(_ scene: MapScene, _ catalog: RegionCatalog) {
        mode = scene.mode
        home = scene.home.flatMap { Self.isOutlined(catalog[$0]) ? $0 : nil }
        for (id, state) in scene.snapshot?.direct ?? [:] where !catalog[catalog.oblast(of: id)].isStanding {
            let isMine = scene.home.map { catalog.contains(id, $0) } ?? false
            if catalog[id].level == .hromada, state.isLongRunning, !isMine { rings.append(id) }
            else if state.level == .red { red.append(id) } else { yellow.append(id) }
        }
        // The answer of the server has no order, but equal alerts must be equal here.
        red.sort()
        yellow.sort()
        rings.sort()
    }

    /// Cities and communities are too small for an outline, they get a dot.
    static func isOutlined(_ home: Region) -> Bool { home.level != .hromada && home.uid != 31 && home.uid != 30 }
}
