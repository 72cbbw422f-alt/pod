import SwiftUI

struct MiniPlayerView: View {
    let episode: Episode
    @ObservedObject var playback: AudioPlaybackController
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            PodcastArtwork(symbol: episode.artworkSymbol, tint: episode.artworkTint, artworkURL: episode.artworkURL, size: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title).font(.subheadline.weight(.semibold))
                        .foregroundStyle(PoddyTheme.ink).lineLimit(1)
                    Text(episode.podcast).font(.caption).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { playback.skip(by: -15) } label: {
                Image(systemName: "gobackward.15").font(.system(size: 18, weight: .medium))
                    .foregroundStyle(PoddyTheme.secondaryInk).frame(width: 34, height: 42)
            }.accessibilityLabel("Spola tillbaka 15 sekunder")
            Button { playback.togglePlayback() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(PoddyTheme.ink).frame(width: 38, height: 42)
            }.accessibilityLabel(playback.isPlaying ? "Pausa" : "Spela")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            GeometryReader { proxy in
                Capsule().fill(PoddyTheme.accent)
                    .frame(width: proxy.size.width * min(max(playback.currentTime / max(playback.duration, 1), 0), 1), height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottomLeading)
            }.padding(.horizontal, 12)
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture(perform: onOpen)
    }
}
