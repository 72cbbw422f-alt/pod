import SwiftUI
import SwiftData

struct PlayedEpisodesView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(
        filter: #Predicate<StoredEpisode> { $0.isPlayed },
        sort: \StoredEpisode.firstSeenAt,
        order: .reverse
    )
    private var episodes: [StoredEpisode]

    let onPlay: (Episode) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if episodes.isEmpty {
                    ContentUnavailableView {
                        Label("Ingen lyssningshistorik", systemImage: "clock.arrow.circlepath")
                    } description: {
                        Text("Här samlas avsnitt du har lyssnat klart på eller markerat som lyssnade.")
                    }
                } else {
                    List {
                        ForEach(episodes) { stored in
                            EpisodeRow(
                                episode: makeEpisode(stored),
                                isExpanded: false,
                                isSaved: stored.isSaved,
                                isDownloaded: stored.downloadedAudioPath.map { FileManager.default.fileExists(atPath: $0) } ?? false,
                                isDownloading: false,
                                onToggle: {},
                                onPlay: { onPlay(makeEpisode(stored)) },
                                onQueue: {},
                                onDownload: {},
                                onMarkPlayed: {},
                                onSave: {
                                    stored.isSaved.toggle()
                                    try? modelContext.save()
                                },
                                onRemove: {}
                            )
                            .listRowSeparator(.hidden)
                            .listRowBackground(PoddyTheme.canvas)
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button {
                                    stored.isPlayed = false
                                    stored.isInInbox = true
                                    stored.isInCurrent = true
                                    stored.playbackPosition = 0

                                    // A replayed history item must not retain an old queue entry.
                                    let episodeID = stored.stableID
                                    let descriptor = FetchDescriptor<QueuedEpisode>(
                                        predicate: #Predicate { $0.episodeID == episodeID }
                                    )
                                    if let queued = try? modelContext.fetch(descriptor) {
                                        queued.forEach { modelContext.delete($0) }
                                    }
                                    let remaining = (try? modelContext.fetch(
                                        FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\\.position, order: .forward)])
                                    )) ?? []
                                    for (index, item) in remaining.enumerated() {
                                        item.position = index
                                    }
                                    try? modelContext.save()
                                } label: {
                                    Label("Till inkorgen", systemImage: "tray.and.arrow.down")
                                }
                                .tint(PoddyTheme.accent)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    stored.isSaved.toggle()
                                    try? modelContext.save()
                                } label: {
                                    Label(stored.isSaved ? "Sparat" : "Spara", systemImage: "bookmark")
                                }
                                .tint(PoddyTheme.accent)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .navigationTitle("Historik")
        }
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        Episode(
            persistentID: stored.stableID,
            podcast: stored.podcastTitle,
            title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Lyssnat",
            duration: stored.duration ?? 0,
            artworkSymbol: "waveform",
            artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localAudioURL(for: stored) ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed,
            isSaved: stored.isSaved,
            isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }
}
