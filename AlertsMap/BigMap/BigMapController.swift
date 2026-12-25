import AlertsCore
import AppKit
import BaseCore
import SwiftUI
import TargetsCore

/// The window of the large map. Everything in it exists only while it is open.
final class BigMapController: NSObject, NSWindowDelegate {
    private let alerts: AlertsModel
    private let setup: SetupModel
    private let time: TimeSource
    private var window: NSWindow?
    private(set) var model: BigMapModel?
    private var clock: Task<Void, Never>?
    private var keys: Any?
    private var snapshot: TargetsSnapshot?
    /// Esc returns to where the user was. If the map was opened straight into the full screen, there was no window before.
    private var closesWithEsc = false
    private var afterFullScreen: (() -> Void)?
    private var isOpening = false

    /// The large map can be seen, or no longer.
    var onVisible: () -> Void = {}
    var openPanel: (PanelPage) -> Void = { _ in }
    var refresh: () -> Void = {}

    init(alerts: AlertsModel, setup: SetupModel, time: TimeSource = .live) { (self.alerts, self.setup, self.time) = (alerts, setup, time) }

    var isOpen: Bool { window != nil }
    private(set) var isVisible = false { didSet { if isVisible != oldValue { visibilityChanged() } } }

    // MARK: Opening

    func open(_ start: MapStart = .country) {
        if window == nil { build(start) } else { show(start) }
        guard let window else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        if isOpening {
            isOpening = false
            // The first time and after a full screen the map fills the display.
            if UserDefaults.standard.object(forKey: "mapIsFullScreen") as? Bool ?? true { closesWithEsc = true; window.toggleFullScreen(nil) }
        }
    }

