import AlertsCore
import BaseCore
import SwiftUI
import TargetsCore

struct BigMapActions {
    var refresh: () -> Void = {}
    var open: (URL) -> Void = { _ in }
    /// The token and the regions are pages of the panel.
    var openPanel: (PanelPage) -> Void = { _ in }
    var toggleFullScreen: () -> Void = {}
}

/// The map fills the window. My state and the targets are on the left, the controls on the right, the sources at the bottom.
struct BigMapView: View {
    let model: BigMapModel
    var actions = BigMapActions()

    var body: some View {
        GeometryReader { geometry in
            let top: CGFloat = model.isFullScreen ? 16 : 44
            ZStack(alignment: .topLeading) {
                MapLayer(model: model)
                HoverLabel(model: model, size: geometry.size)
                TargetsColumn(model: model, actions: actions)
                    .frame(width: BigMapModel.columnWidth)
                    .frame(maxHeight: geometry.size.height - top - 16, alignment: .top)
                    .padding(.leading, 16).padding(.top, top)
                TopControls(model: model, actions: actions)
                    .padding(.top, model.isFullScreen ? 16 : 12).padding(.trailing, 16)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                VStack(alignment: .trailing, spacing: 10) {
                    ZoomControls(model: model)
                    ScaleBar(model: model)
                }
                .padding(.trailing, 16).padding(.bottom, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                SourceNote(model: model, open: actions.open)
                    .padding(.leading, model.isColumnOpen ? BigMapModel.columnWidth + 32 : 16).padding(.trailing, 150).padding(.bottom, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .ignoresSafeArea()
        .environment(\.l10n, model.l10n)
        .environment(\.locale, model.l10n.locale)
    }
}

// MARK: The map

private struct MapLayer: View {
    let model: BigMapModel
    var body: some View { Host(map: model.map, scene: model.alerts.scene(), marks: model.scene, l10n: model.l10n, pulses: model.pulses) }

    private struct Host: NSViewRepresentable {
        let map: DetailMapView
        let scene: MapScene
        let marks: MarkScene
        let l10n: L10n
        let pulses: Int

        func makeNSView(context: Context) -> DetailMapView {
            context.coordinator.pulses = pulses
            return map
        }
        func updateNSView(_ view: DetailMapView, context: Context) {
            view.l10n = l10n
            view.scene = scene
            view.markScene = marks
            view.setAccessibilityLabel(l10n("Map"))
            if pulses != context.coordinator.pulses { context.coordinator.pulses = pulses; view.pulse() }
        }
        func makeCoordinator() -> Coordinator { Coordinator() }
        final class Coordinator { var pulses = 0 }
    }
}

private struct HoverLabel: View {
    let model: BigMapModel
    let size: CGSize
    var body: some View {
        if let hover = model.hover {
            let left = model.isColumnOpen ? BigMapModel.columnWidth + 24 : 8
            MapLabel(text: model.alerts.label(hover.region, now: model.now, l10n: model.l10n), point: hover.point, bounds: CGRect(x: left, y: 8, width: max(size.width - left - 8, 1), height: size.height - 16))
        }
    }
}

// MARK: Controls

/// The same surface as the cards. Glass would take the colour of the map below, and the words would be hard to read.
private struct ControlSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let isStrong = contrast == .increased
        content.background(Color(Palette.card), in: shape)
            .overlay(shape.strokeBorder(isStrong ? Color(Palette.ink).opacity(0.7) : Color(Palette.border), lineWidth: isStrong ? 2 : 1).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
    }
}

private struct ControlButton: View {
    let help: String
    var width: CGFloat = 36
    var height: CGFloat = 36
    let action: () -> Void
    let label: AnyView
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    init(_ help: String, width: CGFloat = 36, height: CGFloat = 36, action: @escaping () -> Void, @ViewBuilder label: () -> some View) {
        (self.help, self.width, self.height, self.action, self.label) = (help, width, height, action, AnyView(label()))
    }

    var body: some View {
        Button(action: action) {
            label.foregroundStyle(Color(Palette.ink)).opacity(isEnabled ? 1 : 0.4)
                .frame(minWidth: width, minHeight: height).background(isHovered && isEnabled ? Color(Palette.tile) : .clear).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }.help(help).accessibilityLabel(help)
    }
}

private struct TopControls: View {
    let model: BigMapModel
    let actions: BigMapActions

    var body: some View {
        let l10n = model.l10n
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    ControlButton(l10n("Whole country"), action: model.showCountry) {
                        Label(l10n("Whole country"), systemImage: "map").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14)
                    }
                    .disabled(model.isFarthest)
                    if model.alerts.home != nil {
                        Color(Palette.separator).frame(width: 1, height: 36)
                        ControlButton(l10n("My region"), action: model.showHome) {
                            HStack(spacing: 7) { HomeDot(size: 13); Text(l10n("My region")) }.font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14)
                        }
                    }
                }
                .clipShape(.capsule).modifier(ControlSurface(shape: Capsule()))
                ControlButton(model.isFullScreen ? l10n("Exit full screen") : l10n("Full screen"), action: actions.toggleFullScreen) {
                    Image(systemName: model.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").font(.system(size: 13, weight: .semibold))
                }
                .clipShape(.circle).modifier(ControlSurface(shape: Circle()))
            }
            .fixedSize()
            if let area = model.area { AreaCapsule(region: area, model: model) }
        }
    }
}

