import AlertsCore
import BaseCore
import Foundation
import Observation

/// The pages of the panel. Everything except the large map is one of them.
enum PanelPage: Equatable {
    case map, settings, region, sound, token, setup

    /// Where «back» leads.
    var parent: PanelPage? {
        switch self {
        case .map, .setup: nil
        case .settings: .map
        case .region, .sound, .token: .settings
        }
    }
    /// The user goes to a browser for the token, so a click there must not close these.
    var staysOpen: Bool { self == .token || self == .setup }
}

/// What only the open panel needs: the page, the clock, the pointer and the expanded groups.
@Observable
final class PanelState {
    private(set) var page = PanelPage.map
    private(set) var isForward = true
    /// The height of every page except the map. Less on a small screen.
    var pageHeight: CGFloat = 620
    var now = Date()
    var hover: MapHover?
    var hoveredRow: String?
    /// The mark under the pointer.
    var mark: String?
    var isMarkPinned = false
    /// Grows when a pinned mark has to be let go.
    private(set) var unpins = 0
    var expanded: Set<String> = []
    /// Grows with every new alert at home. The map answers with two rings.
    var pulses = 0
    @ObservationIgnored var onPage: (PanelPage) -> Void = { _ in }

    func go(_ new: PanelPage) {
        guard new != page else { return }
        isForward = new.parent == page
        resetMap()
        page = new
        onPage(new)
    }

    func unpin() { unpins += 1 }

    func resetMap() {
        hover = nil
        hoveredRow = nil
        mark = nil
        if isMarkPinned { unpin() }
        isMarkPinned = false
        expanded = []
    }
}

/// What the large map shows when it opens.
enum MapStart { case country, place(MapPoint), targets([String]) }

struct PanelActions {
    var refresh: () -> Void = {}
    var close: () -> Void = {}
    var open: (URL) -> Void = { _ in }
    var openMap: (MapStart) -> Void = { _ in }
}

enum Links {
    static let alerts = URL(string: "https://alerts.in.ua/")!
    static let token = URL(string: "https://alerts.in.ua/api-request")!
    static let neptun = URL(string: "https://neptun.in.ua/")!
    static let openStreetMap = URL(string: "https://www.openstreetmap.org/copyright")!
    static let overture = URL(string: "https://docs.overturemaps.org/attribution/")!
    static let boundaries = URL(string: "https://github.com/slawomirmatuszak/ukrainian_geodata")!
}
