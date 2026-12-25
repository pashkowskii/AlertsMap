import AppKit
import SwiftUI

/// Puts the banner at the top of every screen, above apps in full screen. The windows exist only while it is shown.
/// It never takes the keyboard: whoever is typing keeps typing.
final class BannerController {
    private var panels: [NSPanel] = []
    private var content: BannerContent?
    private var l10n = L10n(.system)
    private var screens: NSObjectProtocol?
    var onMap: () -> Void = {}
    var onDismiss: () -> Void = {}
    var isCheck: Bool { content?.isCheck == true }

    func show(_ new: BannerContent, l10n: L10n) {
        guard new != content || l10n != self.l10n || panels.isEmpty else { return }
        let isNew = new.title != content?.title
        (content, self.l10n) = (new, l10n)
        build(isAnimated: panels.isEmpty)
        if screens == nil {
            screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.build(isAnimated: false) }
            }
        }
        if isNew {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: new.spoken, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
    }

    func hide() {
        guard content != nil else { return }
        content = nil
        screens.map(NotificationCenter.default.removeObserver)
        screens = nil
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }

    private func build(isAnimated: Bool) {
        guard let content else { return }
        let old = panels
        panels = NSScreen.screens.map { screen in
            let view = FirstClickView(rootView: BannerView(content: content, l10n: l10n, openMap: { [weak self] in self?.onMap() }, dismiss: { [weak self] in self?.onDismiss() }))
            let panel = Self.panel(on: screen)
            panel.contentView = view
            panel.alphaValue = isAnimated ? 0 : 1
            panel.orderFrontRegardless()
            if isAnimated { panel.animator().alphaValue = 1 }
            return panel
        }
        old.forEach { $0.orderOut(nil) }
    }

    private static func panel(on screen: NSScreen) -> NSPanel {
        let size = BannerView.size, full = screen.frame
        // Below the menu bar and the camera, also when the menu bar is hidden.
        let top = max(full.maxY - screen.visibleFrame.maxY, screen.safeAreaInsets.top, 24) + 10
        let panel = NSPanel(
            contentRect: NSRect(x: full.midX - size.width / 2, y: full.maxY - top - size.height, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }

    /// The first click already presses the button, whatever app is active.
    private final class FirstClickView: NSHostingView<BannerView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}
