// Draws the app icon from the boundaries of the map. Usage: swift scripts/make-icon.swift
import AppKit

let data = [UInt8](try Data(contentsOf: URL(filePath: "AlertsMap/Resources/map.bin")))
var position = 4
func u16() -> Int { defer { position += 2 }; return Int(data[position]) | Int(data[position + 1]) << 8 }
let width = CGFloat(u16()), height = CGFloat(u16())
position += 24
let land = CGMutablePath()
func skipLines() { for _ in 0..<u16() { position += u16() * 4 } }
for _ in 0..<u16() {
    position += 5
    for _ in 0..<2 { position += Int(data[position]) + 1 }
    skipLines()
}
for _ in 0..<u16() {
    land.addLines(between: (0..<u16()).map { _ in CGPoint(x: u16(), y: u16()) })
    land.closeSubpath()
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = CGFloat(size * scale)
        let context = CGContext(data: nil, width: Int(pixels), height: Int(pixels), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // The system grid: an 824 square in a 1024 canvas.
        let box = CGRect(x: 0, y: 0, width: pixels, height: pixels).insetBy(dx: pixels * 100 / 1024, dy: pixels * 100 / 1024)
        let shape = CGPath(roundedRect: box, cornerWidth: box.width * 0.225, cornerHeight: box.width * 0.225, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -pixels * 0.01), blur: pixels * 0.025, color: CGColor(gray: 0, alpha: 0.35))
        context.addPath(shape); context.setFillColor(CGColor(red: 0.12, green: 0.16, blue: 0.19, alpha: 1)); context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(shape); context.clip()
        let colors = [CGColor(srgbRed: 0.27, green: 0.36, blue: 0.42, alpha: 1), CGColor(srgbRed: 0.09, green: 0.13, blue: 0.16, alpha: 1)] as CFArray
        context.drawLinearGradient(CGGradient(colorsSpace: nil, colors: colors, locations: [0, 1])!, start: CGPoint(x: 0, y: box.maxY), end: CGPoint(x: 0, y: box.minY), options: [])
        let k = box.width * 0.8 / width
        context.translateBy(x: box.midX - width * k / 2, y: box.midY + height * k / 2)
        context.scaleBy(x: k, y: -k)
        context.addPath(land); context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fillPath(using: .winding)
        context.restoreGState()
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: URL(filePath: "AlertsMap/Assets.xcassets/AppIcon.appiconset/icon_\(size)@\(scale)x.png"))
    }
}