/// The state of the region in the middle of the map. The colour of an alert is pale close to a town, so words say it.
private struct AreaCapsule: View {
    let region: RegionID
    let model: BigMapModel

    var body: some View {
        let alerts = model.alerts, state = alerts.isConfirmed && !alerts.catalog[alerts.catalog.oblast(of: region)].isStanding ? alerts.report.snapshot?.state(of: region, alerts.catalog) : nil
        let ink: Color = switch state?.level { case .red: .white; case .yellow: Color(Palette.onAmber); default: Color(Palette.ink) }
        let fill: Color = switch state?.level { case .red: Color(Palette.redFill); case .yellow: Color(Palette.amberFill); default: Color(Palette.status) }
        let text = alerts.label(region, isShort: true, now: model.now, l10n: model.l10n)
        Button { model.show(region) } label: {
            HStack(spacing: 7) {
                if let state { Image(state.threat.icon).resizable().frame(width: 14, height: 14) }
                Text(verbatim: text).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1)
            }
            .foregroundStyle(ink).padding(.horizontal, 12).frame(height: 28).background(fill, in: .capsule)
            .overlay(Capsule().strokeBorder(Color(Palette.border), lineWidth: state == nil ? 1 : 0)).contentShape(.capsule)
        }
        .buttonStyle(.plain).shadow(color: .black.opacity(0.2), radius: 5, y: 2).help(model.l10n("Show the whole area"))
            .accessibilityLabel(alerts.label(region, isShort: true, isSpoken: true, now: model.now, l10n: model.l10n))
    }
}

private struct ZoomControls: View {
    let model: BigMapModel
    var body: some View {
        VStack(spacing: 0) {
            ControlButton(model.l10n("Zoom in")) { model.zoom(in: true) } label: { Image(systemName: "plus").font(.system(size: 14, weight: .semibold)) }.disabled(model.isClosest)
            Color(Palette.separator).frame(width: 36, height: 1)
            ControlButton(model.l10n("Zoom out")) { model.zoom(in: false) } label: { Image(systemName: "minus").font(.system(size: 14, weight: .semibold)) }.disabled(model.isFarthest)
        }
        .clipShape(.capsule).modifier(ControlSurface(shape: Capsule())).fixedSize()
    }
}

private struct ScaleBar: View {
    let model: BigMapModel
    var body: some View {
        VStack(spacing: 2) {
            Text(verbatim: model.l10n("\(model.scale.kilometres) km")).font(.system(size: 12, weight: .semibold)).monospacedDigit()
            Path { path in
                path.move(to: CGPoint(x: 1, y: 0)); path.addLine(to: CGPoint(x: 1, y: 5))
                path.addLine(to: CGPoint(x: model.scale.points - 1, y: 5)); path.addLine(to: CGPoint(x: model.scale.points - 1, y: 0))
            }
            .stroke(Color(Palette.ink), lineWidth: 1.5).frame(width: model.scale.points, height: 6)
        }
        .foregroundStyle(Color(Palette.ink))
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(Color(Palette.labelEdge).opacity(0.75), in: .rect(cornerRadius: 6))
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// It is never hidden: people must not trust the marks more than the siren, and the sources have to be named.
private struct SourceNote: View {
    let model: BigMapModel
    let open: (URL) -> Void

    var body: some View {
        let l10n = model.l10n
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { warning; links; age }.padding(.horizontal, 14).frame(height: 28).fixedSize()
            VStack(alignment: .leading, spacing: 3) { warning; HStack(spacing: 14) { links }; age }.padding(.horizontal, 14).padding(.vertical, 8).fixedSize()
        }
        .font(.system(size: 12))
        .background(Color(Palette.card), in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(Palette.border)))
        .accessibilityElement(children: .contain).accessibilityLabel(l10n("Sources"))
    }

    private var warning: some View { Text(verbatim: model.l10n("Approximate. Rely on official signals")).fontWeight(.semibold).foregroundStyle(Color(Palette.ink)) }
    @ViewBuilder private var links: some View {
        if model.setup.preferences.showsTargets { LinkButton(title: model.l10n("Data: NEPTUN")) { open(Links.neptun) } }
        LinkButton(title: model.l10n("Alerts: alerts.in.ua")) { open(Links.alerts) }
        LinkButton(title: "© OpenStreetMap") { open(Links.openStreetMap) }
    }
    private var age: some View {
        let report = model.alerts.report, l10n = model.l10n
        let text = report.confirmedWall.map { model.alerts.isConfirmed ? l10n("Updated \(l10n.ago(model.now.timeIntervalSince($0)))") : l10n("Data from \(l10n.time($0))") } ?? l10n("Alerts are not loaded yet")
        return Text(verbatim: text).monospacedDigit().foregroundStyle(Color(Palette.dim))
    }
}
