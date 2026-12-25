import AlertsCore
import BaseCore
import SwiftUI
import TargetsCore

struct PanelView: View {
    static let width: CGFloat = 440
    static let maxHeight: CGFloat = 640
    let model: AlertsModel
    let targets: TargetsModel
    let setup: SetupModel
    let shapes: MapShapes
    let state: PanelState
    var menuIcon = NSImage()
    var actions = PanelActions()

    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    @Environment(\.colorSchemeContrast) private var contrast
    private var l10n: L10n { setup.preferences.l10n }
    private var cardOpacity: Double { isOpaque || contrast == .increased ? 1 : 0.9 }

    var body: some View {
        let isMap = state.page == .map
        ZStack(alignment: .top) {
            // Stays alive under the other pages, so going back costs nothing.
            mapPage
                .opacity(isMap ? 1 : 0).offset(x: isMap || isStill ? 0 : -16)
                .allowsHitTesting(isMap).accessibilityHidden(!isMap)
            if !isMap {
                PagesView(model: model, setup: setup, state: state, menuIcon: menuIcon, actions: actions)
                    .frame(height: state.pageHeight)
                    .transition(.opacity.combined(with: .offset(x: isStill ? 0 : 24)))
            }
        }
        .animation(.easeOut(duration: isStill ? 0.12 : 0.22), value: state.page)
        .frame(width: Self.width, height: isMap ? nil : state.pageHeight, alignment: .top)
        .environment(\.l10n, l10n)
        .environment(\.locale, l10n.locale)
    }

    private var mapPage: some View {
        let content = StatusContent(model.status, home: model.home, catalog: model.catalog, now: state.now, l10n: l10n)
        let rows = RowContent.make(model.rows, home: model.home, catalog: model.catalog, now: state.now, l10n: l10n)
        return VStack(spacing: 8) {
            StatusCard(content: content) { state.go(.settings) }
            if let travel { TravelLine(region: travel, model: setup) } else if let obstacle { ObstacleLine(obstacle: obstacle) { fix(obstacle) } }
            VStack(spacing: 0) {
                map(rows)
                if model.isConfirmed { list(rows, statusHeight: StatusCard.height(content) + (travel != nil ? TravelLine.height + 8 : obstacle != nil ? ObstacleLine.height + 8 : 0)) } else { FailureView(status: model.status, go: state.go, actions: actions) }
                footer
            }
            .padding(.top, 10)
            .frame(maxWidth: .infinity)
            .background(Color(Palette.card).opacity(cardOpacity), in: .rect(cornerRadius: 18))
        }
        .padding(10)
        .frame(width: Self.width)
    }

    private var travel: RegionID? {
        if case .alert = model.status { return nil }
        return setup.travel
    }

    /// During an alert the panel is about the alert only.
    private var obstacle: Obstacle? {
        guard setup.preferences.isSetUp else { return nil }
        if case .alert = model.status { return nil }
        return .first(problem: model.report.problem, permission: setup.knowsPermission ? setup.permission : nil, needsLoginApproval: setup.needsLoginApproval)
    }

    private func fix(_ obstacle: Obstacle) {
        switch obstacle {
        case .blocked: actions.refresh()
        case .notificationsOff, .notificationsNotAsked: Task { await setup.allowNotifications() }
        case .loginNotApproved: setup.openLoginItems()
        }
    }

