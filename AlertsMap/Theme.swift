import AlertsCore
import AppKit
import SwiftUI

/// Red and amber belong to alerts only, blue means "my region" and actions.
enum Palette {
    static let ink = dynamic(0x172026, 0xF3F6F7)
    static let dim = dynamic(0x53616A, 0xAAB6BC, contrast: (0x2E3A42, 0xD5DCE0))
    static let card = dynamic(0xF8FBFB, 0x1A2328)
    static let status = dynamic(0xFFFFFF, 0x2A363D)
    static let land = dynamic(0xDFE6E9, 0x33424B)
    static let coast = dynamic(0x7F8E96, 0x73868F)
    static let hatch = dynamic(0xA3B1B8, 0x5D707A)
    static let redMap = dynamic(0xC4231C, 0xFF453A)
    static let amberMap = dynamic(0xF0B400, 0xFFC247)
    static let amberEdge = dynamic(0x7A4B00, 0x1A2328)
    static let redLine = dynamic(0xC4231C, 0xFF453A)
    static let amberLine = dynamic(0xA86B00, 0xFFC247)
    static let link = dynamic(0x0A5BC4, 0x6CB8FF)
    static let okText = dynamic(0x17722F, 0x30D158)

    static let redFill = fixed(0xC4231C)
    static let amberFill = fixed(0xFFC247)
    static let bannerUnknown = fixed(0x2A363D)
    static let onAmber = fixed(0x1F1400)
    static let home = fixed(0x0A6CFF)
    static let action = fixed(0x0A6CDB)
    static let ok = fixed(0x30D158)
    static let onOK = fixed(0x0B2413)
    static let markerInk = fixed(0x12191E)
    static let markerPaper = fixed(0xFFFFFF)
    static let markerCalm = fixed(0x56666F)
    static let insideLine = fixed(0x1A2328, 0.6)

    static let oblastLine = dynamic(0x172026, 0xFFFFFF, alpha: (0.25, 0.23), strongAlpha: (0.5, 0.46))
    static let raionLine = dynamic(0x172026, 0xFFFFFF, alpha: (0.08, 0.07), strongAlpha: (0.16, 0.14))
    static let tile = dynamic(0x172026, 0xFFFFFF, alpha: (0.05, 0.08))
    static let landShadow = dynamic(0x000000, 0x000000, alpha: (0.13, 0.40))
    static let group = dynamic(0xEDF0F0, 0x2C3539)
    static let groupHover = dynamic(0xE1E5E6, 0x374044)
    static let well = dynamic(0xFFFFFF, 0x12191E)
    static let wellLine = dynamic(0x172026, 0xFFFFFF, alpha: (0.20, 0.16), strongAlpha: (0.45, 0.4))
    static let separator = dynamic(0x172026, 0xFFFFFF, alpha: (0.10, 0.09), strongAlpha: (0.3, 0.25))
    // The large map.
    static let ground = dynamic(0xF1F4F3, 0x26333A)
    static let abroad = dynamic(0xE3E8E9, 0x1A2328)
    static let abroadLine = dynamic(0xB9C4C9, 0x33424B)
    static let water = dynamic(0xB4D0DF, 0x16323F)
    static let forest = dynamic(0xDCE8DC, 0x263C37)
    static let urban = dynamic(0xDADFE1, 0x3A4A53)
    static let mainRoad = dynamic(0xF6D9A0, 0x8A7550)
    static let mainRoadEdge = dynamic(0xC9A561, 0x1E282E)
    static let road = dynamic(0xFFFFFF, 0x5B6C76)
    static let roadEdge = dynamic(0xB7C2C7, 0x1E282E)
    static let smallRoad = dynamic(0xCBD4D7, 0x3F4E57)
    static let railway = dynamic(0x9AA7AD, 0x6B7B84)
    static let detailOblast = dynamic(0x4E5D66, 0xC5D0D5, alpha: (0.75, 0.6), strongAlpha: (1, 0.9))
    static let detailRaion = dynamic(0x4E5D66, 0xC5D0D5, alpha: (0.32, 0.24), strongAlpha: (0.6, 0.5))
    static let labelEdge = dynamic(0xF8FBFB, 0x141B1F, alpha: (0.94, 0.9), strongAlpha: (1, 1))
    static let labelSmall = dynamic(0x3E4C55, 0xC3CDD2, contrast: (0x172026, 0xF3F6F7))
    static let labelFar = dynamic(0x4F5E67, 0x9FACB3, contrast: (0x172026, 0xF3F6F7))

    static let halo = dynamic(0x172026, 0xFFFFFF, alpha: (0.09, 0.12))
    static let haloLine = dynamic(0x172026, 0xFFFFFF, alpha: (0.45, 0.50))
    static let border = dynamic(0x172026, 0xFFFFFF, alpha: (0.15, 0.19))

    nonisolated private static func fixed(_ hex: Int, _ alpha: Double = 1) -> NSColor {
        NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
    }

    /// The first of each pair is for the light appearance. `contrast` and `strongAlpha` are for "Increase Contrast".
    nonisolated private static func dynamic(
        _ light: Int, _ dark: Int, alpha: (Double, Double) = (1, 1), contrast: (Int, Int)? = nil, strongAlpha: (Double, Double)? = nil
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            let isStrong = match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
            let colors = isStrong ? contrast ?? (light, dark) : (light, dark)
            let alphas = isStrong ? strongAlpha ?? alpha : alpha
            return fixed(isDark ? colors.1 : colors.0, isDark ? alphas.1 : alphas.0)
        }
    }
}

extension Color {
    init(_ color: NSColor) { self.init(nsColor: color) }
}

extension AlertThreat {
    var icon: String {
        switch self {
        case .drones: "strike-drone"
        case .missiles: "missile"
        case .ballistic: "ballistic"
        case .guidedBombs: "guided-bomb"
        case .aircraft, .mig31k: "aircraft"
        case .airDefence: "air-defence"
        case .artillery: "artillery"
        case .urbanFighting: "urban-fighting"
        case .chemical: "chemical"
        case .nuclear: "nuclear"
        case .unspecified: "alert-unspecified"
        }
    }
}

extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}
