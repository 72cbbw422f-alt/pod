import SwiftUI
import SwiftData

struct StartedEpisodesView: View {
    let onPlay: (Episode) -> Void
    @Query(sort: \\StoredEpisode.firstSeenAt, order: .reverse) private var allEpisodes: [StoredEpisode]

    private var episodes: [StoredEpisode] {
        allEpisodes.filter { !$0.isPlayed && $0.playbackPosition > 5 }
    }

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
                        Button {
                            onPlay(makeEpisode(stored))
                        } label: {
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
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(PoddyTheme.canvas)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PoddyTheme.canvas)
            .navigationTitle("Påbörjade")
        }
        .tint(PoddyTheme.accent)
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
