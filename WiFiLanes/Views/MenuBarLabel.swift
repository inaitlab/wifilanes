import AppKit
import SwiftUI

/// Wi-Fi glyph + channel number. Menu-bar labels are drawn as templates (monochrome), so the
/// fair/poor tint is baked into a non-template image; the good state stays a template so it
/// follows the menu bar's normal appearance.
struct MenuBarLabel: View {
    var channel: Int?
    var health: Health?

    var body: some View {
        Image(nsImage: Self.render(channel: channel, health: health))
            .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard let channel else { return "WiFi Lanes, not connected" }
        return "WiFi Lanes, channel \(channel), \(health?.label ?? "")"
    }

    static func render(channel: Int?, health: Health?) -> NSImage {
        let tint: NSColor? = switch health {
        case .fair: .systemOrange
        case .poor: .systemRed
        default: nil
        }
        let color = tint ?? .black

        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        let symbol = NSImage(systemSymbolName: channel == nil ? "wifi.slash" : "wifi", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()

        let text = channel.map {
            NSAttributedString(string: "\($0)", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: color,
            ])
        }
        let spacing: CGFloat = text == nil ? 0 : 3
        let textSize = text?.size() ?? .zero
        let height: CGFloat = 18
        let size = NSSize(width: ceil(symbol.size.width + spacing + textSize.width), height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            symbol.draw(in: NSRect(x: 0, y: (height - symbol.size.height) / 2,
                                   width: symbol.size.width, height: symbol.size.height))
            text?.draw(at: NSPoint(x: symbol.size.width + spacing, y: (height - textSize.height) / 2))
            return true
        }
        image.isTemplate = tint == nil
        return image
    }
}
