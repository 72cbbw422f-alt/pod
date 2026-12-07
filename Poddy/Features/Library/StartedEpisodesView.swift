import SwiftUI
import SwiftData

struct StartedEpisodesView: View {
    let onPlay: (Episode) -> Void
    let isPlayingEpisode: (Episode) -> Bool
    let onTogglePlayback: (Episode) -> Void
    @Environment(\.modelContext) private var modelContext
    @Query(
        filter: #Predicate<StoredEpisode> { !$0.isPlayed && $0.playbackPosition > 5 },
        sort: \StoredEpisode.firstSeenAt,
        order: .reverse
    )
    private var episodes: [StoredEpisode]
    @State private var episodeToRemove: StoredEpisode?
    @State private var showingRemoveConfirmation = false

    var body: some View {
        NavigationStack {
            List {
                if episodes.isEmpty {
                    ContentUnavailableView(
                        "Inga påbörjade avsnitt",
                        systemImage: "play.circle",
                        description: Text("Avsnitt du har börjat lyssna på men inte avslutat visas här.")
                    )
                } else {
                    ForEach(episodes) { stored in
                        let episode = makeEpisode(stored)
                        let isPlaying = isPlayingEpisode(episode)
                        HStack(spacing: 12) {
                            PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: stored.artworkURL, size: 54)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(stored.podcastTitle)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                Text(stored.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                    .lineLimit(2)
                                if let duration = stored.duration, duration > 0 {
                                    ProgressView(value: min(1, max(0, stored.playbackPosition / duration)))
                                        .tint(PoddyTheme.accent)
                                }
                            }
                            Spacer(minLength: 4)
                            Button { onTogglePlayback(episode) } label: {
                                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(PoddyTheme.accent, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isPlaying ? "Pausa avsnittet" : "Spela avsnittet")
                            Menu {
                                Button {
                                    markPlayed(stored)
                                } label: {
                                    Label("Markera som lyssnat", systemImage: "checkmark.circle")
                                }
                                Button(role: .destructive) {
                                    episodeToRemove = stored
                                    showingRemoveConfirmation = true
                                } label: {
                                    Label("Ta bort från Påbörjade", systemImage: "minus.circle")
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .frame(width: 32, height: 38)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Fler alternativ för avsnittet")
                        }
                        .padding(.vertical, 4)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                stored.playbackPosition = 0
                                try? modelContext.save()
                            } label: {
                                Label("Ta bort", systemImage: "trash")
                            }
                        }
                        .listRowBackground(PoddyTheme.canvas)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PoddyTheme.canvas)
            .navigationTitle("Påbörjade")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        PoddyMascotView(pose: .queue, size: 58)
                        Text("Påbörjade").font(.headline)
                    }
                }
            }
        }
        .tint(PoddyTheme.accent)
        .alert("Ta bort från Påbörjade?", isPresented: $showingRemoveConfirmation) {
            Button("Avbryt", role: .cancel) { episodeToRemove = nil }
            Button("Ta bort", role: .destructive) {
                if let episodeToRemove {
                    // Keep the episode and subscription; only clear its resume position.
                    episodeToRemove.playbackPosition = 0
                    try? modelContext.save()
                }
                episodeToRemove = nil
            }
        } message: {
            Text("Avsnittet finns kvar i biblioteket. Lyssningspositionen nollställs så att det försvinner från Påbörjade.")
        }
    }

    private func markPlayed(_ stored: StoredEpisode) {
        stored.isPlayed = true
        stored.isInInbox = false
        stored.isInCurrent = false
        stored.lastListenedAt = .now
        stored.playbackPosition = 0
        try? modelContext.save()
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        let localURL = stored.downloadedAudioPath.flatMap { path -> URL? in
            FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        return Episode(
            persistentID: stored.stableID,
            podcast: stored.podcastTitle,
            title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0,
            artworkSymbol: "waveform",
            artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localURL ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed,
            isSaved: stored.isSaved,
            isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }
}
