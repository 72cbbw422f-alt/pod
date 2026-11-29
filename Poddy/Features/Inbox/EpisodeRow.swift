import SwiftUI

struct EpisodeRow: View {
    let episode: Episode
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 13) {
            PodcastArtwork(symbol: episode.artworkSymbol, tint: episode.artworkTint, size: 62)

            VStack(alignment: .leading, spacing: 4) {
                Text(episode.podcast)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PoddyTheme.ink)
                Text(episode.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PoddyTheme.ink)
                    .lineLimit(2)
                Text("\(episode.subtitle) · \(episode.durationLabel)")
                    .font(.caption)
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(action: onPlay) {
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(PoddyTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Spela \(episode.title)")
        }
        .padding(10)
        .poddyCard()
    }
}

struct PodcastArtwork: View {
    let symbol: String
    let tint: String
    let size: CGFloat

    private var color: Color {
        switch tint {
        case "teal": return Color(red: 0.02, green: 0.48, blue: 0.46)
        case "blue": return Color(red: 0.08, green: 0.28, blue: 0.72)
        case "orange": return Color(red: 0.91, green: 0.37, blue: 0.13)
        case "charcoal": return Color(red: 0.12, green: 0.12, blue: 0.13)
        default: return Color(red: 0.20, green: 0.20, blue: 0.21)
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(color.gradient)
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