    func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    private func build(_ start: MapStart) {
        guard let url = Bundle.main.url(forResource: "detail", withExtension: "bin"), let data = try? Data(contentsOf: url, options: .alwaysMapped),
              let file = try? DetailFile(data: data, map: alerts.map) else { return }
        var camera = MapCamera(projection: alerts.map.geometry.projection)
        if case .place(let point) = start { (camera.metresPerPoint, camera.center) = (Self.placeScale, point) }
        let model = BigMapModel(alerts: alerts, setup: setup, file: file, camera: camera, time: time)
        if let snapshot { model.consume(snapshot) }
        let view = BigMapView(model: model, actions: BigMapActions(
            refresh: { [weak self] in self?.refresh() }, open: { NSWorkspace.shared.open($0) },
            openPanel: { [weak self] page in self?.leaveFullScreen { self?.openPanel(page) } }, toggleFullScreen: { [weak self] in self?.window?.toggleFullScreen(nil) }
        ))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 768), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = setup.preferences.l10n("Alerts Map")
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = NSSize(width: 900, height: 600)
        window.tabbingMode = .disallowed
        window.backgroundColor = Palette.abroad
        let content = NSHostingView(rootView: Content(map: view))
        content.sizingOptions = []
        window.contentView = content
        window.center()
        window.setFrameAutosaveName("Map")
        window.delegate = self
        (self.window, self.model, isOpening) = (window, model, true)
        model.setVisible(true)
        if case .targets(let ids) = start { model.choose(ids) }
        // Only keys of this window, and only while it is open.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in MainActor.assumeIsolated { self?.used(event) == true } ? nil : event }
        // The first menu of an app takes the system 0.1 s. The map must not wait for it.
        Task { [weak self] in
            await self?.model?.map.finishPainting()
            self?.updateMenu()
        }
    }

    /// Empty after closing: the system may keep a closed window for a long time, but not its map.
    private struct Content: View {
        var map: BigMapView?
        var body: some View { map }
    }

    private static let placeScale = 260.0

    private func show(_ start: MapStart) {
        switch start {
        case .country: break
        case .place(let point): model?.map.fly { ($0.metresPerPoint, $0.center) = (Self.placeScale, point); $0.move(byX: 0, y: 0) }
        case .targets(let ids): model?.choose(ids)
        }
    }

    // MARK: Data

    func consume(_ snapshot: TargetsSnapshot) {
        self.snapshot = snapshot
        model?.consume(snapshot)
    }

    func pulse() { model?.pulses += 1 }
    func homeMoved() { model?.homeMoved() }

    private func visibilityChanged() {
        clock?.cancel()
        clock = nil
        model?.setVisible(isVisible)
        if isVisible {
            clock = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(100))
                    guard !Task.isCancelled else { return }
                    self?.model?.tick()
                }
            }
        }
        onVisible()
    }

    // MARK: Window

    func windowDidChangeOcclusionState(_ notification: Notification) { isVisible = window?.occlusionState.contains(.visible) == true }

    func windowWillEnterFullScreen(_ notification: Notification) {
        model?.isFullScreen = true
        UserDefaults.standard.set(true, forKey: "mapIsFullScreen")
    }
    func windowWillExitFullScreen(_ notification: Notification) {
        closesWithEsc = false
        model?.isFullScreen = false
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        if let then = afterFullScreen { afterFullScreen = nil; then() } else if window != nil { UserDefaults.standard.set(false, forKey: "mapIsFullScreen") }
    }

    func windowWillClose(_ notification: Notification) {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        isVisible = false
        closesWithEsc = false
        window?.delegate = nil
        if let window, let model { Self.empty(window, model) }
        (window, model) = (nil, nil)
        updateMenu()
        NSApp.setActivationPolicy(.accessory)
    }

    /// After the window has left the display, so nobody sees an empty map. The pictures go while the window still has its layers:
    /// otherwise the window server keeps them.
    private static func empty(_ window: NSWindow, _ model: BigMapModel) {
        Task {
            try? await Task.sleep(for: .seconds(1))
            model.map.discard()
            CATransaction.flush()
            if let content = window.contentView as? NSHostingView<Content> {
                content.rootView = Content()
                content.layoutSubtreeIfNeeded()
            }
            window.contentView = nil
        }
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(4))
            DetailRenderer.returnFreeMemory()
        }
    }

    private func leaveFullScreen(then: @escaping () -> Void) {
        guard let window, window.styleMask.contains(.fullScreen) else { return then() }
        afterFullScreen = then
        window.toggleFullScreen(nil)
    }

    // MARK: Keys and menu

    /// One step back: the chosen target, then the full screen.
    private func used(_ event: NSEvent) -> Bool {
        guard event.window === window, event.keyCode == 53, let model else { return false }
        if !model.chosen.isEmpty { model.choose([]) } else if model.isFullScreen {
            if closesWithEsc { window?.close() } else { window?.toggleFullScreen(nil) }
        }
        return true
    }

    func updateMenu() { NSApp.mainMenu = isOpen ? menu(setup.preferences.l10n) : .forPanel(setup.preferences.l10n) }

    private func menu(_ l10n: L10n) -> NSMenu {
        func model(_ use: @escaping (BigMapModel) -> Void) -> () -> Void { { [weak self] in self?.model.map(use) } }
        func has(_ test: @escaping (BigMapModel) -> Bool) -> () -> Bool { { [weak self] in self?.model.map(test) ?? false } }
        let hideOthers = NSMenuItem(title: l10n("Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        return .bar([
            (l10n("Alerts Map"), [
                NSMenuItem(title: l10n("About Alerts Map"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""), .separator(),
                MenuAction.item(l10n("Settings…"), key: ",") { [weak self] in self?.leaveFullScreen { self?.openPanel(.settings) } }, .separator(),
                NSMenuItem(title: l10n("Hide Alerts Map"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"), hideOthers, .separator(),
                MenuAction.item(l10n("Quit Alerts Map"), key: "q") { [weak self] in self?.askToQuit() },
            ]),
            (l10n("Edit"), NSMenu.editItems(l10n)),
            (l10n("View"), [
                MenuAction.item(l10n("Whole country"), key: "0", isEnabled: has { !$0.isFarthest }, run: model { $0.showCountry() }),
                MenuAction.item(l10n("My region"), key: "1", isEnabled: has { $0.alerts.home != nil }, run: model { $0.showHome() }), .separator(),
                MenuAction.item(l10n("Zoom in"), key: "+", isEnabled: has { !$0.isClosest }, run: model { $0.zoom(in: true) }),
                MenuAction.item(l10n("Zoom out"), key: "-", isEnabled: has { !$0.isFarthest }, run: model { $0.zoom(in: false) }),
                MenuAction.item(l10n("Zoom to the target"), key: "\r", isEnabled: has { $0.canZoomToChosen }, run: model { $0.zoomToChosen() }), .separator(),
                MenuAction.item(l10n("Show or hide the targets"), key: "s", modifiers: [.command, .option], run: model { $0.isColumnOpen.toggle() }),
                MenuAction.item(l10n("Full screen"), key: "f", modifiers: [.command, .control]) { [weak self] in self?.window?.toggleFullScreen(nil) },
            ]),
            (l10n("Window"), [NSMenuItem(title: l10n("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"), NSMenu.closeItem(l10n)]),
        ])
    }

    /// Usually ⌘Q only means "close this window". Here it would also stop the warnings, so the app asks.
    private func askToQuit() {
        let l10n = setup.preferences.l10n
        guard let window else { return NSApp.terminate(nil) }
        let alert = NSAlert()
        alert.messageText = l10n("Quit Alerts Map?")
        alert.informativeText = l10n("After that the app will not warn you about alerts. You can close only the map.")
        alert.addButton(withTitle: l10n("Close the map"))
        alert.addButton(withTitle: l10n("Quit"))
        alert.addButton(withTitle: l10n("Cancel"))
        alert.beginSheetModal(for: window) { [weak window] answer in
            switch answer {
            case .alertFirstButtonReturn: window?.close()
            case .alertSecondButtonReturn: NSApp.terminate(nil)
            default: break
            }
        }
    }
}
