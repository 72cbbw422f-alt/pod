import SwiftUI
import SwiftData

struct QueueView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \QueuedEpisode.position, order: .forward)
    private var queuedItems: [QueuedEpisode]
    @Query(
        filter: #Predicate<StoredEpisode> { $0.isInCurrent && !$0.isPlayed }
    )
    private var storedEpisodes: [StoredEpisode]

    let onPlay: (Episode) -> Void
    @State private var queueSaveError: String?

    private var episodesByID: [String: StoredEpisode] { makeEpisodesByID() }
    private var queuePositionByEpisodeID: [String: Int] { makeQueuePositionByEpisodeID() }
    private var queueDuration: String { queueDurationLabel(episodesByID: episodesByID) }

    var body: some View {
        NavigationStack {
            queueContent
                .background(PoddyTheme.canvas)
                .task { removeOrphanedQueueItems() }
                .alert("Kön kunde inte sparas", isPresented: Binding(
                    get: { queueSaveError != nil },
                    set: { if !$0 { queueSaveError = nil } }
                )) {
                    Button("OK", role: .cancel) { queueSaveError = nil }
                } message: {
                    Text(queueSaveError ?? "Försök igen.")
                }
                .navigationTitle("")
                .toolbar { navigationToolbar }
                .tint(PoddyTheme.accent)
                .toolbar {
                    if !queuedItems.isEmpty { EditButton() }
                }
        }
    }

    @ViewBuilder
    private var queueContent: some View {
        if queuedItems.isEmpty {
            PoddyEmptyState(
                symbol: "text.line.first.and.arrowtriangle.forward",
                title: "Kön är tom",
                message: "Lägg avsnitt i kön från inkorgen. De spelas sedan i den ordning du väljer."
            )
        } else {
            queueList
        }
    }

    private var queueList: some View {
        List {
            Section {
                ForEach(queuedItems) { item in
                    queueRow(for: item)
                }
                .onMove(perform: moveItems)
            } header: {
                queueHeader
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PoddyTheme.canvas)
        .environment(\.defaultMinListRowHeight, 86)
    }

    private var queueHeader: some View {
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
            Text("\(queuedItems.count) AVSNITT  ·  \(queueDuration.uppercased())")
                .font(.system(size: 10, weight: .bold))
                .tracking(1)
                .foregroundStyle(PoddyTheme.secondaryInk)
                .padding(.top, 5)
        }
        .textCase(nil)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var navigationToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 8) {
                PoddyMascotView(pose: .queue, size: 72)
                Text("Kö").font(.headline)
            }
        }
    }

    @ViewBuilder
    private func queueRow(for item: QueuedEpisode) -> some View {
        if let stored = episodesByID[item.episodeID] {
            QueueEpisodeRow(
                number: (queuePositionByEpisodeID[item.episodeID] ?? 0) + 1,
                stored: stored,
                onPlay: { onPlay(makeEpisode(stored)) },
                onDelete: {
                    deleteQueueItems([item])
                }
            )
        } else {
            EmptyView()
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
        let sortedItems: [QueuedEpisode]
        do {
            sortedItems = try modelContext.fetch(
                FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
            )
        } catch {
            queueSaveError = "Kön kunde inte läsas: \(error.localizedDescription)"
            return
        }

        let episodesByID = Dictionary(
            storedEpisodes.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var seenEpisodeIDs = Set<String>()
        let itemsToDelete = sortedItems.filter { item in
            guard let stored = episodesByID[item.episodeID],
                  stored.isInCurrent, !stored.isPlayed,
                  seenEpisodeIDs.insert(item.episodeID).inserted else {
                // Collapse legacy duplicates while keeping the earliest entry.
                return true
            }
            return false
        }

        deleteQueueItems(itemsToDelete)
    }

    /// Delete queue records and compact positions as one recoverable operation.
    /// On save failure, restore only queue objects and positions touched here.
    private func deleteQueueItems(_ itemsToDelete: [QueuedEpisode]) {
        guard !itemsToDelete.isEmpty else { return }
        let previousPositions = queuedItems.map { ($0, $0.position) }

        for item in itemsToDelete {
            modelContext.delete(item)
        }

        do {
            let remaining = try modelContext.fetch(
                FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
            )
            for (index, item) in remaining.enumerated() {
                item.position = index
            }
            try modelContext.save()
        } catch {
            for item in itemsToDelete {
                modelContext.insert(item)
            }
            for (item, position) in previousPositions {
                item.position = position
            }
            queueSaveError = error.localizedDescription
        }
    }

    private func moveItems(from source: IndexSet, to destination: Int) {
        // Reordering touches only queue positions. Keep a local snapshot so a
        // failed save cannot roll back unrelated edits in the shared context.
        let previousPositions = queuedItems.map { ($0, $0.position) }
        var reordered = queuedItems
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, item) in reordered.enumerated() {
            item.position = index
        }

        do {
            try modelContext.save()
        } catch {
            for (item, position) in previousPositions {
                item.position = position
            }
            queueSaveError = error.localizedDescription
        }
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath,
              EpisodeDownloadService.hasUsableLocalFile(at: path) else { return nil }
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

private struct QueueEpisodeRow: View {
    let number: Int
    let stored: StoredEpisode
    let onPlay: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 12) {
                Text("\(number)")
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
                    Text(durationLabel)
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
            Button(role: .destructive, action: onDelete) {
                Label("Ta bort", systemImage: "trash")
            }
        }
    }

    private var durationLabel: String {
        guard let duration = stored.duration else { return "Avsnitt" }
        let minutes = Int(duration / 60)
        return minutes > 0 ? "\(minutes) min" : "<1 min"
    }
}
