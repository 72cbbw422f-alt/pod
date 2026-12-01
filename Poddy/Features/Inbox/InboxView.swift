import SwiftUI
import SwiftData

private enum InboxFilter: String, CaseIterable {
    case new
    case saved
    case played

    var title: String {
        switch self {
        case .new: return "Nya"
        case .saved: return "Sparade"
        case .played: return "Lyssnade"
        }
    }
}

struct InboxView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var downloadingEpisodeIDs: Set<String> = []
    @State private var downloadError: String?
    @State private var expandedEpisodeID: String?
    @State private var didCleanLegacyBackCatalogue = false
    @State private var playlistEpisodeID: String?
    @Query(sort: \PodcastPlaylist.sortOrder) private var playlists: [PodcastPlaylist]
    @Query private var subscriptions: [PodcastSubscription]

    @State private var selectedFilter: InboxFilter = .new
    @Query(sort: \StoredEpisode.firstSeenAt, order: .reverse)
    private var allEpisodes: [StoredEpisode]

    private var episodes: [StoredEpisode] {
        switch selectedFilter {
        case .new: return allEpisodes.filter { $0.isInInbox && !$0.isPlayed }
        case .saved: return allEpisodes.filter { $0.isSaved }
        case .played: return allEpisodes.filter { $0.isPlayed }
        }
    }

    private var newCount: Int {
        allEpisodes.filter { $0.isInInbox && !$0.isPlayed }.count
    }

    let onPlay: (Episode) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    filterButtons

                    if episodes.isEmpty {
                        emptyState
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(episodes) { stored in
                                EpisodeRow(
                                    episode: makeEpisode(stored),
                                    isExpanded: expandedEpisodeID == stored.stableID,
                                    isSaved: stored.isSaved,
                                    isDownloaded: hasDownload(stored),
                                    isDownloading: downloadingEpisodeIDs.contains(stored.stableID),
                                    onToggle: {
                                        withAnimation(.snappy(duration: 0.2)) {
                                            expandedEpisodeID = expandedEpisodeID == stored.stableID ? nil : stored.stableID
                                        }
                                    },
                                    onPlay: { onPlay(makeEpisode(stored)) },
                                    onQueue: { addToQueue(stored) },
                                    onDownload: { download(stored) },
                                    onMarkPlayed: { markPlayed(stored) },
                                    onSave: {
                                        stored.isSaved.toggle()
                                        if stored.isSaved { stored.isInInbox = false }
                                        try? modelContext.save()
                                    },
                                    onAddToPlaylist: { playlistEpisodeID = stored.stableID },
                                    onRemove: {
                                        if selectedFilter == .saved {
                                            stored.isSaved = false
                                            try? modelContext.save()
                                        } else {
                                            archive(stored)
                                        }
                                    }
                                )
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button { markPlayed(stored) } label: {
                                        Label("Lyssnat", systemImage: "checkmark")
                                    }
                                    .tint(.green)

                                    Button { addToQueue(stored) } label: {
                                        Label("Lägg i kö", systemImage: "text.line.first.and.arrowtriangle.forward")
                                    }
                                    .tint(PoddyTheme.accent)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        if selectedFilter == .saved {
                                            stored.isSaved = false
                                            try? modelContext.save()
                                        } else {
                                            archive(stored)
                                        }
                                    } label: {
                                        Label(selectedFilter == .saved ? "Ta bort sparat" : "Arkivera", systemImage: selectedFilter == .saved ? "bookmark.slash" : "archivebox")
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .onAppear(perform: clearLegacyBackCatalogue)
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
        }
    }

    // Remove old back-catalogue episodes left in the inbox by earlier app versions.
    // Keep the seven-day tolerance used when refreshing feeds.
    private func clearLegacyBackCatalogue() {
        guard !didCleanLegacyBackCatalogue else { return }
        didCleanLegacyBackCatalogue = true
        var didChange = false
        for subscription in subscriptions {
            let feedURL = subscription.feedURL
            let cutoff = subscription.addedAt.addingTimeInterval(-7 * 24 * 60 * 60)
            let descriptor = FetchDescriptor<StoredEpisode>(
                predicate: #Predicate { $0.podcastFeedURL == feedURL && $0.isInInbox }
            )
            guard let storedEpisodes = try? modelContext.fetch(descriptor) else { continue }
            for stored in storedEpisodes {
                if let publishedAt = stored.publishedAt, publishedAt < cutoff {
                    stored.isInInbox = false
                    didChange = true
                }
            }
        }
        if didChange { try? modelContext.save() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Inkorg")
                    .font(PoddyTheme.titleFont(34))
                    .tracking(-1.1)
                    .foregroundStyle(PoddyTheme.ink)
                Text("\(newCount)")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(PoddyTheme.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(PoddyTheme.accentSoft, in: Capsule())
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
            Text(selectedFilter == .new ? "Nya avsnitt från dina poddar samlas här tills du väljer vad du vill göra med dem." : selectedFilter == .saved ? "Dina sparade avsnitt, samlade på ett ställe." : "Avsnitt du har lyssnat klart på.")
                .font(.system(size: 14))
                .foregroundStyle(PoddyTheme.secondaryInk)
        }
    }

    private var filterButtons: some View {
        HStack(spacing: 8) {
            ForEach(InboxFilter.allCases, id: \.self) { filter in
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selectedFilter = filter
                        expandedEpisodeID = nil
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(filter.title)
                        if filter == .new && newCount > 0 {
                            Text("\(newCount)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                        }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selectedFilter == filter ? .white : PoddyTheme.secondaryInk)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 9)
                    .background(selectedFilter == filter ? PoddyTheme.accent : PoddyTheme.surface, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    private var emptyState: some View {
        VStack(spacing: 11) {
            Image(systemName: "tray")
                .font(.system(size: 25, weight: .regular))
                .foregroundStyle(PoddyTheme.accent)
                .frame(width: 58, height: 58)
                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Text(selectedFilter == .new ? "Du är ikapp" : selectedFilter == .saved ? "Inga sparade avsnitt" : "Inga lyssnade avsnitt")
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(PoddyTheme.ink)
            Text(selectedFilter == .new
                 ? "När ett nytt avsnitt släpps dyker det upp här. Sedan väljer du om du vill spela, köa eller arkivera det."
                 : selectedFilter == .saved
                    ? "Avsnitt du sparar samlas här."
                    : "Avsnitt du har lyssnat klart på visas här.")
                .font(.system(size: 14))
                .foregroundStyle(PoddyTheme.secondaryInk)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 310)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 38)
        .padding(.horizontal, 22)
        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.top, 8)
    }

    private func markAllAsPlayed() {
        // Apply the batch in memory and persist once, rather than issuing one
        // SwiftData save per row while the query-backed list is changing.
        let batch = episodes
        batch.forEach { stored in
            stored.isPlayed = true
            stored.isInInbox = false
            stored.playbackPosition = 0
            EpisodeDownloadService.removeDownload(for: stored)
        }
        expandedEpisodeID = nil
        try? modelContext.save()
    }

    private func archiveAll() {
        episodes.forEach { $0.isInInbox = false }
        expandedEpisodeID = nil
        try? modelContext.save()
    }

    private func markPlayed(_ stored: StoredEpisode) {
        stored.isPlayed = true
        stored.isInInbox = false
        stored.playbackPosition = 0
        EpisodeDownloadService.removeDownload(for: stored)
        if expandedEpisodeID == stored.stableID { expandedEpisodeID = nil }
        try? modelContext.save()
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
            if let stored = episodes.first(where: { $0.stableID == episodeID }) {
                stored.isInInbox = false
            }
            try? modelContext.save()
        }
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
