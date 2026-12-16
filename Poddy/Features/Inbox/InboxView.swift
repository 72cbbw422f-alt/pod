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

private struct InboxDownloadFileStats: Sendable {
    let exists: Bool
}

private struct InboxCounts {
    var new = 0
    var saved = 0
    var inProgress = 0

    init(episodes: [StoredEpisode]) {
        for episode in episodes {
            if episode.isInInbox { new += 1 }
            if episode.isSaved { saved += 1 }
            if !episode.isPlayed && episode.playbackPosition > 5 { inProgress += 1 }
        }
    }

    subscript(filter: InboxFilter) -> Int {
        switch filter {
        case .new: return new
        case .saved: return saved
        case .inProgress: return inProgress
        }
    }
}

struct InboxView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var downloadingEpisodeIDs: Set<String> = []
    @State private var downloadError: String?
    @State private var persistenceError: String?
    @State private var expandedEpisodeID: String?
    @State private var playlistEpisodeID: String?
    @State private var showingSettings = false
    @State private var downloadFileStats: [String: InboxDownloadFileStats] = [:]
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

    private var downloadPathsSignature: String {
        Set(allEpisodes.compactMap(\.downloadedAudioPath)).sorted().joined(separator: "|")
    }

    private func cachedDownloadExists(for stored: StoredEpisode) -> Bool {
        guard let path = stored.downloadedAudioPath else { return false }
        return downloadFileStats[path]?.exists ?? false
    }

    private var episodes: [StoredEpisode] {
        switch selectedFilter {
        case .new: return allEpisodes.filter(\.isInInbox)
        case .saved: return allEpisodes.filter { $0.isSaved }
        case .inProgress: return allEpisodes.filter { !$0.isPlayed && $0.playbackPosition > 5 }
        }
    }

    /// The three filter badges share one pass over the inbox's bounded query.
    private var counts: InboxCounts { InboxCounts(episodes: allEpisodes) }

    let onPlay: (Episode) -> Void
    var isCurrentEpisode: (Episode) -> Bool = { _ in false }
    var isPlayingEpisode: (Episode) -> Bool = { _ in false }
    var onTogglePlayback: (Episode) -> Void = { _ in }
    var onSeekChapter: (Episode, TimeInterval) -> Void = { _, _ in }

    var body: some View {
        // Reuse the selected filter snapshot throughout this render. The old
        // computed property filtered the complete inbox separately in the
        // header, empty-state check and LazyVStack.
        let visibleEpisodes = episodes
        let countSnapshot = counts

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(hasEpisodes: !visibleEpisodes.isEmpty)
                    filterButtons(counts: countSnapshot)

                    episodeList(episodes: visibleEpisodes)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .task(id: downloadPathsSignature) {
                let paths = Array(Set(allEpisodes.compactMap(\.downloadedAudioPath)))
                let stats = await Task.detached(priority: .utility) {
                    Dictionary(paths.map { path in
                        (path, InboxDownloadFileStats(
                            exists: EpisodeDownloadService.hasUsableLocalFile(at: path)
                        ))
                    }, uniquingKeysWith: { first, _ in first })
                }.value
                guard !Task.isCancelled else { return }
                downloadFileStats = stats
            }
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
            .alert("Ändringen kunde inte sparas", isPresented: Binding(
                get: { persistenceError != nil },
                set: { if !$0 { persistenceError = nil } }
            )) {
                Button("OK", role: .cancel) { persistenceError = nil }
            } message: {
                Text(persistenceError ?? "Försök igen.")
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
                    GlobalSettingsView()
                }
            }
        }
    }

    @ViewBuilder
    private func episodeList(episodes: [StoredEpisode]) -> some View {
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
        let hasLocalDownload = cachedDownloadExists(for: stored)
        let episode = makeEpisode(stored, downloadedFileExists: hasLocalDownload)
        let isCurrent = isCurrentEpisode(episode)
        return EpisodeRow(
            episode: episode,
            isExpanded: expandedEpisodeID == stored.stableID,
            isCurrentEpisode: isCurrent,
            isPlaying: isCurrent && isPlayingEpisode(episode),
            isSaved: stored.isSaved,
            isDownloaded: hasLocalDownload,
            isDownloading: downloadingEpisodeIDs.contains(stored.stableID),
            onToggle: {
                withAnimation(.snappy(duration: 0.2)) {
                    expandedEpisodeID = expandedEpisodeID == stored.stableID ? nil : stored.stableID
                }
            },
            onPlay: {
                if isCurrent { onTogglePlayback(episode) }
                else { onPlay(episode) }
            },
            onSeekChapter: { seconds in onSeekChapter(episode, seconds) },
            onQueue: { addToQueue(stored) },
            onDownload: { download(stored) },
            onMarkPlayed: { markPlayed(stored) },
            onSave: {
                let previousValue = stored.isSaved
                stored.isSaved.toggle()
                saveChanges {
                    stored.isSaved = previousValue
                }
            },
            onAddToPlaylist: { playlistEpisodeID = stored.stableID },
            removeActionTitle: selectedFilter == .saved ? "Ta bort från sparade" : "Arkivera avsnitt",
            canQueue: stored.isInCurrent && !stored.isPlayed,
            onRemove: {
                if selectedFilter == .saved {
                    let previousValue = stored.isSaved
                    stored.isSaved = false
                    saveChanges {
                        stored.isSaved = previousValue
                    }
                } else {
                    archive(stored)
                }
            }
        )
    }

    private func header(hasEpisodes: Bool) -> some View {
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
                if selectedFilter == .new && hasEpisodes {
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

    private func filterButtons(counts: InboxCounts) -> some View {
        HStack(spacing: 8) {
            ForEach(InboxFilter.allCases, id: \.self) { filter in
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selectedFilter = filter
                        expandedEpisodeID = nil
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(LocalizedStringKey(filter.title))
                        Text("\(counts[filter])")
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

    /// Save a focused inbox change without rolling back unrelated edits in the
    /// shared SwiftData context. The caller supplies the inverse mutation.
    private func saveChanges(onFailure restoreChange: () -> Void) {
        do {
            try modelContext.save()
        } catch {
            restoreChange()
            persistenceError = error.localizedDescription
        }
    }

    private func markAllAsPlayed() {
        markEpisodesPlayed(episodes)
    }

    private func archiveAll() {
        let previouslyInInbox = episodes.filter(\.isInInbox)
        previouslyInInbox.forEach { $0.isInInbox = false }
        expandedEpisodeID = nil
        saveChanges {
            previouslyInInbox.forEach { $0.isInInbox = true }
        }
    }

    private func markPlayed(_ stored: StoredEpisode) {
        markEpisodesPlayed([stored])
    }

    /// Persist played state and cleared download metadata before deleting files.
    /// A failed database save must never leave a live record pointing at deleted audio.
    private func markEpisodesPlayed(_ batch: [StoredEpisode]) {
        guard !batch.isEmpty else { return }
        let episodeIDs = Set(batch.map(\.stableID))
        let previousEpisodeStates = batch.map {
            ($0, $0.isPlayed, $0.isInInbox, $0.playbackPosition, $0.downloadedAudioPath, $0.downloadedAt)
        }
        let queuedItemsBeforeChange: [QueuedEpisode]
        do {
            queuedItemsBeforeChange = try modelContext.fetch(
                FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
            )
        } catch {
            persistenceError = "Kön kunde inte läsas: \(error.localizedDescription)"
            return
        }
        let queueItemsToRemove = queuedItemsBeforeChange.filter { episodeIDs.contains($0.episodeID) }
        let previousQueuePositions = queuedItemsBeforeChange.map { ($0, $0.position) }

        let subscriptionsByFeedURL = Dictionary(
            subscriptions.map { ($0.feedURL, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let downloadsToRemove = batch.compactMap { stored -> (episode: StoredEpisode, path: String, date: Date?)? in
            let subscription = subscriptionsByFeedURL[stored.podcastFeedURL]
            let deleteAfterListening = subscription?.effectiveDeleteAfterListening(
                globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultDeleteAfterListening")
            ) ?? false
            guard !stored.isSaved,
                  deleteAfterListening,
                  let path = stored.downloadedAudioPath else { return nil }
            return (stored, path, stored.downloadedAt)
        }

        for stored in batch {
            stored.isPlayed = true
            stored.isInInbox = false
            stored.playbackPosition = 0
        }
        for item in downloadsToRemove {
            item.episode.downloadedAudioPath = nil
            item.episode.downloadedAt = nil
        }
        do {
            try removeQueuedEpisodes(withIDs: episodeIDs)
        } catch {
            for (episode, wasPlayed, wasInInbox, oldPosition, oldPath, oldDate) in previousEpisodeStates {
                episode.isPlayed = wasPlayed
                episode.isInInbox = wasInInbox
                episode.playbackPosition = oldPosition
                episode.downloadedAudioPath = oldPath
                episode.downloadedAt = oldDate
            }
            persistenceError = "Kön kunde inte uppdateras: \(error.localizedDescription)"
            return
        }
        expandedEpisodeID = nil

        do {
            try modelContext.save()
        } catch {
            // Restore only the records touched by this operation. A shared
            // context rollback could discard unrelated pending user changes.
            for (episode, wasPlayed, wasInInbox, oldPosition, oldPath, oldDate) in previousEpisodeStates {
                episode.isPlayed = wasPlayed
                episode.isInInbox = wasInInbox
                episode.playbackPosition = oldPosition
                episode.downloadedAudioPath = oldPath
                episode.downloadedAt = oldDate
            }
            for item in queueItemsToRemove {
                modelContext.insert(item)
            }
            for (item, position) in previousQueuePositions {
                item.position = position
            }
            downloadError = "Ändringen kunde inte sparas: \(error.localizedDescription)"
            return
        }

        var failedRemovals: [(episode: StoredEpisode, path: String, date: Date?, message: String)] = []
        for item in downloadsToRemove {
            do {
                if FileManager.default.fileExists(atPath: item.path) {
                    try FileManager.default.removeItem(at: URL(fileURLWithPath: item.path))
                }
            } catch {
                failedRemovals.append((item.episode, item.path, item.date, error.localizedDescription))
            }
        }

        guard !failedRemovals.isEmpty else { return }
        for item in failedRemovals {
            item.episode.downloadedAudioPath = item.path
            item.episode.downloadedAt = item.date
        }
        do {
            try modelContext.save()
            downloadError = "\(failedRemovals.count) nedladdad(e) ljudfil(er) kunde inte raderas. Nedladdningsstatus har behållits."
        } catch {
            downloadError = "En ljudfil kunde inte raderas och nedladdningsstatus kunde inte sparas om. Ljudfilen finns kvar på enheten. \(error.localizedDescription)"
        }
    }

    private func removeQueuedEpisodes(withIDs episodeIDs: Set<String>) throws {
        guard !episodeIDs.isEmpty else { return }
        let queuedItems = try modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )
        for item in queuedItems where episodeIDs.contains(item.episodeID) {
            modelContext.delete(item)
        }
        let remaining = queuedItems.filter { !episodeIDs.contains($0.episodeID) }
        for (index, item) in remaining.enumerated() {
            item.position = index
        }
    }

    private func archive(_ stored: StoredEpisode) {
        let wasInInbox = stored.isInInbox
        stored.isInInbox = false
        if expandedEpisodeID == stored.stableID { expandedEpisodeID = nil }
        saveChanges {
            stored.isInInbox = wasInInbox
        }
    }

    private func addToPlaylist(_ playlist: PodcastPlaylist) {
        guard let episodeID = playlistEpisodeID else { return }
        let playlistID = playlist.id
        let descriptor = FetchDescriptor<PlaylistEpisode>(predicate: #Predicate {
            $0.playlistID == playlistID && $0.episodeID == episodeID
        })
        do {
            if try modelContext.fetch(descriptor).isEmpty {
                let entry = PlaylistEpisode(playlistID: playlistID, episodeID: episodeID)
                modelContext.insert(entry)
                saveChanges {
                    modelContext.delete(entry)
                }
            }
        } catch {
            persistenceError = "Spellistan kunde inte uppdateras: \(error.localizedDescription)"
        }
        playlistEpisodeID = nil
    }

    private func hasDownload(_ stored: StoredEpisode) -> Bool {
        guard let path = stored.downloadedAudioPath else { return false }
        return EpisodeDownloadService.hasUsableLocalFile(at: path)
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
                guard EpisodeDownloadService.beginDownload(for: episodeID) else { return }
                defer { EpisodeDownloadService.finishDownload(for: episodeID) }
                let localURL = try await EpisodeDownloadService.download(from: url)
                let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == episodeID })
                let refreshed: StoredEpisode
                do {
                    guard let fetched = try modelContext.fetch(descriptor).first else {
                        try? FileManager.default.removeItem(at: localURL)
                        downloadError = "Avsnittet finns inte längre i biblioteket."
                        return
                    }
                    refreshed = fetched
                } catch {
                    try? FileManager.default.removeItem(at: localURL)
                    downloadError = "Biblioteket kunde inte läsas: \(error.localizedDescription)"
                    return
                }

                let previousPath = refreshed.downloadedAudioPath
                let previousDate = refreshed.downloadedAt
                refreshed.downloadedAudioPath = localURL.path
                refreshed.downloadedAt = .now
                do {
                    try modelContext.save()
                } catch {
                    // Preserve unrelated pending changes in the shared context.
                    refreshed.downloadedAudioPath = previousPath
                    refreshed.downloadedAt = previousDate
                    try? FileManager.default.removeItem(at: localURL)
                    downloadError = "Ljudfilen hämtades men kunde inte sparas i biblioteket. Försök igen."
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
        do {
            guard try modelContext.fetch(descriptor).isEmpty else { return }
            let allItems = try modelContext.fetch(FetchDescriptor<QueuedEpisode>())
            let nextPosition = (allItems.map(\.position).max() ?? -1) + 1
            let queued = QueuedEpisode(episodeID: episodeID, position: nextPosition)
            modelContext.insert(queued)
            saveChanges {
                modelContext.delete(queued)
            }
        } catch {
            persistenceError = "Avsnittet kunde inte läggas i kön: \(error.localizedDescription)"
        }
    }

    private func makeEpisode(_ stored: StoredEpisode, downloadedFileExists: Bool) -> Episode {
        Episode(
            persistentID: stored.stableID,
            podcast: stored.podcastTitle,
            title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Nytt avsnitt",
            duration: stored.duration ?? 0,
            artworkSymbol: "waveform",
            artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: (downloadedFileExists ? stored.downloadedAudioPath.map(URL.init(fileURLWithPath:)) : nil)
                ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            description: stored.summary,
            isPlayed: stored.isPlayed,
            isSaved: stored.isSaved,
            isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }
}
