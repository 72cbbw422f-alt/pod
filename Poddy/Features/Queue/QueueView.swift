import SwiftUI
import SwiftData

struct QueueView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \QueuedEpisode.position, order: .forward)
    private var queuedItems: [QueuedEpisode]
    // The queue can only contain active, unplayed episodes. Avoid loading
    // the entire imported archive just to resolve a handful of queue entries.
    @Query(
        filter: #Predicate<StoredEpisode> { $0.isInCurrent && !$0.isPlayed }
    )
    private var storedEpisodes: [StoredEpisode]

    let onPlay: (Episode) -> Void

    private var episodesByID: [String: StoredEpisode] {
        makeEpisodesByID()
    }

    private var queuePositionByEpisodeID: [String: Int] {
        makeQueuePositionByEpisodeID()
    }

    private var queueDuration: String {
        queueDurationLabel(episodesByID: episodesByID)
    }

    var body: some View {
        NavigationStack {
            Group {
                if queuedItems.isEmpty {
                    PoddyEmptyState(
                        symbol: "text.line.first.and.arrowtriangle.forward",
                        title: "Kön är tom",
                        message: "Lägg avsnitt i kön från inkorgen. De spelas sedan i den ordning du väljer."
                    )
                } else {
                    List {
                        Section {
                            ForEach(queuedItems) { item in
                                let index = queuePositionByEpisodeID[item.episodeID] ?? 0
                                if let stored = episodesByID[item.episodeID] {
                                    Button { onPlay(makeEpisode(stored)) } label: {
                                        HStack(spacing: 12) {
                                            Text("\(index + 1)")
                                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                                .foregroundStyle(PoddyTheme.secondaryInk)
                                                .frame(width: 18)
                                            PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: stored.artworkURL, size: 54)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(stored.title)
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.ink)
                                                    .lineLimit(2)
                                                Text(stored.podcastTitle)
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                                    .lineLimit(1)
                                                Text(stored.duration.map { Int($0 / 60) > 0 ? "\(Int($0 / 60)) min" : "<1 min" } ?? "Avsnitt")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                            }
                                            Spacer(minLength: 4)
                                            Image(systemName: "play.circle")
                                                .font(.system(size: 19, weight: .regular))
                                                .foregroundStyle(PoddyTheme.accent.opacity(0.9))
                                        }
                                        .padding(.vertical, 10)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .listRowSeparator(.hidden)
                                    .listRowBackground(PoddyTheme.canvas)
                                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(PoddyTheme.separator).frame(height: 1).padding(.leading, 86)
                                    }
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
                        } header: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Kö")
                                    .font(PoddyTheme.titleFont(34))
                                    .tracking(-1.1)
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("Avsnitten spelas i den ordning du väljer.")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                Text("Tryck på Ändra för att dra avsnitten till rätt ordning.")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(PoddyTheme.secondaryInk.opacity(0.82))
                                Text("\(queuedItems.count) AVSNITT  ·  \(queueDurationLabel.uppercased())")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(1)
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .padding(.top, 5)
                            }
                            .textCase(nil)
                            .padding(.top, 14)
                            .padding(.bottom, 12)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(PoddyTheme.canvas)
                    .environment(\.defaultMinListRowHeight, 86)
                }
            }
            .background(PoddyTheme.canvas)
            .task {
                removeOrphanedQueueItems()
            }
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        PoddyMascotView(pose: .queue, size: 72)
                        Text("Kö").font(.headline)
                    }
                }
            }
            .tint(PoddyTheme.accent)
            .toolbar {
                if !queuedItems.isEmpty {
                    EditButton()
                }
            }
        }
    }

    private func makeEpisodesByID() -> [String: StoredEpisode] {
        var result: [String: StoredEpisode] = [:]
        result.reserveCapacity(storedEpisodes.count)
        for episode in storedEpisodes where result[episode.stableID] == nil {
            result[episode.stableID] = episode
        }
        return result
    }

    private func makeQueuePositionByEpisodeID() -> [String: Int] {
        var result: [String: Int] = [:]
        result.reserveCapacity(queuedItems.count)
        for (index, item) in queuedItems.enumerated() where result[item.episodeID] == nil {
            result[item.episodeID] = index
        }
        return result
    }

    private func queueDurationLabel(episodesByID: [String: StoredEpisode]) -> String {
        let seconds = queuedItems.reduce(0.0) { total, item in
            total + (episodesByID[item.episodeID]?.duration ?? 0)
        }
        let minutes = Int(seconds / 60)
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        return hours > 0 ? "\(hours) tim \(remainingMinutes) min" : "\(remainingMinutes) min"
    }

    private func removeOrphanedQueueItems() {
        let sortedItems = (try? modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )) ?? queuedItems
        let episodesByID = Dictionary(
            storedEpisodes.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var seenEpisodeIDs = Set<String>()
        var itemsToDelete: [QueuedEpisode] = []

        for item in sortedItems {
            guard let stored = episodesByID[item.episodeID],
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
