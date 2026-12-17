import SwiftUI

extension Color {
    /// Teal used for "recommended" across the popover, chart and option cards.
    static let recommended = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.18, green: 0.75, blue: 0.68, alpha: 1)
            : NSColor(srgbRed: 0.06, green: 0.46, blue: 0.43, alpha: 1)
    })
}

extension Health {
    var color: Color {
        switch self {
        case .good: .green
        case .fair: .orange
        case .poor: .red
        }
    }
}

/// Rounded card with an optional tint: tinted fill + matching hairline border.
struct CardStyle: ViewModifier {
    var tint: Color?

    func body(content: Content) -> some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.map { $0.opacity(0.09) } ?? .clear, in: .rect(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(tint.map { $0.opacity(0.35) } ?? Color(nsColor: .separatorColor))
            )
    }
}

extension View {
    func card(tint: Color? = nil) -> some View { modifier(CardStyle(tint: tint)) }
}
