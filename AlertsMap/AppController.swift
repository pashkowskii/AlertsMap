import AlertsCore
import AppKit
import BaseCore
import Network
import TargetsCore

/// Puts the parts together. There is no logic here.
final class AppController {
    private let preferences = Preferences()
    private let tokens = TokenStore()
    private let model: AlertsModel
    private let targets: TargetsModel
    private let shapes: MapShapes
    private let state = PanelState()
    private let poller: AlertsPoller
    private let neptun: TargetsClient
    private let notifier: Notifier
    private let setup: SetupModel
    private let statusItem: StatusItemController
    private let panel: PanelController
    private let bigMap: BigMapController
    private let banner = BannerController()
    private var bannerWatch = BannerWatch()
    private let power = SystemPower()
    private let network = NWPathMonitor()
    private var knownPath: NWPath?
    private var leftTokenAt: Date?
    /// The page that made room for a question of macOS.
    private var asideFrom: PanelPage?
    private var isReadingToken = false
    /// Without it macOS slows down the requests of an app that has no windows.
    private let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Checks for air raid alerts")

    init() {
        let map = Self.loadMap(), home = preferences.homeKey.flatMap { map.catalog.region(forKey: $0)?.id }
        shapes = MapShapes(map: map)
        model = AlertsModel(map: map, home: home)
        targets = TargetsModel(map: map, grouping: .init(unitsPerPoint: shapes.unitsPerPoint))
        poller = AlertsPoller(client: AlertsClient(transport: URLSessionTransport(timeout: .seconds(8), maxBodyBytes: 4 << 20)), catalog: map.catalog)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        neptun = Neptun.client(catalog: map.catalog, userAgent: "AlertsMap/\(version)")
        notifier = Notifier(preferences: preferences)
        setup = SetupModel(preferences: preferences, map: map, notifier: notifier, store: tokens, home: home, hasToken: preferences.isSetUp)
        statusItem = StatusItemController(shapes: shapes)
        bigMap = BigMapController(alerts: model, setup: setup)
        let closer = Closer()
        let actions = PanelActions(refresh: { closer.refresh() }, close: { closer.action() }, open: { NSWorkspace.shared.open($0) }, openMap: { [bigMap] start in
            closer.action()
            bigMap.open(start)
        })
        panel = PanelController(state: state, view: PanelView(
            model: model, targets: targets, setup: setup, shapes: shapes, state: state,
            menuIcon: BadgeImage.make(.unknown(nil, nil), land: shapes.land), actions: actions
        ))
        closer.action = { [panel] in panel.close() }
        closer.refresh = { [weak self] in self?.refresh() }
    }

    private final class Closer { var action: () -> Void = {}, refresh: () -> Void = {} }

    /// The map is a part of the app. Without it nothing can be shown honestly.
    static func loadMap() -> MapFile {
        guard let url = Bundle.main.url(forResource: "map", withExtension: "bin"), let data = try? Data(contentsOf: url),
              let map = try? MapFile(data: data) else { fatalError("map.bin is damaged. Install the app again.") }
        return map
    }

    func start() {
        connectInterface()
        connectSetup()
        watchSystem()
        placeHome()
        power.setStaysAwake(preferences.staysAwake)
        Task { [setup] in await setup.refresh() }
        model.evaluate()
        bigMap.updateMenu()

        Task { [poller, model] in for await report in poller.reports { model.consume(report) } }
        Task { [neptun, targets, bigMap] in for await snapshot in neptun.snapshots { targets.consume(snapshot); bigMap.consume(snapshot) } }
        readToken()
        if preferences.isSetUp { state.go(.map) } else { openFirstTime() }
    }

    /// In the background: macOS may ask for the password of the Mac, and the icon must not wait for the answer.
    private func readToken() {
        guard !isReadingToken else { return }
        isReadingToken = true
        Task { [weak self, poller, tokens] in
            // While the window of macOS is open, the app says why it knows nothing.
            let notice = Task { if (try? await Task.sleep(for: .seconds(3))) != nil { await poller.start(.locked) } }
            let reading = await Task.detached { tokens.load() }.value
            notice.cancel()
            await notice.value
            self?.isReadingToken = false
            // A token that was typed meanwhile is already in use.
            guard self?.setup.token != .valid else { return }
            await poller.start(reading)
        }
    }

