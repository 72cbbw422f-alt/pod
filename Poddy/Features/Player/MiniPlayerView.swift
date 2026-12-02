import SwiftUI

struct MiniPlayerView: View {
    let episode: Episode
    @ObservedObject var playback: AudioPlaybackController
    let onOpen: () -> Void
    let onDismiss: () -> Void

    @GestureState private var dragOffset: CGFloat = 0

    private var progress: CGFloat {
        guard playback.currentTime.isFinite,
              playback.duration.isFinite,
              playback.duration > 0 else { return 0 }
        return CGFloat(min(max(playback.currentTime / playback.duration, 0), 1))
    }

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onOpen) {
                PodcastArtwork(symbol: episode.artworkSymbol, tint: episode.artworkTint, artworkURL: episode.artworkURL, size: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Öppna spelaren")

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PoddyTheme.ink)
                        .lineLimit(1)
                    Text(episode.podcast)
                        .font(.system(size: 11, weight: .medium))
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
                    .frame(width: 38, height: 38)
                    .background(PoddyTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.isPlaying ? "Pausa" : "Spela")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            GeometryReader { proxy in
                Capsule()
                    .fill(PoddyTheme.accent)
                    .frame(width: max(4, proxy.size.width * progress), height: 3)
                    .frame(maxHeight: .infinity, alignment: .bottomLeading)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(PoddyTheme.separator, lineWidth: 0.8)
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .offset(y: max(0, dragOffset))
        .opacity(max(0.35, 1 - Double(max(0, dragOffset) / 180)))
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .updating($dragOffset) { value, state, _ in
                    // A downward swipe dismisses the mini player, as requested.
                    state = max(0, value.translation.height)
                }
                .onEnded { value in
                    guard value.translation.height > 55 || value.predictedEndTranslation.height > 110 else { return }
                    onDismiss()
                }
        )
        .accessibilityHint("Svep nedåt för att dölja minispelaren")
        .accessibilityAction(named: Text("Dölj minispelaren"), onDismiss)
    }
}
