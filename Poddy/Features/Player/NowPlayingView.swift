import SwiftUI
import SwiftData

struct NowPlayingView: View {
    let episode: Episode
    @ObservedObject var playback: AudioPlaybackController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allStoredEpisodes: [StoredEpisode]
    @Query private var queuedEpisodes: [QueuedEpisode]
    @State private var chapters: [PlayerChapter] = []

    private let speeds: [Float] = [0.5, 0.8, 1.0, 1.2, 1.5, 1.8, 2.0, 2.5, 3.0]
    private static let maximumChapterDocumentBytes = 2 * 1_024 * 1_024

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 19) {
            Capsule()
                .fill(PoddyTheme.playerSecondaryInk.opacity(0.55))
                .frame(width: 42, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 10)
                        .onEnded { value in
                            guard value.translation.height > 42,
                                  abs(value.translation.width) < 70 else { return }
                            dismiss()
                        }
                )
                .accessibilityLabel("Dra nedåt var som helst på spelaren för att minimera")
                .accessibilityAction(named: Text("Minimera spelaren")) { dismiss() }

            ZStack {
                Text("NU SPELAS")
                    .font(.caption.weight(.bold))
                    .tracking(1.5)
                    .foregroundStyle(PoddyTheme.playerSecondaryInk)
                HStack {
                    Spacer()
                    Menu {
                    Button(action: addToQueue) {
                        Label(isQueuedInPlaybackQueue ? "Finns redan i kön" : (canAddToQueue ? "Lägg i kön" : "Välj avsnitt först"), systemImage: isQueuedInPlaybackQueue ? "checkmark" : "text.line.first.and.arrowtriangle.forward")
                    }
                    .disabled(isQueuedInPlaybackQueue || !canAddToQueue)
                    Button(action: toggleSaved) {
                        Label(storedEpisode?.isSaved == true ? "Ta bort från sparade" : "Spara avsnitt", systemImage: storedEpisode?.isSaved == true ? "bookmark.slash" : "bookmark")
                    }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(PoddyTheme.playerInk)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Fler spelaralternativ")
                }
            }
            .padding(.top, 6)

            Spacer(minLength: 4)

            PodcastArtwork(symbol: episode.artworkSymbol, tint: episode.artworkTint, artworkURL: episode.artworkURL, size: min(280, max(190, geometry.size.height * 0.33)))
                .shadow(color: PoddyTheme.playerInk.opacity(0.12), radius: 28, y: 16)

            VStack(spacing: 7) {
                Text(episode.title)
                    .font(PoddyTheme.titleFont(24))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(PoddyTheme.playerInk)
                Text(episode.podcast)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PoddyTheme.playerSecondaryInk)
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
                .disabled(playback.duration <= 0 || !playback.duration.isFinite)
                .accessibilityLabel("Uppspelningsposition")
                HStack {
                    Text(timeLabel(playback.currentTime))
                    Spacer()
                    Text("-\(timeLabel(max(0, playback.duration - playback.currentTime)))")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(PoddyTheme.playerSecondaryInk)
            }

            HStack(spacing: 38) {
                Button { playback.skip(by: -15) } label: {
                    Image(systemName: "gobackward.15").font(.system(size: 30))
                }
                .disabled(playback.duration <= 0)
                .accessibilityLabel("Spola tillbaka 15 sekunder")
                Button { playback.togglePlayback() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 78, height: 78)
                        .background(PoddyTheme.accent, in: Circle())
                }
                .accessibilityLabel(playback.isPlaying ? "Pausa" : "Spela")
                Button { playback.skip(by: 30) } label: {
                    Image(systemName: "goforward.30").font(.system(size: 30))
                }
                .disabled(playback.duration <= 0)
                .accessibilityLabel("Spola fram 30 sekunder")
            }
            .buttonStyle(.plain)
            .foregroundStyle(PoddyTheme.playerInk)

            playbackOptions

            chapterSection

            if let error = playback.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red)
            } else if episode.audioURL == nil {
                Text("Ljud saknas för det här avsnittet.")
                    .font(.footnote)
                    .foregroundStyle(PoddyTheme.playerSecondaryInk)
            }

            Spacer(minLength: 8)
        }
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        guard value.translation.height > 70,
                              abs(value.translation.width) < 90 else { return }
                        dismiss()
                    }
            )
            .background(LinearGradient(colors: [PoddyTheme.playerSurface, PoddyTheme.playerCanvas, Color(red: 0.045, green: 0.055, blue: 0.075)], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
        }
        .background(PoddyTheme.playerCanvas.ignoresSafeArea())
        .foregroundStyle(PoddyTheme.playerInk)
        .task(id: episode.chapterURL) {
            await loadChapters()
        }
    }


    @ViewBuilder
    private var playbackOptions: some View {
        HStack(spacing: 0) {
            Menu {
                ForEach(speeds, id: \.self) { speed in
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

            Button {
                playback.setVoiceBoostEnabled(!playback.voiceBoostEnabled)
            } label: {
                controlTile(title: "Voice Boost", value: playback.voiceBoostEnabled ? "På" : "Av", symbol: "waveform")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Voice Boost")
            .accessibilityValue(playback.voiceBoostEnabled ? "På" : "Av")

            controlTile(title: "Smart Speed", value: "Kommer", symbol: "forward.end")
                .opacity(0.55)

            Menu {
                Section("Stäng av efter") {
                    ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { minutes in
                        Button("\(minutes) minuter") { playback.setSleepTimer(minutes: minutes) }
                    }
                    Button("När avsnittet är slut") { playback.setSleepTimerForEndOfEpisode() }
                }
                if playback.sleepTimerRemaining != nil || playback.sleepTimerEndsWithEpisode {
                    Button("Avbryt sovtimer", role: .destructive) { playback.cancelSleepTimer() }
                }
            } label: {
                controlTile(title: "Sovtimer", value: playback.sleepTimerLabel, symbol: "moon.zzz")
            }
            .accessibilityLabel("Sovtimer")
            .accessibilityValue(playback.sleepTimerLabel)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 11)
        .background(PoddyTheme.playerSurface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous)
            .stroke(PoddyTheme.playerSeparator, lineWidth: 0.8))
    }

    @ViewBuilder
    private var chapterSection: some View {
        if !chapters.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("KAPITEL")
                        .font(.caption.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.playerSecondaryInk)
                    Spacer()
                    Text("\(chapters.count) kapitel")
                        .font(.caption)
                        .foregroundStyle(PoddyTheme.playerSecondaryInk)
                }
                ForEach(Array(chapters.enumerated()), id: \.offset) { _, chapter in
                    Button {
                        playback.seek(to: chapter.start)
                    } label: {
                        HStack(spacing: 12) {
                            Text(timeLabel(chapter.start))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(PoddyTheme.accent)
                                .frame(width: 48, alignment: .leading)
                            Text(chapter.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(PoddyTheme.playerInk)
                                .lineLimit(2)
                            Spacer()
                            Image(systemName: "play.circle")
                                .foregroundStyle(PoddyTheme.playerSecondaryInk)
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .background(PoddyTheme.playerSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(PoddyTheme.playerSeparator, lineWidth: 1))
        }
    }

    private func loadChapters() async {
        chapters = []
        guard let url = episode.chapterURL,
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  http.expectedContentLength < 0 || http.expectedContentLength <= Int64(Self.maximumChapterDocumentBytes) else { return }

            // Chapter metadata is small JSON. Stream it with a hard limit so a
            // malformed or hostile feed cannot allocate an unbounded Data buffer.
            var data = Data()
            data.reserveCapacity(min(
                http.expectedContentLength > 0 ? Int(http.expectedContentLength) : 32_768,
                Self.maximumChapterDocumentBytes
            ))
            for try await byte in bytes {
                try Task.checkCancellation()
                guard data.count < Self.maximumChapterDocumentBytes else { return }
                data.append(byte)
            }
            try Task.checkCancellation()
            let document = try JSONDecoder().decode(ChapterDocument.self, from: data)
            // Ignore nonsensical timestamps and cap the number of rows a feed
            // can inject into the player UI. The source document is remote input.
            let parsedChapters = document.chapters
                .filter {
                    $0.start.isFinite && $0.start >= 0 && $0.start < 604_800
                        && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                .sorted { $0.start < $1.start }
                .prefix(500)
            try Task.checkCancellation()
            chapters = Array(parsedChapters)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            chapters = []
        }
    }

    private func controlTile(title: String, value: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PoddyTheme.accent)
                .frame(height: 19)
            Text(value)
                .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(PoddyTheme.playerInk)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(PoddyTheme.playerSecondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
    }

    private var storedEpisode: StoredEpisode? {
        guard let id = episode.persistentID else { return nil }
        return allStoredEpisodes.first(where: { $0.stableID == id })
    }

    private var canAddToQueue: Bool {
        guard let storedEpisode else { return false }
        return storedEpisode.isInCurrent && !storedEpisode.isPlayed
    }

    private var isQueuedInPlaybackQueue: Bool {
        guard let id = episode.persistentID else { return false }
        return queuedEpisodes.contains(where: { $0.episodeID == id })
    }

    private func addToQueue() {
        guard canAddToQueue, let id = episode.persistentID else { return }
        guard !isQueuedInPlaybackQueue else { return }
        let nextPosition = (queuedEpisodes.map(\.position).max() ?? -1) + 1
        modelContext.insert(QueuedEpisode(episodeID: id, position: nextPosition))
        try? modelContext.save()
    }

    private func toggleSaved() {
        guard let storedEpisode else { return }
        storedEpisode.isSaved.toggle()
        try? modelContext.save()
    }

    private func timeLabel(_ time: TimeInterval) -> String {
        // Int(Double) traps for finite values outside the platform Int range.
        // Clamp malformed media/feed timestamps before converting.
        guard time.isFinite, time >= 0, time < 604_800 else { return "0:00" }
        let total = Int(time)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}


private struct ChapterDocument: Decodable {
    let chapters: [PlayerChapter]
}

private struct PlayerChapter: Decodable {
    let start: TimeInterval
    let title: String

    private enum CodingKeys: String, CodingKey {
        case startTime
        case start
        case title
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? values.decode(Double.self, forKey: .startTime) {
            start = value
        } else if let value = try? values.decode(String.self, forKey: .startTime),
                  let parsed = Double(value) {
            start = parsed
        } else if let value = try? values.decode(Double.self, forKey: .start) {
            start = value
        } else {
            start = 0
        }
        title = try values.decode(String.self, forKey: .title)
    }
}
