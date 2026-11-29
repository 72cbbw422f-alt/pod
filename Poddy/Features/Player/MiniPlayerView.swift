import SwiftUI

struct MiniPlayerView: View {
    let episode: Episode
    @ObservedObject var playback: AudioPlaybackController
    let onOpen: () -> Void

    private var progress: CGFloat {
        min(max(playback.currentTime / max(playback.duration, 1), 0), 1)
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                PodcastArtwork(symbol: episode.artworkSymbol, tint: episode.artworkTint, artworkURL: episode.artworkURL, size: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Öppna spelaren")

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PoddyTheme.ink)
                        .lineLimit(1)
                    Text(episode.podcast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { playback.togglePlayback() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(PoddyTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.isPlaying ? "Pausa" : "Spela")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            GeometryReader { proxy in
                Capsule()
                    .fill(PoddyTheme.turquoise)
                    .frame(width: max(4, proxy.size.width * progress), height: 3)
                    .frame(maxHeight: .infinity, alignment: .bottomLeading)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .stroke(PoddyTheme.separator, lineWidth: 0.8)
        }
    }
}