    private func map(_ rows: [RowContent]) -> some View {
        MapView(
            shapes: shapes,
            scene: model.scene(highlighted: highlighted(rows)),
            marks: MarkScene(layout: targets.layout, opacity: targets.opacity, chosen: chosen?.id, detail: chosen.map(targets.detail) ?? MarkDetail()),
            label: l10n("Map of Ukraine. \(rows.isEmpty ? l10n("No alerts in the list") : rows.map { "\($0.title), \($0.subtitle)" }.joined(separator: ". "))"),
            pulses: state.pulses, onHover: { state.hover = $0 }, onMark: { state.mark = $0; state.isMarkPinned = $1 }, onOpen: openMap, unpins: state.unpins, isActive: state.page == .map
        )
        .frame(width: MapShapes.size.width, height: MapShapes.size.height)
        .overlay(alignment: .bottomLeading) {
            if targets.link != .off { TargetsLegend(layout: targets.layout, withoutPoint: targets.layout.withoutPoint.count).padding(.leading, 4).padding(.bottom, 2).allowsHitTesting(false) }
        }
        .overlay(alignment: .topTrailing) {
            Button { actions.openMap(.country) } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(Palette.ink))
                    .frame(width: 28, height: 28).background(Color(Palette.status), in: .circle).overlay(Circle().strokeBorder(Color(Palette.border))).contentShape(.circle)
            }
            .buttonStyle(.plain).help(l10n("Large map")).accessibilityLabel(l10n("Large map"))
        }
        .overlay(alignment: .topLeading) { if let hover = state.hover, chosen == nil { MapLabel(text: model.label(hover.region, now: state.now, l10n: l10n), point: hover.point) } }
        .overlay(alignment: .topLeading) {
            if let chosen, let content = TargetCardContent(heading: chosen.heading, targets: targets.targets(of: chosen), serverNow: targets.serverNow, l10n: l10n) {
                TargetCard(kind: chosen.kind, content: content, point: shapes.point(chosen.center)).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: chosen?.id)
    }

    private func openMap(_ point: MapPoint) {
        let hit = targets.opacity > 0 ? targets.layout.hit(point, slop: 5, unitsPerPoint: shapes.unitsPerPoint) : nil
        actions.openMap(hit.map { .targets($0.members) } ?? .place(point))
    }

    private var chosen: Marker? { state.mark.flatMap { id in targets.layout.markers.first { $0.id == id } } }

    private func highlighted(_ rows: [RowContent]) -> Set<RegionID>? {
        guard let id = state.hoveredRow else { return nil }
        let parts = id.split(separator: "/").map(String.init)
        guard let row = rows.first(where: { $0.id == parts[0] }) else { return nil }
        let regions = parts.count > 1 ? row.members.first { $0.id == parts[1] }?.regions : row.regions
        return regions.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func list(_ rows: [RowContent], statusHeight: CGFloat) -> some View {
        let height = AlertListView.height(rows, expanded: state.expanded)
        let room = Self.maxHeight - 28 - statusHeight - 10 - MapShapes.size.height - 6 - (targets.link == .off ? 35 : 55)
        return ScrollView { AlertListView(rows: rows, state: state) }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(height, room))
            .padding(.top, 6)
    }

    private var footer: some View {
        VStack(spacing: 4) {
            HStack {
                Text(verbatim: age).monospacedDigit()
                Spacer()
                LinkButton(title: l10n("Alerts: alerts.in.ua")) { actions.open(Links.alerts) }
            }
            .frame(height: 16)
            if targets.link != .off {
                HStack {
                    Text(verbatim: l10n.note(
                        targets.link, isEmpty: targets.layout.markers.isEmpty && targets.layout.withoutPoint.isEmpty, isTruncated: targets.isTruncated,
                        isPartlyUnreadable: targets.isPartlyUnreadable, confirmedAt: targets.confirmedAt
                    )).monospacedDigit().lineLimit(1).minimumScaleFactor(0.9)
                    Spacer()
                    LinkButton(title: l10n("Data: NEPTUN")) { actions.open(Links.neptun) }
                }
                .frame(height: 16)
            }
        }
        .font(.system(size: 12)).foregroundStyle(Color(Palette.dim))
        .padding(EdgeInsets(top: 8, leading: 16, bottom: 11, trailing: 16))
    }

    private var age: String {
        guard let at = model.report.confirmedWall else { return l10n("Alerts are not loaded yet") }
        return model.isConfirmed ? l10n("Updated \(l10n.ago(state.now.timeIntervalSince(at)))") : l10n("Data from \(l10n.time(at))")
    }
}

/// The name of the region under the pointer, kept inside the map.
struct MapLabel: View {
    let text: String
    let point: CGPoint
    var bounds = CGRect(origin: .zero, size: MapShapes.size)

    var body: some View {
        Text(verbatim: text).font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(2).multilineTextAlignment(.center)
            .foregroundStyle(Color(Palette.ink))
            .frame(maxWidth: 260).fixedSize()
            .padding(.horizontal, 9).padding(.vertical, 4.5)
            .background(Color(Palette.status), in: .rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color(Palette.border)))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            .visualEffect { [point, bounds] content, geometry in
                let size = geometry.size
                return content.offset(
                    x: min(max(point.x - size.width / 2, bounds.minX), bounds.maxX - size.width),
                    y: point.y > size.height + 14 ? point.y - size.height - 12 : point.y + 16
                )
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Replaces the list when the alerts are not known: why, and what to do.
struct FailureView: View {
    let status: HomeStatus
    let go: (PanelPage) -> Void
    let actions: PanelActions
    @Environment(\.l10n) private var l10n

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: text).font(.system(size: 13)).foregroundStyle(Color(Palette.dim)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                switch reason {
                case .tokenRejected, .tokenMissing:
                    PanelButton(title: l10n("Change the token"), isMain: true, height: 30) { go(.token) }
                    PanelButton(title: l10n("Get a new one"), height: 30) { go(.token); actions.open(Links.token) }
                case .tokenLocked:
                    PanelButton(title: l10n("Try again"), isMain: true, height: 30, action: actions.refresh)
                    PanelButton(title: l10n("Change the token"), height: 30) { go(.token) }
                case .homeNotSet: PanelButton(title: l10n("Choose a region"), isMain: true, height: 30) { go(.region) }
                case .loading: EmptyView()
                default: PanelButton(title: l10n("Try now"), isMain: true, height: 30, action: actions.refresh)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 6, trailing: 16))
    }

    private var reason: HomeStatus.Reason { if case .unknown(let reason, _) = status { reason } else { .loading } }

    private var text: String {
        guard case .unknown(let reason, let last) = status else { return "" }
        switch reason {
        case .tokenRejected, .tokenMissing: return l10n("Targets on the map do not replace an alert. Follow sirens and official warnings.")
        case .tokenLocked: return l10n("macOS asks for the password of your Mac. Enter it and choose Always Allow. If there is no window, press Try again.")
        case .homeNotSet: return l10n("Choose an oblast, raion or hromada in the settings.")
        case .loading: return l10n("This usually takes a few seconds.")
        default: break
        }
        let at: Date? = switch last { case .alert(_, let at), .calm(let at): at; case .nothing: nil }
        return (at.map { l10n("Dashed lines show the alerts as of \(l10n.time($0)).") } ?? l10n("There is no complete data about the alerts yet.")) + " " + l10n("The app keeps trying to connect.")
    }
}
