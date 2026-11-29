import SwiftUI

enum PoddyTheme {
    static let accent = Color(red: 1.00, green: 0.39, blue: 0.12)
    static let ink = Color(red: 0.12, green: 0.13, blue: 0.15)
    static let secondaryInk = Color(red: 0.48, green: 0.49, blue: 0.51)
    static let canvas = Color(red: 0.98, green: 0.975, blue: 0.96)
    static let surface = Color.white
    static let separator = Color(red: 0.91, green: 0.90, blue: 0.88)
}

extension View {
    func poddyCard() -> some View {
        self
            .background(PoddyTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
