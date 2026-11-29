import SwiftUI

enum PoddyTheme {
    // Poddy: soft graphite, vivid red and Regnvakt-inspired cyan.
    static let accent = Color(red: 0.91, green: 0.25, blue: 0.28)
    static let accentSoft = Color(red: 0.91, green: 0.25, blue: 0.28).opacity(0.16)
    static let turquoise = Color(red: 0.26, green: 0.76, blue: 0.83)
    static let turquoiseSoft = Color(red: 0.26, green: 0.76, blue: 0.83).opacity(0.15)
    static let ink = Color(red: 0.95, green: 0.96, blue: 0.97)
    static let secondaryInk = Color(red: 0.66, green: 0.69, blue: 0.73)
    static let canvas = Color(red: 0.105, green: 0.115, blue: 0.135)
    static let surface = Color(red: 0.16, green: 0.175, blue: 0.20)
    static let elevatedSurface = Color(red: 0.205, green: 0.22, blue: 0.25)
    static let separator = Color.white.opacity(0.09)
    static let subtleSurface = Color(red: 0.135, green: 0.15, blue: 0.17)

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
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(PoddyTheme.turquoise)
                .frame(width: 76, height: 76)
                .background(PoddyTheme.turquoiseSoft, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(.bottom, 22)

            Text(title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .tracking(-0.45)
                .foregroundStyle(PoddyTheme.ink)
                .multilineTextAlignment(.center)

            Text(message)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(PoddyTheme.secondaryInk)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 9)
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
        .padding(.horizontal, 24)
        .padding(.vertical, 34)
        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(PoddyTheme.separator, lineWidth: 0.8)
        }
    }
}

extension View {
    func poddyCard() -> some View {
        self
            .background(PoddyTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(PoddyTheme.separator, lineWidth: 0.7)
            }
    }
}
