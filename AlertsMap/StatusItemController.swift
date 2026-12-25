import AlertsCore
import AppKit
import BaseCore

/// The icon in the menu bar: a silhouette when calm, a colored pill during an alert.
final class StatusItemController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let shapes: MapShapes
    private var shown: BadgeContent?
    private var label = ""
    var onClick: (NSStatusBarButton) -> Void = { _ in }
    var makeMenu: () -> NSMenu = { NSMenu() }

    init(shapes: MapShapes) {
        self.shapes = shapes
        super.init()
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseUp])
        show(.unknown(nil, nil), label: "Alerts Map")
    }

    var button: NSStatusBarButton? { item.button }

    func show(_ badge: BadgeContent, label: String) {
        if label != self.label {
            self.label = label
            item.button?.setAccessibilityLabel(label)
            item.button?.toolTip = label
        }
        guard badge != shown else { return }
        shown = badge
        item.button?.image = BadgeImage.make(badge, land: shapes.land)
    }

    @objc private func clicked() {
        guard let button = item.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp { return openMenu() }
        guard event?.modifierFlags.contains(.control) == true else { return onClick(button) }
        Task {
            // The button does not report the release of a Control-click.
            while NSEvent.pressedMouseButtons != 0 { try? await Task.sleep(for: .milliseconds(10)) }
            openMenu()
        }
    }

    private func openMenu() {
        item.menu = makeMenu()
        item.button?.performClick(nil)
        item.menu = nil
    }
}

enum BadgeImage {
    static func make(_ badge: BadgeContent, land: CGPath) -> NSImage {
        switch badge {
        case .calm: silhouette(land, mark: nil)
        case .unknown(nil, _): silhouette(land, mark: "?")
        case .unknown(let level?, let threat): pill(level, threat ?? .unspecified, "?", isOutline: true)
        case .alert(let level, let threat, let text): pill(level, threat, text, isOutline: false)
        }
    }

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)

    /// A template: macOS gives it the color of the menu bar.
    private static func silhouette(_ land: CGPath, mark: String?) -> NSImage {
        let box = land.boundingBoxOfPath, scale = 20 / box.width
        let text = mark.map { NSAttributedString(string: $0, attributes: [.font: font]) }
        let size = NSSize(width: 20 + (text.map { $0.size().width + 3 } ?? 0), height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.translateBy(x: -box.minX * scale, y: (18 - box.height * scale) / 2 - box.minY * scale)
            context.scaleBy(x: scale, y: scale)
            context.addPath(land)
            context.setFillColor(.black)
            context.fillPath()
            context.addPath(land)
            context.setLineWidth(0.5 / scale)
            context.strokePath()
            context.restoreGState()
            text?.draw(at: NSPoint(x: 23, y: 1))
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func pill(_ level: AlertLevel, _ threat: AlertThreat, _ text: String, isOutline: Bool) -> NSImage {
        let glyph = NSImage(named: threat.icon)
        let width = NSAttributedString(string: text, attributes: [.font: font]).size().width
        return NSImage(size: NSSize(width: 7 + 14 + 4 + ceil(width) + 8, height: 20), flipped: false) { rect in
            let fill = level == .red ? Palette.redFill : Palette.amberFill
            // The outlined pill has no background, so its content follows the menu bar.
            let ink: NSColor = isOutline ? .labelColor : level == .red ? .white : Palette.onAmber
            if isOutline {
                let line = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), xRadius: 9.25, yRadius: 9.25)
                line.lineWidth = 1.5
                (level == .red ? Palette.redLine : Palette.amberLine).setStroke()
                line.stroke()
            } else {
                fill.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
            }
            glyph?.tinted(ink).draw(in: NSRect(x: 7, y: 3, width: 14, height: 14))
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink])
                .draw(at: NSPoint(x: 25, y: (20 - font.ascender + font.descender) / 2))
            return true
        }
    }
}
