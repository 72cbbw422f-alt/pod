import SwiftUI

/// Poddy Studio Edition — warm editorial surfaces, crisp graphite typography and coral actions.
enum PoddyTheme {
    static let canvas = Color(red: 0.992, green: 0.961, blue: 0.937)       // warm porcelain
    static let surface = Color(red: 1.000, green: 0.985, blue: 0.972)      // warm white
    static let elevatedSurface = Color.white
    static let subtleSurface = Color(red: 0.953, green: 0.910, blue: 0.875)
    static let ink = Color(red: 0.105, green: 0.115, blue: 0.130)         // graphite
    static let secondaryInk = Color(red: 0.405, green: 0.385, blue: 0.375)
    static let accent = Color(red: 0.980, green: 0.410, blue: 0.145)      // Poddy coral orange
    static let accentSoft = Color(red: 0.980, green: 0.410, blue: 0.145).opacity(0.13)
    static let turquoise = Color(red: 0.235, green: 0.650, blue: 0.680)
    static let turquoiseSoft = Color(red: 0.235, green: 0.650, blue: 0.680).opacity(0.12)
    static let separator = Color(red: 0.16, green: 0.18, blue: 0.19).opacity(0.10)

    // Dedicated dark studio palette for the immersive Now Playing experience.
    static let playerCanvas = Color(red: 0.075, green: 0.085, blue: 0.105)
    static let playerSurface = Color(red: 0.125, green: 0.145, blue: 0.175)
    static let playerInk = Color(red: 0.985, green: 0.985, blue: 0.980)
    static let playerSecondaryInk = Color(red: 0.730, green: 0.760, blue: 0.810)
    static let playerSeparator = Color.white.opacity(0.14)

    static func titleFont(_ size: CGFloat = 32) -> Font {
        .system(size: size, weight: .bold, design: .rounded)
    }

    static func sectionFont() -> Font {
        .system(size: 19, weight: .bold, design: .rounded)
    }
}

struct PoddyEmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(PoddyTheme.accent)
                .frame(width: 68, height: 68)
                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.bottom, 20)
            Text(title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .tracking(-0.45)
                .foregroundStyle(PoddyTheme.ink)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 16))
                .foregroundStyle(PoddyTheme.secondaryInk)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .frame(maxWidth: 330)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 13)
                        .background(PoddyTheme.accent, in: Capsule())
                }
                .padding(.top, 22)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
    }
}

extension View {
    /// A content-first layout helper. Use typography and dividers for hierarchy.
    func poddyCard() -> some View { self }
}
