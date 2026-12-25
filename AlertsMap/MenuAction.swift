import AppKit

/// A menu item keeps its target weakly, so the item itself also holds the action.
final class MenuAction: NSObject, NSMenuItemValidation {
    private let run: () -> Void
    private let isEnabled: () -> Bool
    private init(_ run: @escaping () -> Void, _ isEnabled: @escaping () -> Bool) { (self.run, self.isEnabled) = (run, isEnabled) }
    @objc private func fire() { run() }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { isEnabled() }

    static func item(
        _ title: String, symbol: String? = nil, key: String = "", modifiers: NSEvent.ModifierFlags = .command, isEnabled: @escaping () -> Bool = { true }, run: @escaping () -> Void
    ) -> NSMenuItem {
        let action = MenuAction(run, isEnabled), item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = action
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        item.representedObject = action
        return item
    }
}

extension NSMenu {
    /// The menu bar of the app from its submenus.
    static func bar(_ submenus: [(title: String, items: [NSMenuItem])]) -> NSMenu {
        let bar = NSMenu()
        for (title, items) in submenus {
            let item = NSMenuItem(), menu = NSMenu(title: title)
            menu.items = items
            item.submenu = menu
            bar.addItem(item)
        }
        return bar
    }

    static func editItems(_ l10n: L10n) -> [NSMenuItem] {
        [
            NSMenuItem(title: l10n("Undo"), action: Selector(("undo:")), keyEquivalent: "z"),
            NSMenuItem(title: l10n("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: l10n("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: l10n("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: l10n("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ]
    }

    static func closeItem(_ l10n: L10n) -> NSMenuItem { NSMenuItem(title: l10n("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w") }

    /// Without windows it is never visible, but without it ⌘V does not work in the token field.
    static func forPanel(_ l10n: L10n) -> NSMenu { bar([(l10n("Edit"), editItems(l10n)), (l10n("Window"), [closeItem(l10n)])]) }
}