    /// The user asks for an answer now.
    private func refresh() {
        if model.report.problem == .tokenLocked { return readToken() }
        Task { [poller, neptun] in
            await poller.refresh(.userRequest)
            await neptun.retryNow(dropsConnection: false)
        }
    }

    /// The icon needs a moment to get its place in the menu bar.
    private func openFirstTime() {
        state.go(.setup)
        Task {
            for _ in 0..<40 {
                if let window = statusItem.button?.window, window.isVisible, window.frame.minY > 0 { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            open()
        }
    }

    /// Without a page the panel decides: the unfinished first run, an alert, a token half typed, else the map.
    func open(_ page: PanelPage? = nil) {
        guard let button = statusItem.button else { return }
        state.go(!preferences.isSetUp ? .setup : page ?? startPage)
        panel.show(from: button)
    }

    /// The large map if it is open, else the panel.
    func showMap() { if bigMap.isOpen { bigMap.bringForward() } else { open(.map) } }

    private var startPage: PanelPage {
        if case .alert = model.status { return .map }
        if let leftTokenAt, !setup.draft.isEmpty, Date().timeIntervalSince(leftTokenAt) < 600 { return .token }
        return .map
    }

    private func connectInterface() {
        statusItem.onClick = { [weak self] _ in
            guard let self else { return }
            if panel.isShown { panel.close() } else { open() }
        }
        statusItem.makeMenu = { [weak self] in self?.menu() ?? NSMenu() }
        notifier.onOpen = { [weak self] in self?.showMap() }
        bigMap.onVisible = { [weak self] in self?.wantTargets() }
        bigMap.openPanel = { [weak self] in self?.open($0) }
        bigMap.refresh = { [weak self] in self?.refresh() }
        model.onChange = { [weak self] status, events in self?.changed(status, events) }
        state.onPage = { [weak self] page in
            guard let self else { return }
            targets.isVisible = panel.isShown && page == .map
            if page != .region, page != .setup { setup.clearSearch(); setup.forgetLocation() }
        }
        panel.onKey = { [weak self] in self?.used($0) ?? false }
        panel.onTick = { [targets] in targets.tick() }
        panel.onOpen = { [weak self] in
            guard let self else { return }
            model.evaluate()
            targets.isVisible = state.page == .map
            wantTargets()
            Task { [poller, setup] in await poller.refresh(.panelOpened); await setup.refresh() }
        }
        panel.onClose = { [weak self] in
            guard let self else { return }
            leftTokenAt = state.page == .token ? Date() : nil
            setup.player.stop()
            targets.isVisible = false
            wantTargets()
            // The next opening starts at the map without any work.
            state.go(preferences.isSetUp ? .map : .setup)
        }
    }

    /// Esc, ⌘W and «⌘,» in one place.
    private func used(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
        // By the key, not by the letter: with the Ukrainian layout the letters differ.
        switch event.keyCode {
        case 13 where command: panel.close()
        case 43 where command:
            guard state.page == .map else { return false }
            state.go(.settings)
        case 3 where event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .control]:
            guard preferences.isSetUp else { return false }
            panel.close()
            bigMap.open()
        case 53:
            if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
            if state.page == .map {
                if state.isMarkPinned { state.unpin() } else { panel.close() }
            } else if !setup.query.isEmpty {
                setup.clearSearch()
            } else if let parent = state.page.parent {
                state.go(parent)
            }
        default: return false
        }
        return true
    }

    private func connectSetup() {
        setup.askServer = { [poller] in await poller.adopt($0) }
        setup.onHome = { [weak self] home in
            self?.model.setHome(home)
            self?.placeHome()
            self?.bigMap.homeMoved()
        }
        setup.onTargets = { [weak self] in self?.wantTargets() }
        setup.onLanguage = { [weak self] in
            guard let self else { return }
            bigMap.updateMenu()
            changed(model.status, [])
        }
        setup.onStaysAwake = { [power, preferences] in power.setStaysAwake(preferences.staysAwake) }
        setup.checkWarning = { [weak self] in
            guard let self else { return }
            notifier.announce(.check(preferences.l10n))
            // A real alert stays where it is.
            if preferences.showsBanner, bannerWatch.current == nil { banner.show(.check(preferences.l10n), l10n: preferences.l10n) }
        }
        banner.onDismiss = { [weak self] in self?.dismissBanner() }
        banner.onMap = { [weak self] in
            self?.dismissBanner()
            self?.showMap()
        }
        setup.onFinish = { [weak self] in
            self?.state.go(.map)
            self?.wantTargets()
        }
        setup.stepAside = { [weak self] isAsking in
            guard let self else { return }
            if isAsking { asideFrom = state.page; panel.close() } else if let page = asideFrom { asideFrom = nil; if !panel.isShown { open(page) } }
        }
    }

    private func watchSystem() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.fellAsleep()
                Task { await self?.neptun.stop() }
            }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.wokeUp()
                self?.reconnect()
            }
        }
        network.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let old = self.knownPath
                self.knownPath = path
                guard let old, path.status == .satisfied, old.status != .satisfied || old.availableInterfaces != path.availableInterfaces else { return }
                self.reconnect()
            }
        }
        network.start(queue: .main)
    }

    private func reconnect() {
        model.evaluate()
        // The network needs a moment before macOS can find the place.
        Task { [setup] in
            try? await Task.sleep(for: .seconds(20))
            await setup.checkTravel()
        }
        Task { [poller, neptun, isVisible = panel.isShown || bigMap.isVisible] in
            await poller.refresh(.wake)
            if isVisible { await neptun.retryNow(dropsConnection: true) }
        }
    }

    /// The targets are loaded only while somebody looks at them.
    private func wantTargets() {
        Task { [neptun, isOn = preferences.loadsTargets, isSeen = panel.isShown || bigMap.isVisible] in
            await neptun.setWanted(isOn && isSeen)
            if !isOn { await neptun.stop() }
        }
    }

    /// The marks keep away from the mark of my region.
    private func placeHome() {
        targets.home = model.home.flatMap { AlertAreas.isOutlined(model.catalog[$0]) ? nil : model.map.geometry.center(of: $0) }
    }

    private func changed(_ status: HomeStatus, _ events: [HomeEvent]) {
        let now = model.now, l10n = preferences.l10n, content = StatusContent(status, home: model.home, catalog: model.catalog, now: now, l10n: l10n)
        setup.tokenChanged(model.report)
        statusItem.show(BadgeContent(status, now: now, l10n: l10n), label: preferences.isSetUp || setup.isReady
            ? l10n("Alerts Map. \(content.spoken)") : l10n("Alerts Map. The setup is not finished, no alerts arrive"))
        for event in events {
            notifier.announce(Announcement(event, catalog: model.catalog, now: now, l10n: l10n))
            switch event {
            case .redStarted, .yellowStarted, .raisedToRed:
                state.pulses += 1
                bigMap.pulse()
            default: break
            }
        }
        showBanner(status, events)
        if model.report.problem == nil, events.isEmpty, model.isConfirmed { notifier.withdraw("feed") }
    }

    private func showBanner(_ status: HomeStatus, _ events: [HomeEvent]) {
        let content = bannerWatch.consume(status, events)
        if events.contains(where: \.isRed), preferences.wakesDisplay { power.wakeDisplay() }
        if let content, preferences.showsBanner {
            banner.show(BannerContent(content, now: model.now, l10n: preferences.l10n), l10n: preferences.l10n)
        } else if !banner.isCheck {
            banner.hide()
        }
    }

    private func dismissBanner() {
        if !banner.isCheck { bannerWatch.dismiss() }
        banner.hide()
    }

    private func menu() -> NSMenu {
        let menu = NSMenu(), l10n = preferences.l10n
        // A menu and the panel cannot be open together, so the panel waits for the menu to close.
        func later(_ page: PanelPage) -> () -> Void { { [weak self] in DispatchQueue.main.async { self?.panel.close(); self?.open(page) } } }
        if preferences.isSetUp {
            menu.addItem(MenuAction.item(l10n("Large map"), symbol: "map") { [weak self] in DispatchQueue.main.async { self?.panel.close(); self?.bigMap.open() } })
            menu.addItem(MenuAction.item(l10n("Update now"), symbol: "arrow.clockwise", key: "r") { [weak self] in self?.refresh() })
            menu.addItem(MenuAction.item(l10n("Settings…"), symbol: "gearshape", key: ",", run: later(.settings)))
        } else {
            menu.addItem(MenuAction.item(l10n("Continue the setup"), symbol: "gearshape", run: later(.setup)))
        }
        menu.addItem(.separator())
        menu.addItem(MenuAction.item(l10n("Quit Alerts Map"), key: "q") { NSApp.terminate(nil) })
        return menu
    }
}
