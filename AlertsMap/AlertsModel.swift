import AlertsCore
import BaseCore
import Foundation
import Observation

/// The state of the alerts for the interface. It knows nothing about the targets.
@Observable
final class AlertsModel {
    let map: MapFile
    var catalog: RegionCatalog { map.catalog }
    @ObservationIgnored private let time: TimeSource
    @ObservationIgnored private var detector = HomeEventDetector()
    @ObservationIgnored private var nextCheck: Task<Void, Never>?
    /// The network needs a moment after sleep. A lost connection is news only after that.
    static let wakeGrace = Duration.seconds(60)
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var wokeAt: Duration?
    /// The menu bar, the sounds and the notifications.
    @ObservationIgnored var onChange: (HomeStatus, [HomeEvent]) -> Void = { _, _ in }

    private(set) var report = AlertsReport()
    private(set) var home: RegionID?
    private(set) var status = HomeStatus.unknown(.loading, last: .nothing)
    private(set) var rows: [AlertRow] = []

    init(map: MapFile, home: RegionID?, time: TimeSource = .live) {
        self.map = map
        self.home = home
        self.time = time
    }

    var isConfirmed: Bool { if case .unknown(let reason, _) = status { reason == .homeNotSet && Freshness.of(age: age) == .fresh } else { true } }
    var now: Date { time.wall() }
    private var age: Duration? { report.confirmedAt.map { time.uptime() - $0 } }

    func consume(_ report: AlertsReport) {
        if report.snapshot != self.report.snapshot { rows = rows(for: report) }
        self.report = report
        evaluate()
    }

    func setHome(_ home: RegionID?) {
        guard home != self.home else { return }
        self.home = home
        detector.homeChanged()
        rows = rows(for: report)
        evaluate()
    }

    func fellAsleep() { isAsleep = true }

    func wokeUp() {
        isAsleep = false
        wokeAt = time.uptime()
        evaluate()
    }

    /// Runs after every answer, at every moment the state changes by itself, and before the panel opens.
    /// It does not wait for the requests, so a hanging one cannot keep an old state alive.
    func evaluate() {
        let new = HomeStatus.evaluate(report: report, home: home, catalog: catalog, uptime: time.uptime())
        if new != status { status = new }
        let isAwake = !isAsleep && wokeAt.map { time.uptime() - $0 >= Self.wakeGrace } ?? true
        onChange(new, detector.consume(new, age: age, canReportLoss: isAwake))

        // The next threshold, or the next minute in the menu bar.
        var pause = age.flatMap(Freshness.untilNextChange) ?? .seconds(3600)
        if case .alert(let alert) = new, let since = alert.state.since {
            let passed = now.timeIntervalSince(since)
            pause = min(pause, .seconds(60 - max(0, passed).truncatingRemainder(dividingBy: 60)))
        }
        nextCheck?.cancel()
        nextCheck = Task { [weak self, time] in
            guard (try? await time.sleep(pause + .milliseconds(50), .milliseconds(100))) != nil else { return }
            self?.evaluate()
        }
    }

    private func rows(for report: AlertsReport) -> [AlertRow] {
        report.snapshot.map { AlertRow.rows(for: $0, home: home, catalog: catalog) } ?? []
    }
}

extension AlertsModel {
    /// "Bila Tserkva Raion, Kyiv Oblast: drones, 12 min"
    /// `isShort`: without the names of the larger regions around it.
    /// `isSpoken`: for VoiceOver, with the level that others see as a colour.
    func label(_ region: RegionID, isShort: Bool = false, isSpoken: Bool = false, now: Date, l10n: L10n) -> String {
        let name = catalog.chain(of: region).prefix(isShort ? 1 : 3).map { l10n.title(catalog[$0]) }.joined(separator: ", ")
        guard isConfirmed, let snapshot = report.snapshot else { return l10n("\(name): status unknown") }
        if catalog[catalog.oblast(of: region)].isStanding { return l10n("\(name): occupied territory") }
        guard let alert = snapshot.state(of: region, catalog) else { return l10n("\(name): no alert") }
        let time = alert.since.map { ", " + l10n.duration(now.timeIntervalSince($0)) } ?? ""
        let level = isSpoken ? l10n.lowercasedFirst(l10n.level(alert.level, isStated: alert.isLevelStated)) + ", " : ""
        let threat = level + l10n.lowercasedFirst(l10n.prefix(alert.threat)) + time
        return alert.isPart ? l10n("\(name): in a part of it, \(threat)") : "\(name): \(threat)"
    }

    /// What the map draws.
    func scene(highlighted: Set<RegionID>? = nil) -> MapScene {
        MapScene(snapshot: report.snapshot, mode: isConfirmed ? .confirmed : report.snapshot == nil ? .empty : .lastKnown, home: home, highlighted: highlighted)
    }
}
