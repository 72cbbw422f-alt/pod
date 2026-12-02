import SwiftUI
import SwiftData

struct QueueView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \QueuedEpisode.position, order: .forward)
    private var queuedItems: [QueuedEpisode]
    @Query private var storedEpisodes: [StoredEpisode]

    let onPlay: (Episode) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if queuedItems.isEmpty {
                    ContentUnavailableView(
                        "Kön är tom",
                        systemImage: "text.line.first.and.arrowtriangle.forward",
                        description: Text("Lägg avsnitt i kön från inkorgen. De spelas sedan i den ordning du väljer.")
                    )
                } else {
                    List {
                        ForEach(queuedItems) { item in
                            if let stored = storedEpisodes.first(where: { $0.stableID == item.episodeID }) {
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
                                    onSave: {},
                                    onRemove: {}
                                )
                                .listRowSeparator(.hidden)
                                .listRowBackground(PoddyTheme.canvas)
                                .listRowInsets(EdgeInsets(top: 5, leading: 18, bottom: 5, trailing: 18))
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        modelContext.delete(item)
                                        normalizePositions()
                                        try? modelContext.save()
                                    } label: {
                                        Label("Ta bort", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .onMove(perform: moveItems)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(PoddyTheme.canvas)
                    .environment(\.defaultMinListRowHeight, 82)
                }
            }
            .background(PoddyTheme.canvas)
            .task {
                removeOrphanedQueueItems()
            }
            .navigationTitle("Spelkö")
            .toolbar {
                if !queuedItems.isEmpty {
                    EditButton()
                }
            }
        }
    }

    private func removeOrphanedQueueItems() {
        let sortedItems = (try? modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )) ?? queuedItems
        var seenEpisodeIDs = Set<String>()
        var itemsToDelete: [QueuedEpisode] = []

        for item in sortedItems {
            guard let stored = storedEpisodes.first(where: { $0.stableID == item.episodeID }),
                  stored.isInCurrent, !stored.isPlayed,
                  seenEpisodeIDs.insert(item.episodeID).inserted else {
                // Also collapse legacy duplicate queue entries, keeping the earliest one.
                itemsToDelete.append(item)
                continue
            }
        }

        guard !itemsToDelete.isEmpty else { return }
        for item in itemsToDelete {
            modelContext.delete(item)
        }
        normalizePositions()
        try? modelContext.save()
    }

    private func moveItems(from source: IndexSet, to destination: Int) {
        var reordered = queuedItems
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, item) in reordered.enumerated() {
            item.position = index
        }
        try? modelContext.save()
    }

    private func normalizePositions() {
        let remaining = (try? modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )) ?? queuedItems
        for (index, item) in remaining.enumerated() {
            item.position = index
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
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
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
