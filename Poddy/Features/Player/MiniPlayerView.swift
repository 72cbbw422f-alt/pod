import SwiftUI

struct MiniPlayerView: View {
    let episode: Episode
    @ObservedObject var playback: AudioPlaybackController
    let onOpen: () -> Void
    let onDismiss: () -> Void

    @GestureState private var dragOffset: CGFloat = 0
    @AppStorage("poddy.skipBackwardSeconds") private var skipBackwardSeconds = 15
    @AppStorage("poddy.skipForwardSeconds") private var skipForwardSeconds = 30

    private var progress: CGFloat {
        guard playback.currentTime.isFinite,
              playback.duration.isFinite,
              playback.duration > 0 else { return 0 }
        return CGFloat(min(max(playback.currentTime / playback.duration, 0), 1))
    }

    var body: some View {
        HStack(spacing: 10) {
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

            Button { playback.skip(by: -TimeInterval(skipBackwardSeconds)) } label: {
                Image(systemName: "gobackward")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(PoddyTheme.ink)
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Spola tillbaka \(skipBackwardSeconds) sekunder")

            Button { playback.togglePlayback() } label: {
                Image(systemName: playback.isPlaybackRequested ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(PoddyTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.isPlaybackRequested ? "Pausa" : "Spela")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .frame(width: 30, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stäng minispelaren")

            Button { playback.skip(by: TimeInterval(skipForwardSeconds)) } label: {
                Image(systemName: "goforward")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(PoddyTheme.ink)
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Spola fram \(skipForwardSeconds) sekunder")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            LinearGradient(
                colors: [Color(red: 1.0, green: 0.91, blue: 0.84), Color(red: 1.0, green: 0.84, blue: 0.72)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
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
                    guard value.translation.height > 28 || value.predictedEndTranslation.height > 65 else { return }
                    onDismiss()
                }
        )
        .accessibilityHint("Svep nedåt var som helst på spelaren för att dölja den")
        .accessibilityAction(named: Text("Dölj minispelaren"), onDismiss)
    }
}
