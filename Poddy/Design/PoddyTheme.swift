import SwiftUI

enum PoddyTheme {
    // Poddy's visual language: warm paper, graphite, and a confident orange.
    static let accent = Color(red: 0.96, green: 0.31, blue: 0.10)
    static let accentSoft = Color(red: 1.00, green: 0.94, blue: 0.90)
    static let ink = Color(red: 0.10, green: 0.11, blue: 0.13)
    static let secondaryInk = Color(red: 0.43, green: 0.45, blue: 0.48)
    static let canvas = Color(red: 0.975, green: 0.973, blue: 0.963)
    static let surface = Color.white
    static let separator = Color(red: 0.90, green: 0.90, blue: 0.88)
    static let subtleSurface = Color(red: 0.95, green: 0.95, blue: 0.93)

    static func titleFont(_ size: CGFloat = 32) -> Font {
        .system(size: size, weight: .bold, design: .rounded)
    }

    static func sectionFont() -> Font {
        .system(size: 19, weight: .bold, design: .rounded)
    }
}

extension View {
    func poddyCard() -> some View {
        self
            .background(PoddyTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(PoddyTheme.separator.opacity(0.55), lineWidth: 0.7)
            }
    }
}
