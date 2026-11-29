import SwiftUI

struct NowPlayingView: View {
    let episode: Episode
    @ObservedObject var playback: AudioPlaybackController
    @Environment(\.dismiss) private var dismiss

    private let speeds: [Float] = [0.8, 1.0, 1.2, 1.5, 1.8, 2.0, 2.5, 3.0]

    var body: some View {
        VStack(spacing: 22) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.headline)
                        .foregroundStyle(PoddyTheme.ink)
                }
                Spacer()
                Text("NU SPELAS")
                    .font(.caption.weight(.bold))
                    .tracking(1.5)
                    .foregroundStyle(PoddyTheme.secondaryInk)
                Spacer()
                Image(systemName: "ellipsis").foregroundStyle(PoddyTheme.ink)
            }
            .padding(.top, 14)

            Spacer(minLength: 4)

            PodcastArtwork(symbol: episode.artworkSymbol, tint: episode.artworkTint, size: 270)
                .shadow(color: .black.opacity(0.10), radius: 24, y: 12)

            VStack(spacing: 7) {
                Text(episode.title)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(PoddyTheme.ink)
                Text(episode.podcast)
                    .font(.headline)
                    .foregroundStyle(PoddyTheme.secondaryInk)
            }

            VStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { playback.currentTime },
                        set: { playback.seek(to: $0) }
                    ),
                    in: 0...max(playback.duration, 1)
                )
                .tint(PoddyTheme.accent)
                HStack {
                    Text(timeLabel(playback.currentTime))
                    Spacer()
                    Text("-\(timeLabel(max(0, playback.duration - playback.currentTime)))")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(PoddyTheme.secondaryInk)
            }

            HStack(spacing: 34) {
                Button { playback.skip(by: -15) } label: {
                    Image(systemName: "gobackward.15").font(.system(size: 30))
                }
                Button { playback.togglePlayback() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(PoddyTheme.ink, in: Circle())
                }
                Button { playback.skip(by: 30) } label: {
                    Image(systemName: "goforward.30").font(.system(size: 30))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(PoddyTheme.ink)

            HStack(spacing: 10) {
                Menu {
                    ForEach(speeds, id: \\.self) { speed in
                        Button {
                            playback.setRate(speed)
                        } label: {
                            if abs(speed - playback.playbackRate) < 0.01 {
                                Label(String(format: "%.1fx", speed), systemImage: "checkmark")
                            } else {
                                Text(String(format: "%.1fx", speed))
                            }
                        }
                    }
                } label: {
                    controlTile(title: "Hastighet", value: String(format: "%.1fx", playback.playbackRate), symbol: "speedometer")
                }
                .accessibilityLabel("Välj uppspelningshastighet")

                controlTile(title: "Voice Boost", value: "Kommer", symbol: "waveform")
                    .opacity(0.55)

                controlTile(title: "Smart Speed", value: "Kommer", symbol: "forward.end")
                    .opacity(0.55)
            }

            if let error = playback.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red)
            } else if episode.audioURL == nil {
                Text("Det här demoavsnittet saknar ljudadress.")
                    .font(.footnote)
                    .foregroundStyle(PoddyTheme.secondaryInk)
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 24)
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .foregroundStyle(PoddyTheme.ink)
    }

    private func controlTile(title: String, value: String, symbol: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(PoddyTheme.accent)
            Text(value).font(.subheadline.weight(.bold))
            Text(title).font(.caption2).foregroundStyle(PoddyTheme.secondaryInk)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 13)
        .background(.white, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private func timeLabel(_ time: TimeInterval) -> String {
        guard time.isFinite else { return "0:00" }
        let total = max(0, Int(time))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
