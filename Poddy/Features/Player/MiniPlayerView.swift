import SwiftUI

struct MiniPlayerView: View {
    let episode: Episode
    @ObservedObject var playback: AudioPlaybackController
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            PodcastArtwork(symbol: episode.artworkSymbol, tint: episode.artworkTint, size: 42)

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PoddyTheme.ink)
                        .lineLimit(1)
                    Text(episode.podcast)
                        .font(.caption)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Button { playback.togglePlayback() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(PoddyTheme.ink)
                    .frame(width: 42, height: 42)
            }
            .accessibilityLabel(playback.isPlaying ? "Pausa" : "Spela")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            Capsule().fill(PoddyTheme.accent).frame(width: 54, height: 2)
                .padding(.leading, 10)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
    }
}
