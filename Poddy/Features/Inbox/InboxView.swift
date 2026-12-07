import SwiftUI
import SwiftData

private enum InboxFilter: String, CaseIterable {
    case new
    case saved
    case inProgress

    var title: String {
        switch self {
        case .new: return "Nya"
        case .saved: return "Sparade"
        case .inProgress: return "Påbörjade"
        }
    }
}

struct InboxView: View {
    let onPlay: (Episode) -> Void
    let isPlayingEpisode: (Episode) -> Bool
    let onTogglePlayback: (Episode) -> Void
    @Environment(\.modelContext) private var modelContext
    @State private var downloadingEpisodeIDs: Set<String> = []
    @State private var downloadError: String?
    @State private var expandedEpisodeID: String?
    @State private var playlistEpisodeID: String?
    @State private var showingSettings = false
    @Query(sort: \PodcastPlaylist.sortOrder) private var playlists: [PodcastPlaylist]
    @Query private var subscriptions: [PodcastSubscription]

    @State private var selectedFilter: InboxFilter = .new
    // Only fetch episodes that can appear in one of the inbox filters.
    // Large imported archives should not force the inbox to materialize the full history.
    @Query(
        filter: #Predicate<StoredEpisode> {
            $0.isInInbox || $0.isSaved || $0.playbackPosition > 5
        },
        sort: \StoredEpisode.firstSeenAt,
        order: .reverse
    )
    private var allEpisodes: [StoredEpisode]

    private var episodes: [StoredEpisode] {
        switch selectedFilter {
        case .new: return allEpisodes.filter { $0.isInInbox && !$0.isPlayed }
        case .saved: return allEpisodes.filter { $0.isSaved }
        case .inProgress: return allEpisodes.filter { !$0.isPlayed && $0.playbackPosition > 5 }
        }
    }

    private var filterCounts: (new: Int, saved: Int, inProgress: Int) {
        allEpisodes.reduce(into: (new: 0, saved: 0, inProgress: 0)) { counts, episode in
            if episode.isInInbox && !episode.isPlayed {
                counts.new += 1
            }
            if episode.isSaved {
                counts.saved += 1
            }
            if !episode.isPlayed && episode.playbackPosition > 5 {
                counts.inProgress += 1
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    filterButtons

                    episodeList
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog("Lägg avsnitt i lista", isPresented: Binding(
                get: { playlistEpisodeID != nil },
                set: { if !$0 { playlistEpisodeID = nil } }
            ), titleVisibility: .visible) {
                ForEach(playlists) { playlist in
                    Button(playlist.name) { addToPlaylist(playlist) }
                }
                Button("Avbryt", role: .cancel) { playlistEpisodeID = nil }
            }
            .alert("Nedladdningen misslyckades", isPresented: Binding(
                get: { downloadError != nil },
                set: { if !$0 { downloadError = nil } }
            )) {
                Button("OK", role: .cancel) { downloadError = nil }
            } message: {
                Text(downloadError ?? "Ett okänt fel inträffade.")
            }
            .sheet(isPresented: $showingSettings) {
                NavigationStack {
                    GlobalSettingsView(onPlay: onPlay)
                }
            }
        }
    }

    @ViewBuilder
    private var episodeList: some View {
        if episodes.isEmpty {
            emptyState
        } else {
            LazyVStack(spacing: 0) {
                ForEach(episodes) { stored in
                    inboxRow(for: stored)
                }
            }
        }
    }

    private func inboxRow(for stored: StoredEpisode) -> some View {
        EpisodeRow(
            episode: makeEpisode(stored),
            isPlaying: isPlayingEpisode(makeEpisode(stored)),
            isExpanded: expandedEpisodeID == stored.stableID,
            isSaved: stored.isSaved,
            isDownloaded: hasDownload(stored),
            isDownloading: downloadingEpisodeIDs.contains(stored.stableID),
            onToggle: {
                withAnimation(.snappy(duration: 0.2)) {
                    expandedEpisodeID = expandedEpisodeID == stored.stableID ? nil : stored.stableID
                }
            },
            onPlay: { onTogglePlayback(makeEpisode(stored)) },
            onQueue: { addToQueue(stored) },
            onDownload: { download(stored) },
            onMarkPlayed: { markPlayed(stored) },
            onSave: {
                stored.isSaved.toggle()
                if stored.isSaved { stored.isInInbox = false }
                try? modelContext.save()
            },
            onAddToPlaylist: { playlistEpisodeID = stored.stableID },
            removeActionTitle: selectedFilter == .saved ? "Ta bort från sparade" : "Arkivera avsnitt",
            canQueue: stored.isInCurrent && !stored.isPlayed,
            onRemove: {
                if selectedFilter == .saved {
                    stored.isSaved = false
                    try? modelContext.save()
                } else {
                    archive(stored)
                }
            }
        )
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 12) {
                Button { showingSettings = true } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(PoddyTheme.ink)
                        .frame(width: 38, height: 38)
                        .background(PoddyTheme.surface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Inställningar")
                PoddyMascotView(pose: .inbox, size: 82)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Inkorg")
                        .font(PoddyTheme.titleFont(34))
                        .tracking(-1.1)
                        .foregroundStyle(PoddyTheme.ink)
                    Capsule().fill(PoddyTheme.accent).frame(width: 34, height: 4)
                }
                Spacer()
                if selectedFilter == .new && !episodes.isEmpty {
                    Menu {
                        Button {
                            markAllAsPlayed()
                        } label: {
                            Label("Markera alla som lyssnade", systemImage: "checkmark.circle")
                        }
                        Button(role: .destructive) {
                            archiveAll()
                        } label: {
                            Label("Arkivera alla", systemImage: "archivebox")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 21, weight: .regular))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Inkorgsalternativ")
                }
            }
        }
    }

    private var filterButtons: some View {
        let counts = filterCounts
        return HStack(spacing: 8) {
            ForEach(InboxFilter.allCases, id: \.self) { filter in
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selectedFilter = filter
                        expandedEpisodeID = nil
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(filter.title)
                        let count = filter == .new ? counts.new : filter == .saved ? counts.saved : counts.inProgress
                        Text("\(count)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selectedFilter == filter ? .white : PoddyTheme.secondaryInk)
                    .padding(.horizontal, 17)
                    .padding(.vertical, 10)
                    .background(selectedFilter == filter ? PoddyTheme.accent : PoddyTheme.surface, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    private var emptyState: some View {
        PoddyEmptyState(
            symbol: selectedFilter == .new ? "tray" : selectedFilter == .saved ? "bookmark" : "play.circle",
            title: selectedFilter == .new ? "Inkorgen är tom" : selectedFilter == .saved ? "Inga sparade avsnitt" : "Inga påbörjade avsnitt",
            message: selectedFilter == .new
                ? "Gå till Alla i en podcast och tryck på plus för att lägga ett avsnitt bland Aktiva och i inkorgen."
                : selectedFilter == .saved
                    ? "Avsnitt du sparar samlas här."
                    : "Avsnitt du har börjat lyssna på men inte avslutat visas här."
        )
        .padding(.top, 8)
    }

    private func markAllAsPlayed() {
        // Apply the batch in memory and persist once, rather than issuing one
        // SwiftData save per row while the query-backed list is changing.
        let batch = episodes
        let episodeIDs = Set(batch.map(\.stableID))
        let subscriptionsByFeedURL = Dictionary(
            subscriptions.map { ($0.feedURL, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        batch.forEach { stored in
            stored.isPlayed = true
            stored.isInInbox = false
            stored.playbackPosition = 0
            removeDownloadIfConfigured(for: stored, subscriptionsByFeedURL: subscriptionsByFeedURL)
        }
        removeQueuedEpisodes(withIDs: episodeIDs)
        expandedEpisodeID = nil
        try? modelContext.save()
    }

    private func archiveAll() {
        episodes.forEach { $0.isInInbox = false }
        expandedEpisodeID = nil
        try? modelContext.save()
    }

    private func removeDownloadIfConfigured(
        for stored: StoredEpisode,
        subscriptionsByFeedURL: [String: PodcastSubscription]? = nil
    ) {
        guard !stored.isSaved,
              let subscription = subscriptionsByFeedURL?[stored.podcastFeedURL]
                ?? subscriptions.first(where: { $0.feedURL == stored.podcastFeedURL }),
              subscription.deleteAfterListening else { return }
        EpisodeDownloadService.removeDownload(for: stored)
    }

    private func markPlayed(_ stored: StoredEpisode) {
        stored.isPlayed = true
        stored.isInInbox = false
        stored.playbackPosition = 0
        removeDownloadIfConfigured(for: stored)
        removeQueuedEpisodes(withIDs: [stored.stableID])
        if expandedEpisodeID == stored.stableID { expandedEpisodeID = nil }
        try? modelContext.save()
    }

    private func removeQueuedEpisodes(withIDs episodeIDs: Set<String>) {
        guard !episodeIDs.isEmpty else { return }
        let queuedItems = (try? modelContext.fetch(FetchDescriptor<QueuedEpisode>())) ?? []
        queuedItems
            .filter { episodeIDs.contains($0.episodeID) }
            .forEach { modelContext.delete($0) }
        let remaining = (try? modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )) ?? []
        for (index, item) in remaining.enumerated() {
            item.position = index
        }
    }

    private func archive(_ stored: StoredEpisode) {
        stored.isInInbox = false
        if expandedEpisodeID == stored.stableID { expandedEpisodeID = nil }
        try? modelContext.save()
    }

    private func addToPlaylist(_ playlist: PodcastPlaylist) {
        guard let episodeID = playlistEpisodeID else { return }
        let playlistID = playlist.id
        let descriptor = FetchDescriptor<PlaylistEpisode>(predicate: #Predicate {
            $0.playlistID == playlistID && $0.episodeID == episodeID
        })
        if (try? modelContext.fetch(descriptor).isEmpty) == true {
            modelContext.insert(PlaylistEpisode(playlistID: playlistID, episodeID: episodeID))
        }
        // Moving an inbox episode to a playlist removes it from the inbox
        // even when that playlist already contained the episode.
        if let stored = episodes.first(where: { $0.stableID == episodeID }) {
            stored.isInInbox = false
        }
        try? modelContext.save()
        playlistEpisodeID = nil
    }

    private func hasDownload(_ stored: StoredEpisode) -> Bool {
        guard let path = stored.downloadedAudioPath else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    private func download(_ stored: StoredEpisode) {
        guard !downloadingEpisodeIDs.contains(stored.stableID),
              !hasDownload(stored),
              let rawURL = stored.audioURL,
              let url = URL(string: rawURL) else { return }
        let episodeID = stored.stableID
        downloadingEpisodeIDs.insert(episodeID)
        Task {
            defer { downloadingEpisodeIDs.remove(episodeID) }
            do {
                let localURL = try await EpisodeDownloadService.download(from: url)
                let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == episodeID })
                if let refreshed = try? modelContext.fetch(descriptor).first {
                    refreshed.downloadedAudioPath = localURL.path
                    refreshed.downloadedAt = .now
                    try? modelContext.save()
                } else {
                    try? FileManager.default.removeItem(at: localURL)
                }
            } catch {
                downloadError = error.localizedDescription
            }
        }
    }

    private func addToQueue(_ stored: StoredEpisode) {
        // Saved and historical rows can appear in these filters without being active.
        // Only explicitly selected, unplayed episodes are eligible for the queue.
        guard stored.isInCurrent, !stored.isPlayed else { return }
        let episodeID = stored.stableID
        let descriptor = FetchDescriptor<QueuedEpisode>(predicate: #Predicate { $0.episodeID == episodeID })
        guard (try? modelContext.fetch(descriptor).isEmpty) == true else { return }
        let allItems = (try? modelContext.fetch(FetchDescriptor<QueuedEpisode>())) ?? []
        let nextPosition = (allItems.map(\.position).max() ?? -1) + 1
        modelContext.insert(QueuedEpisode(episodeID: episodeID, position: nextPosition))
        stored.isInInbox = false
        try? modelContext.save()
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
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Nytt avsnitt",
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
