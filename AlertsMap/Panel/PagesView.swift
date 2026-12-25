import AlertsCore
import BaseCore
import SwiftUI

/// Every page except the map: the state of my region above, the page below.
struct PagesView: View {
    let model: AlertsModel
    let setup: SetupModel
    let state: PanelState
    let menuIcon: NSImage
    let actions: PanelActions
    @Environment(\.l10n) private var l10n
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        let strip = StripContent(model.status, home: model.home, catalog: model.catalog, now: state.now, l10n: l10n)
        VStack(spacing: 8) {
            if state.page != .setup {
                StatusStrip(content: strip, action: { state.go(.map) })
            } else if setup.isReady {
                StatusStrip(content: strip, action: {}, hide: actions.close, setup: setup)
            } else {
                SetupHeader(model: setup, hide: actions.close)
            }
            ZStack(alignment: .top) {
                page.id(state.page)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: isStill ? 0 : state.isForward ? 24 : -24)), removal: .opacity))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(Palette.card), in: .rect(cornerRadius: 18)).clipShape(.rect(cornerRadius: 18))
        }
        .padding(10)
        .task { await setup.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await setup.refresh() } }
        .onChange(of: state.page) { AccessibilityNotification.ScreenChanged().post() }
    }

    @ViewBuilder private var page: some View {
        switch state.page {
        case .map: EmptyView()
        case .setup: SetupPage(model: setup, menuIcon: menuIcon, open: actions.open)
        case .settings: titled(l10n("Settings")) { scrolled(SettingsPage(model: setup, go: state.go, open: actions.open)) }
        case .sound: titled(l10n("Warnings")) { scrolled(SoundPage(model: setup)) }
        case .token: titled(l10n("alerts.in.ua token")) { scrolled(TokenPage(model: setup, open: actions.open)) }
        case .region:
            titled(l10n("My region")) {
                let pick = { (region: RegionID) in setup.choose(region); state.go(.settings) }
                LocationCard(model: setup, onPick: pick).padding(.bottom, 10)
                RegionSearch(model: setup, onPick: pick)
                Color(Palette.separator).frame(height: 1)
                PageRow(title: l10n("Suggest a change when I travel"), detail: l10n("The region never changes without your consent")) {
                    SwitchView(label: l10n("Suggest a change when I travel"), isOn: setup.preferences.suggestsTravel, set: setup.setSuggestsTravel)
                }
                .padding(.horizontal, 8)
            }
        }
    }

    private func titled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            PageHeader(title: title) { state.go(state.page.parent ?? .map) }
            content()
        }
    }

    private func scrolled(_ content: some View) -> some View { ScrollView { content }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never) }
}
