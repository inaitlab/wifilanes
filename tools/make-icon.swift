// Renders the app icon into WiFiLanes/Assets.xcassets/AppIcon.appiconset.
// Usage: swift tools/make-icon.swift
import AppKit

let out = URL(fileURLWithPath: "WiFiLanes/Assets.xcassets/AppIcon.appiconset")

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS icon grid: 824/1024 body with ~185/1024 corner radius.
    let inset = s * 100 / 1024
    let body = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: body, xRadius: s * 185 / 1024, yRadius: s * 185 / 1024)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = s * 12 / 1024
    shadow.shadowOffset = NSSize(width: 0, height: -s * 6 / 1024)
    shadow.set()
    NSColor.white.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [NSColor(srgbRed: 0.05, green: 0.46, blue: 0.43, alpha: 1),
                        NSColor(srgbRed: 0.15, green: 0.39, blue: 0.92, alpha: 1)])!
        .draw(in: shape, angle: 90)

    // Spectrum bars along the bottom, like the advisor chart.
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    let bars: [(x: CGFloat, w: CGFloat, h: CGFloat, a: CGFloat)] = [
        (0.18, 0.16, 0.20, 0.30), (0.36, 0.08, 0.13, 0.30), (0.46, 0.20, 0.26, 0.45), (0.70, 0.12, 0.10, 0.30),
    ]
    for b in bars {
        let r = NSRect(x: body.minX + body.width * b.x, y: body.minY, width: body.width * b.w, height: body.height * b.h)
        NSColor.white.withAlphaComponent(b.a).setFill()
        NSBezierPath(roundedRect: r, xRadius: s * 0.02, yRadius: s * 0.02).fill()
    }
    NSGraphicsContext.restoreGraphicsState()

    // Wi-Fi glyph.
    let config = NSImage.SymbolConfiguration(pointSize: s * 0.40, weight: .bold)
        .applying(.init(paletteColors: [.white]))
    if let wifi = NSImage(systemSymbolName: "wifi", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        let size = wifi.size
        wifi.draw(in: NSRect(x: (s - size.width) / 2, y: body.minY + body.height * 0.40,
                             width: size.width, height: size.height))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try! render(points * scale).write(to: out.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: out.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) icon images")
