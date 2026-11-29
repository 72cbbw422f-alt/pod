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
                .foregroundStyle(PoddyTheme.accent)
                .frame(width: 76, height: 76)
                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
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
                .stroke(PoddyTheme.separator.opacity(0.65), lineWidth: 0.8)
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
                    .stroke(PoddyTheme.separator.opacity(0.55), lineWidth: 0.7)
            }
    }
}
