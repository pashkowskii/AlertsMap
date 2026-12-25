import AppKit
import SwiftUI

/// The panel under the menu bar icon. Its content is built once, so opening costs almost nothing.
final class PanelController: NSObject, NSPopoverDelegate {
    /// The room a popover keeps for its arrow on every side of full-size content.
    static let arrowRoom: CGFloat = 13
    private let popover = NSPopover()
    private let state: PanelState
    private let content: NSHostingController<AnyView>
    private var clock: Task<Void, Never>?
    private var monitors: [Any] = []
    private weak var button: NSStatusBarButton?
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}
    /// Every second while the panel is open.
    var onTick: () -> Void = {}
    /// Returns true if the key was used.
    var onKey: (NSEvent) -> Bool = { _ in false }

    init(state: PanelState, view: some View) {
        self.state = state
        let resizer = Resizer()
        content = NSHostingController(rootView: AnyView(
            view.fixedSize().onGeometryChange(for: CGSize.self, of: \.size) { resizer.action($0) }
                .padding(Self.arrowRoom)
                .frame(maxHeight: .infinity, alignment: .top)
        ))
        content.sizingOptions = []
        super.init()
        // The panel decides itself when a click outside closes it: not while a token is being entered.
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.hasFullSizeContent = true
        popover.delegate = self
        popover.contentViewController = content
        resizer.action = { [weak self] size in self?.fit(size) }
        fit(NSSize(width: PanelView.width, height: 560))
        // Lays everything out now, not at the first click.
        content.view.layoutSubtreeIfNeeded()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(leave), name: NSApplication.didResignActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(leave), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    private final class Resizer { var action: (CGSize) -> Void = { _ in } }

    private func fit(_ size: CGSize) {
        let full = NSSize(width: size.width + 2 * Self.arrowRoom, height: size.height + 2 * Self.arrowRoom)
        guard popover.contentSize != full else { return }
        if !popover.isShown { content.view.setFrameSize(full) }
        popover.contentSize = full
    }

    var isShown: Bool { popover.isShown }

    func show(from button: NSStatusBarButton) {
        guard !popover.isShown else { return }
        self.button = button
        state.now = Date()
        if let screen = button.window?.screen { state.pageHeight = min(620, screen.visibleFrame.height - 44) }
        onOpen()
        // macOS often refuses the plain `activate()` here.
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        content.view.window?.makeKey()
        startClock()
        watchInput()
        // The button drops its highlight after a click, so turn it on one step later.
        DispatchQueue.main.async { button.highlight(true) }
    }

    func close() { if popover.isShown { popover.close() } }

    func popoverDidClose(_ notification: Notification) {
        clock?.cancel()
        clock = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        state.resetMap()
        button?.highlight(false)
        onClose()
    }

    /// Something else was clicked, another app came to the front, or the space changed.
    @objc private func leave() {
        if !state.page.staysOpen { close() }
    }

    private func watchInput() {
        let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                // The icon closes the panel itself.
                guard let self, self.button?.window?.frame.contains(NSEvent.mouseLocation) != true else { return }
                self.leave()
            }
        }
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.onKey(event) == true } ? nil : event
        }
        monitors = [clicks, keys].compactMap(\.self)
    }

    /// The only timer of the interface. It does not exist while the panel is closed.
    private func startClock() {
        clock?.cancel()
        clock = Task { [state, onTick] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(100))
                guard !Task.isCancelled else { return }
                state.now = Date()
                onTick()
            }
        }
    }
}
