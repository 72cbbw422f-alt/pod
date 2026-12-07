import SwiftUI
import SwiftData

private enum LibraryDestination: String, Identifiable {
    case inbox, inProgress, saved, history, downloads, playlists, queue
    var id: String { rawValue }
}

struct LibraryView: View {
    let onPlay: (Episode) -> Void
    var isPlayingEpisode: (Episode) -> Bool = { _ in false }
    var onTogglePlayback: (Episode) -> Void = { _ in }
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    // Exclude the untouched back catalogue from the overview query. The archive
    // remains in SwiftData and is fetched only when a podcast is opened.
    @Query(
        filter: #Predicate<StoredEpisode> {
            $0.isInInbox || $0.isInCurrent || $0.isSaved || $0.isPlayed ||
            $0.playbackPosition > 5 || $0.downloadedAudioPath != nil
        }
    )
    private var allEpisodes: [StoredEpisode]
    @Query(sort: \QueuedEpisode.position, order: .forward) private var queuedItems: [QueuedEpisode]
    @Query(sort: \PodcastPlaylist.sortOrder) private var playlists: [PodcastPlaylist]
    @State private var showingAddFeed = false
    @State private var isRefreshing = false
    @State private var refreshProgress = 0
    @State private var refreshTotal = 0
    @State private var refreshMessage: String?
    @State private var searchText = ""
    @State private var destination: LibraryDestination?
    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 240), spacing: 20)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    HStack(alignment: .center, spacing: 11) {
                        PoddyMascotView(pose: .library, size: 82)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Bibliotek").font(PoddyTheme.titleFont(34)).tracking(-1.1).foregroundStyle(PoddyTheme.ink)
                            Text("\(subscriptions.count) PODDAR").font(.system(size: 10, weight: .bold)).tracking(1.1).foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Spacer()
                        Button { Task { await refreshAllFeeds() } } label: {
                            if isRefreshing {
                                ProgressView()
                                    .tint(PoddyTheme.accent)
                                    .frame(width: 42, height: 42)
                                    .background(PoddyTheme.surface, in: Circle())
                            } else {
                                Image(systemName: "arrow.clockwise").font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink).frame(width: 42, height: 42).background(PoddyTheme.surface, in: Circle())
                            }
                        }
                        .disabled(isRefreshing || subscriptions.isEmpty)
                        .accessibilityLabel(isRefreshing ? "Uppdaterar biblioteket" : "Uppdatera alla poddar")
                    }
                    if isRefreshing {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(refreshMessage ?? "Uppdaterar poddar")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Spacer()
                                Text("\(refreshProgress) av \(refreshTotal)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            ProgressView(value: Double(refreshProgress), total: Double(max(refreshTotal, 1)))
                                .tint(PoddyTheme.accent)
                        }
                        .padding(.top, -12)
                        .accessibilityElement(children: .combine)
                    } else if let refreshMessage {
                        Text(refreshMessage)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    libraryShortcuts

                    Text("PODDAR I DITT BIBLIOTEK")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .padding(.top, 1)

                    if !subscriptions.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundStyle(PoddyTheme.secondaryInk)
                            TextField("Sök poddar", text: $searchText)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .foregroundStyle(PoddyTheme.ink)
                            if !searchText.isEmpty {
                                Button { searchText = "" } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(PoddyTheme.secondaryInk)
                                }.accessibilityLabel("Rensa sökning")
                            }
                        }
                        .padding(.horizontal, 15).padding(.vertical, 13)
                        .background(PoddyTheme.surface, in: Capsule())
                        .overlay(Capsule().stroke(PoddyTheme.separator, lineWidth: 1))
                    }
                    if subscriptions.isEmpty {
                        PoddyEmptyState(
                            symbol: "books.vertical",
                            title: "Ditt bibliotek är tomt",
                            message: "Lägg till dina favoritpoddar så samlas avsnitten här.",
                            actionTitle: "Lägg till podcast",
                            action: { showingAddFeed = true }
                        )
                        .frame(minHeight: 300)
                    } else {
                        if filteredSubscriptions.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 25, weight: .medium))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                Text("Inga poddar hittades")
                                    .font(PoddyTheme.sectionFont())
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("Prova ett annat sökord eller rensa sökningen.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .multilineTextAlignment(.center)
                                Button("Rensa sökning") { searchText = "" }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .padding(.top, 2)
                            }
                            .frame(maxWidth: .infinity, minHeight: 220)
                        } else {
                            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                HStack(spacing: 6) {
                                    Text("\(filteredSubscriptions.count) träffar")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                    Spacer()
                                    Button("Rensa") { searchText = "" }
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.accent)
                                }
                                .padding(.bottom, 4)
                            }
                        let newEpisodeCounts = allEpisodes.reduce(into: [String: Int]()) { counts, episode in
                            if episode.isInInbox && !episode.isPlayed {
                                counts[episode.podcastFeedURL, default: 0] += 1
                            }
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(filteredSubscriptions) { subscription in
                                let newCount = newEpisodeCounts[subscription.feedURL, default: 0]
                                NavigationLink {
                                    PodcastDetailView(subscription: subscription, onPlay: onPlay, isPlayingEpisode: isPlayingEpisode, onTogglePlayback: onTogglePlayback, onUnsubscribe: { unsubscribe(subscription) })
                                } label: {
                                    HStack(spacing: 15) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 14).fill(PoddyTheme.subtleSurface)
                                            PodcastArtwork(
                                                symbol: "waveform",
                                                tint: "orange",
                                                artworkURL: subscription.artworkURL,
                                                size: 66
                                            )
                                        }
                                        .frame(width: 66, height: 66)
                                        .clipShape(RoundedRectangle(cornerRadius: 14))
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(subscription.title).font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(PoddyTheme.ink).lineLimit(2)
                                            Text("\(newCount) nya avsnitt")
                                                .font(.system(size: 11)).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        if newCount > 0 {
                                            Text("\(newCount)")
                                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                                .foregroundStyle(.white)
                                                .frame(minWidth: 24, minHeight: 24)
                                                .background(PoddyTheme.accent, in: Circle())
                                        }
                                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.secondaryInk)
                                    }
                                    .padding(.vertical, 13)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .overlay(alignment: .bottom) {
                                    Rectangle()
                                        .fill(PoddyTheme.separator)
                                        .frame(height: 1)
                                        .padding(.leading, 80)
                                }
                                .contextMenu {
                                    Button { Task { await refresh(feedURL: subscription.feedURL) } } label: {
                                        Label("Uppdatera", systemImage: "arrow.clockwise")
                                    }
                                    Button(role: .destructive) { unsubscribe(subscription) } label: {
                                        Label("Avsluta prenumeration", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 32)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAddFeed = true } label: {
                        Image(systemName: "plus").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white).frame(width: 36, height: 36).background(PoddyTheme.accent, in: Circle())
                    }
                }
            }
            .sheet(isPresented: $showingAddFeed) {
                AddPodcastView { feedURL in
                    try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
                }
            }
            .sheet(item: $destination) { route in
                switch route {
                case .inbox:
                    InboxView(
                        onPlay: onPlay,
                        isPlayingEpisode: isPlayingEpisode,
                        onTogglePlayback: onTogglePlayback
                    )
                case .inProgress:
                    StartedEpisodesView(onPlay: onPlay, isPlayingEpisode: isPlayingEpisode, onTogglePlayback: onTogglePlayback)
                case .saved:
                    SavedEpisodesView(onPlay: onPlay)
                case .history:
                    PlayedEpisodesView(onPlay: onPlay)
                case .downloads:
                    NavigationStack { DownloadsView(onPlay: onPlay) }
                case .playlists:
                    PlaylistsView(onPlay: onPlay)
                case .queue:
                    QueueView(onPlay: onPlay)
                }
            }
        }
    }

    private var libraryShortcuts: some View {
        let counts = libraryCounts
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
            spacing: 10
        ) {
            shortcutButton("Poddar", symbol: "mic", destination: nil, selected: true)
            shortcutButton("Inkorg", symbol: "tray.full", destination: .inbox, count: counts.inbox)
            shortcutButton("Påbörjade", symbol: "play.circle", destination: .inProgress, count: counts.inProgress)
            shortcutButton("Sparade", symbol: "bookmark", destination: .saved, count: counts.saved)
            shortcutButton("Historik", symbol: "clock.arrow.circlepath", destination: .history, count: counts.history)
            shortcutButton("Nedladdat", symbol: "arrow.down.circle", destination: .downloads, count: counts.downloads)
            shortcutButton("Spellistor", symbol: "music.note.list", destination: .playlists, count: playlists.count)
            shortcutButton("Kö", symbol: "text.line.first.and.arrowtriangle.forward", destination: .queue, count: queuedItems.count)
        }
        .accessibilityLabel("Bibliotekets avdelningar")
    }

    private var libraryCounts: (inbox: Int, inProgress: Int, saved: Int, history: Int, downloads: Int) {
        allEpisodes.reduce(into: (inbox: 0, inProgress: 0, saved: 0, history: 0, downloads: 0)) { counts, stored in
            if stored.isInInbox && !stored.isPlayed { counts.inbox += 1 }
            if !stored.isPlayed && stored.playbackPosition > 5 { counts.inProgress += 1 }
            if stored.isSaved { counts.saved += 1 }
            if stored.isPlayed { counts.history += 1 }
            if let path = stored.downloadedAudioPath,
               FileManager.default.fileExists(atPath: path) {
                counts.downloads += 1
            }
        }
    }

    @ViewBuilder
    private func shortcutButton(_ title: String, symbol: String, destination route: LibraryDestination?, selected: Bool = false, count: Int = 0) -> some View {
        let label = HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.88)
            if count > 0 {
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(selected ? PoddyTheme.accent : PoddyTheme.secondaryInk)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(selected ? Color.white : PoddyTheme.subtleSurface, in: Capsule())
            }
        }
        .foregroundStyle(selected ? .white : PoddyTheme.ink)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(selected ? PoddyTheme.accent : PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(selected ? Color.clear : PoddyTheme.separator, lineWidth: 1))

        if selected {
            label
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isSelected)
        } else {
            Button {
                guard let route else { return }
                destination = route
            } label: {
                label
            }
            .buttonStyle(.plain)
        }
    }

    private func episodeCount(for subscription: PodcastSubscription) -> Int {
        let feedURL = subscription.feedURL
        let descriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL }
        )
        return (try? modelContext.fetchCount(descriptor)) ?? 0
    }

    private var filteredSubscriptions: [PodcastSubscription] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = subscriptions.filter { subscription in
            query.isEmpty || subscription.title.localizedCaseInsensitiveContains(query)
                || RSSFeedParser.cleanHTML(subscription.summary).localizedCaseInsensitiveContains(query)
                || subscription.feedURL.localizedCaseInsensitiveContains(query)
        }
        return matching.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            return lhs.addedAt > rhs.addedAt
        }
    }

    private var artworkPlaceholder: some View {
        Image(systemName: "waveform").font(.system(size: 34, weight: .light))
            .foregroundStyle(PoddyTheme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func normalizeQueuePositions() {
        let remaining = (try? modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )) ?? []
        for (index, item) in remaining.enumerated() {
            item.position = index
        }
    }

    private func unsubscribe(_ subscription: PodcastSubscription) {
        let feedURL = subscription.feedURL
        let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.podcastFeedURL == feedURL })
        if let episodes = try? modelContext.fetch(descriptor) {
            let episodeIDs = Set(episodes.map(\.stableID))
            episodes.forEach { stored in
                stored.isInInbox = false
                stored.isInCurrent = false
                stored.isAutomaticInboxEpisode = false
                // Unsubscribing removes offline audio for this feed as well.
                EpisodeDownloadService.removeDownload(for: stored)
            }
            if let queued = try? modelContext.fetch(FetchDescriptor<QueuedEpisode>()) {
                queued.filter { episodeIDs.contains($0.episodeID) }.forEach { modelContext.delete($0) }
                normalizeQueuePositions()
            }
        }
        modelContext.delete(subscription)
        try? modelContext.save()
    }

    @MainActor private func refresh(feedURL: String) async {
        do {
            try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
            refreshMessage = "Podcasten är uppdaterad"
        } catch {
            refreshMessage = "Kunde inte uppdatera podcasten: \\(error.localizedDescription)"
        }
    }

    @MainActor private func refreshAllFeeds() async {
        guard !isRefreshing else { return }
        let feedURLs = subscriptions.map(\.feedURL)
        guard !feedURLs.isEmpty else { return }

        isRefreshing = true
        refreshProgress = 0
        refreshTotal = feedURLs.count
        refreshMessage = nil
        defer {
            isRefreshing = false
            refreshProgress = 0
            refreshTotal = 0
        }

        let titlesByFeedURL = Dictionary(
            subscriptions.map { ($0.feedURL, $0.title) },
            uniquingKeysWith: { first, _ in first }
        )
        let maximumConcurrentRefreshes = 4
        var failedFeedErrors: [String: String] = [:]

        // Run several network requests concurrently. Each failure retains its
        // actual localized error so the final report identifies why a feed failed.
        await withTaskGroup(of: (String, String?).self) { group in
            var nextIndex = 0
            for _ in 0..<min(maximumConcurrentRefreshes, feedURLs.count) {
                let feedURL = feedURLs[nextIndex]
                nextIndex += 1
                group.addTask {
                    do {
                        try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
                        return (feedURL, nil)
                    } catch {
                        return (feedURL, error.localizedDescription)
                    }
                }
            }

            for await (feedURL, errorMessage) in group {
                if let errorMessage { failedFeedErrors[feedURL] = errorMessage }
                refreshProgress += 1
                if nextIndex < feedURLs.count {
                    let nextFeedURL = feedURLs[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        do {
                            try await PodcastLibraryService.addOrRefresh(from: nextFeedURL, in: modelContext)
                            return (nextFeedURL, nil)
                        } catch {
                            return (nextFeedURL, error.localizedDescription)
                        }
                    }
                }
            }
        }

        // Retry transient failures once, with fewer simultaneous requests.
        if !failedFeedErrors.isEmpty {
            refreshMessage = "Försöker igen med \(failedFeedErrors.count) poddar…"
            try? await Task.sleep(for: .seconds(1))
            let retryURLs = Array(failedFeedErrors.keys)
            failedFeedErrors = [:]
            await withTaskGroup(of: (String, String?).self) { group in
                var nextIndex = 0
                let retryConcurrency = 2
                for _ in 0..<min(retryConcurrency, retryURLs.count) {
                    let feedURL = retryURLs[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        do {
                            try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
                            return (feedURL, nil)
                        } catch {
                            return (feedURL, error.localizedDescription)
                        }
                    }
                }

                for await (feedURL, errorMessage) in group {
                    if let errorMessage { failedFeedErrors[feedURL] = errorMessage }
                    if nextIndex < retryURLs.count {
                        let nextFeedURL = retryURLs[nextIndex]
                        nextIndex += 1
                        group.addTask {
                            do {
                                try await PodcastLibraryService.addOrRefresh(from: nextFeedURL, in: modelContext)
                                return (nextFeedURL, nil)
                            } catch {
                                return (nextFeedURL, error.localizedDescription)
                            }
                        }
                    }
                }
            }
        }

        let updated = feedURLs.count - failedFeedErrors.count
        if failedFeedErrors.isEmpty {
            refreshMessage = "\(updated) poddar uppdaterade"
        } else {
            let failures = failedFeedErrors.prefix(3).map { entry in
                let title = titlesByFeedURL[entry.key] ?? "Okänd podd"
                return "\(title): \(entry.value)"
            }
            let remainingCount = failedFeedErrors.count - failures.count
            let suffix = remainingCount > 0 ? " · +\(remainingCount) till" : ""
            refreshMessage = "\(updated)/\(feedURLs.count) uppdaterade · \(failures.joined(separator: " · "))\(suffix)"
        }
    }

}

private struct PodcastDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allEpisodes: [StoredEpisode]
    @Query private var queuedItems: [QueuedEpisode]
    @Query(sort: \PodcastPlaylist.sortOrder) private var playlists: [PodcastPlaylist]
    let subscription: PodcastSubscription
    let onPlay: (Episode) -> Void
    let isPlayingEpisode: (Episode) -> Bool
    let onTogglePlayback: (Episode) -> Void
    let onUnsubscribe: () -> Void

    init(subscription: PodcastSubscription, onPlay: @escaping (Episode) -> Void, isPlayingEpisode: @escaping (Episode) -> Bool = { _ in false }, onTogglePlayback: @escaping (Episode) -> Void = { _ in }, onUnsubscribe: @escaping () -> Void) {
        self.subscription = subscription
        self.onPlay = onPlay
        self.isPlayingEpisode = isPlayingEpisode
        self.onTogglePlayback = onTogglePlayback
        self.onUnsubscribe = onUnsubscribe
        let feedURL = subscription.feedURL
        _allEpisodes = Query(filter: #Predicate<StoredEpisode> { $0.podcastFeedURL == feedURL })
    }

    @State private var isRefreshing = false
    @State private var refreshMessage: String?
    @State private var downloadingIDs: Set<String> = []
    @State private var showingPodcastSettings = false
    @State private var selectedSection = "all"
    @State private var expandedEpisodeID: String?
    @State private var playlistEpisodeID: String?
    @State private var isDescriptionExpanded = false
    @State private var infoEpisode: StoredEpisode?
    @State private var showingUnsubscribeConfirmation = false

    // Keep the query result unsorted. The visible episode section applies
    // the user's selected sort order once in orderedEpisodes; sorting here as
    // well caused two full O(n log n) sorts whenever the view was evaluated.
    private var episodes: [StoredEpisode] {
        allEpisodes
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                podcastHeader
                podcastDescription
                libraryHeadingAndPicker
                episodeContent
                refreshStatus
            }
            .padding(18)
        }
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .navigationTitle("Podcast")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showingPodcastSettings = true } label: {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(PoddyTheme.accent)
                }
                .accessibilityLabel("Podcastinställningar")
                Button { Task { await refresh() } } label: {
                    if isRefreshing { ProgressView() }
                    else { Image(systemName: "arrow.clockwise").foregroundStyle(PoddyTheme.turquoise) }
                }
                .disabled(isRefreshing)
                .accessibilityLabel("Uppdatera podcast")
            }
        }
        .sheet(isPresented: $showingPodcastSettings) {
            PodcastSettingsView(subscription: subscription)
        }
        .sheet(item: $infoEpisode) { stored in
            EpisodeInformationSheet(episode: stored, onMarkPlayed: { markPlayed(stored) })
        }
        .confirmationDialog("Lägg avsnitt i lista", isPresented: Binding(
            get: { playlistEpisodeID != nil },
            set: { if !$0 { playlistEpisodeID = nil } }
        ), titleVisibility: .visible) {
            ForEach(playlists) { playlist in
                Button(playlist.name) { addToPlaylist(playlist) }
            }
            Button("Avbryt", role: .cancel) { playlistEpisodeID = nil }
        }
    }

    @ViewBuilder
    private var podcastHeader: some View {
                        HStack(alignment: .center, spacing: 17) {
                            artwork
                                .frame(width: 112, height: 112)
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                                .overlay(RoundedRectangle(cornerRadius: 18).stroke(PoddyTheme.separator.opacity(0.7), lineWidth: 1))
                            VStack(alignment: .leading, spacing: 8) {
                                Text(subscription.title)
                                    .font(PoddyTheme.titleFont(26))
                                    .tracking(-0.65)
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("\(episodes.count) AVSNITT")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(1.1)
                                    .foregroundStyle(PoddyTheme.accent)
                                subscriptionAction
                                if let refreshed = subscription.lastRefreshedAt {
                                    Text("Uppdaterad \(refreshed.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                            Spacer(minLength: 0)
                        }
    }

    private var subscriptionAction: some View {
        Button(role: .destructive) {
            showingUnsubscribeConfirmation = true
        } label: {
            Label("Avprenumerera", systemImage: "minus.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(PoddyTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(PoddyTheme.separator, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .confirmationDialog("Avsluta prenumerationen?", isPresented: $showingUnsubscribeConfirmation, titleVisibility: .visible) {
            Button("Avsluta prenumeration", role: .destructive) {
                onUnsubscribe()
                dismiss()
            }
            Button("Behåll prenumerationen", role: .cancel) {}
        } message: {
            Text("Podden tas bort från biblioteket och framtida uppdateringar stoppas. Din lyssningshistorik och sparade avsnitt behålls.")
        }
    }

    @ViewBuilder
    private var podcastDescription: some View {
                        if !subscription.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(RSSFeedParser.cleanHTML(subscription.summary))
                                    .font(.subheadline)
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .lineSpacing(3)
                                    .lineLimit(isDescriptionExpanded ? nil : 3)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button(isDescriptionExpanded ? "Visa mindre" : "Läs mer") {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        isDescriptionExpanded.toggle()
                                    }
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PoddyTheme.accent)
                                .buttonStyle(.plain)
                            }
                        }
    }

    @ViewBuilder
    private var libraryHeadingAndPicker: some View {
                        Text("AVSNITTSBIBLIOTEK")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .padding(.top, 2)
                        Picker("Avsnitt", selection: $selectedSection) {
                            Text("Aktiva (\(episodes.filter { $0.isInCurrent }.count))").tag("current")
                            Text("Alla (\(episodes.count))").tag("all")
                        }
                        .pickerStyle(.segmented)
    }

    private var orderedEpisodes: [StoredEpisode] {
        let source: [StoredEpisode]
        let sortOrder: String
        if selectedSection == "current" {
            source = episodes.filter { $0.isInCurrent }
            sortOrder = subscription.currentSortOrder
        } else {
            source = episodes
            sortOrder = subscription.allSortOrder
        }
        return source.sorted { leftEpisode, rightEpisode in
            let leftDate = leftEpisode.publishedAt ?? leftEpisode.firstSeenAt
            let rightDate = rightEpisode.publishedAt ?? rightEpisode.firstSeenAt
            if sortOrder == "oldest" {
                return leftDate < rightDate
            }
            return leftDate > rightDate
        }
    }

    @ViewBuilder
    private var episodeContent: some View {
                        if episodes.isEmpty {
                            PoddyEmptyState(symbol: "waveform", title: "Inga avsnitt ännu",
                                            message: "Uppdatera podcasten för att hämta de senaste avsnitten.")
                        } else if selectedSection == "current" && !episodes.contains(where: { $0.isInCurrent }) {
                            PoddyEmptyState(symbol: "tray", title: "Inga aktiva avsnitt",
                                            message: "Välj ett avsnitt under Alla med plusknappen för att lägga det bland dina aktiva avsnitt och i inkorgen.")
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(orderedEpisodes, id: \.stableID) { stored in
                                    HStack(spacing: 13) {
                                        episodeArtwork(stored.artworkURL)
                                            .opacity(stored.isInCurrent ? 1 : 0.58)
                                        Button {
                                            withAnimation(.snappy(duration: 0.2)) {
                                                expandedEpisodeID = expandedEpisodeID == stored.stableID ? nil : stored.stableID
                                            }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(stored.title).font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(stored.isInCurrent ? PoddyTheme.ink : PoddyTheme.secondaryInk).lineLimit(2)
                                                Text(stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Datum saknas")
                                                    .font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
                                                if let duration = stored.duration, duration > 0 {
                                                    Text(Int(duration / 60) > 0 ? "\(Int(duration / 60)) min" : "<1 min")
                                                        .font(.caption2).foregroundStyle(PoddyTheme.secondaryInk)
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .opacity(stored.isInCurrent ? 1 : 0.58)
                                        Button { infoEpisode = stored } label: {
                                            Image(systemName: "info.circle")
                                                .font(.system(size: 20, weight: .regular))
                                                .foregroundStyle(PoddyTheme.turquoise)
                                                .frame(width: 32, height: 38)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Information om \(stored.title)")
                                        Spacer(minLength: 2)
                                        if selectedSection == "current" || stored.isInCurrent {
                                            let episode = makeEpisode(stored)
                                            let isPlaying = isPlayingEpisode(episode)
                                            Button { onTogglePlayback(episode) } label: {
                                                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundStyle(.white).frame(width: 36, height: 36)
                                                    .background(PoddyTheme.accent, in: Circle())
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(episode.audioURL == nil)
                                            .accessibilityLabel(isPlaying ? "Pausa \(stored.title)" : "Spela \(stored.title)")
                                        }
                                        if selectedSection == "all" && stored.isInCurrent {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 19, weight: .semibold))
                                                .foregroundStyle(PoddyTheme.turquoise)
                                                .accessibilityLabel("Finns bland aktiva avsnitt")
                                        }
                                        if selectedSection == "all" && !stored.isInCurrent {
                                            Button { Task { await addToCurrent(stored) } } label: {
                                                Image(systemName: "plus.circle.fill")
                                                    .font(.system(size: 22, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.accent)
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(downloadingIDs.contains(stored.stableID))
                                            .accessibilityLabel("Lägg till bland aktiva och ladda ner")
                                        } else if selectedSection == "current" {
                                            Button {
                                                stored.isInInbox = false
                                                stored.isInCurrent = false
                                                stored.isAutomaticInboxEpisode = false
                                                EpisodeDownloadService.removeDownload(for: stored)
                                                for item in queuedItems where item.episodeID == stored.stableID {
                                                    modelContext.delete(item)
                                                }
                                                normalizeQueuePositions()
                                                try? modelContext.save()
                                            } label: {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 20, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.turquoise)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("Ta bort från aktiva och radera nedladdning")
                                            if hasValidDownload(stored) {
                                                Image(systemName: "arrow.down.circle.fill")
                                                    .font(.system(size: 17, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.turquoise)
                                                    .accessibilityLabel("Nedladdat")
                                            } else {
                                                Button { Task { await retryDownload(stored) } } label: {
                                                    Image(systemName: "arrow.down.circle")
                                                        .font(.system(size: 18, weight: .semibold))
                                                        .foregroundStyle(PoddyTheme.accent)
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(downloadingIDs.contains(stored.stableID) || stored.audioURL == nil)
                                                .accessibilityLabel("Försök ladda ner igen")
                                            }
                                            Button { addToQueue(stored) } label: {
                                                Image(systemName: isQueued(stored) ? "checkmark.circle.fill" : "text.line.first.and.arrowtriangle.forward")
                                                    .font(.system(size: 17, weight: .semibold))
                                                    .foregroundStyle(isQueued(stored) ? PoddyTheme.turquoise : PoddyTheme.secondaryInk)
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(isQueued(stored))
                                            .accessibilityLabel(isQueued(stored) ? "Finns redan i spelkön" : "Lägg i spelkön")
                                        }
                                    }
                                    .padding(.vertical, 12)
                                    .contentShape(Rectangle())
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(PoddyTheme.separator).frame(height: 1).padding(.leading, 70)
                                    }
                                    if expandedEpisodeID == stored.stableID {
                                        expandedEpisodeActions(for: stored)
                                    }
                                }
                            }
                        }
    }

    @ViewBuilder
    private func expandedEpisodeActions(for stored: StoredEpisode) -> some View {
        HStack(spacing: 0) {
            detailAction("play.fill", "Spela") { onPlay(makeEpisode(stored)) }
            detailAction(stored.isPlayed ? "arrow.uturn.backward.circle" : "checkmark.circle",
                         stored.isPlayed ? "Ospelat" : "Spelad") {
                markPlayed(stored)
            }
            if stored.isInCurrent {
                detailAction("text.line.first.and.arrowtriangle.forward", "Kö") { addToQueue(stored) }
                detailAction(
                    hasValidDownload(stored) ? "checkmark.circle.fill" : "arrow.down.to.line",
                    hasValidDownload(stored) ? "Nedladdad" : "Hämta"
                ) {
                    Task { await retryDownload(stored) }
                }
                detailAction(stored.isSaved ? "bookmark.fill" : "bookmark",
                             stored.isSaved ? "Sparat" : "Spara") {
                    stored.isSaved.toggle()
                    try? modelContext.save()
                }
                detailAction("text.badge.plus", "Spellista") {
                    playlistEpisodeID = stored.stableID
                }
                detailAction("archivebox", "Ta bort", destructive: true) {
                    stored.isInCurrent = false
                    stored.isInInbox = false
                    stored.isAutomaticInboxEpisode = false
                    EpisodeDownloadService.removeDownload(for: stored)
                    for item in queuedItems where item.episodeID == stored.stableID {
                        modelContext.delete(item)
                    }
                    normalizeQueuePositions()
                    try? modelContext.save()
                    expandedEpisodeID = nil
                }
            } else {
                detailAction("plus.circle.fill", "Lägg till") {
                    Task { await addToCurrent(stored) }
                }
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
            Rectangle().fill(PoddyTheme.separator).frame(height: 1)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    @ViewBuilder
    private var refreshStatus: some View {
                        if let refreshMessage {
                            Text(refreshMessage).font(.footnote).foregroundStyle(PoddyTheme.secondaryInk)
                        }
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

    private func detailAction(_ symbol: String, _ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(destructive ? Color.red : PoddyTheme.accent)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(destructive ? Color.red : PoddyTheme.secondaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var artwork: some View {
        PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: subscription.artworkURL, size: 112)
    }

    private var artworkFallback: some View {
        ZStack {
            PoddyTheme.subtleSurface
            Image(systemName: "waveform").font(.system(size: 34)).foregroundStyle(PoddyTheme.accent)
        }
    }

    private func episodeArtwork(_ rawURL: String?) -> some View {
        PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: rawURL, size: 58)
    }

    @MainActor private func addToCurrent(_ stored: StoredEpisode) async {
        guard !stored.isInCurrent else { return }
        downloadingIDs.insert(stored.stableID)
        defer { downloadingIDs.remove(stored.stableID) }
        do {
            try PodcastLibraryService.addToCurrent(stored, in: modelContext)
            if let path = stored.downloadedAudioPath, FileManager.default.fileExists(atPath: path) {
                refreshMessage = "Tillagt bland aktiva – redan nedladdat"
                return
            }
            if stored.downloadedAudioPath != nil {
                stored.downloadedAudioPath = nil
                stored.downloadedAt = nil
            }
            guard let rawURL = stored.audioURL, let url = URL(string: rawURL) else {
                refreshMessage = "Tillagt bland aktiva, men saknar ljudadress"
                return
            }
            let localURL = try await EpisodeDownloadService.download(from: url)
            // The user may remove the episode from Aktiva or unsubscribe while
            // the network request is running. Do not attach an orphaned download.
            guard stored.isInCurrent,
                  isStillSubscribed(to: stored) else {
                try? FileManager.default.removeItem(at: localURL)
                return
            }
            stored.downloadedAudioPath = localURL.path
            stored.downloadedAt = .now
            try modelContext.save()
            refreshMessage = "Nedladdat och tillagt bland aktiva"
        } catch {
            // Keep the episode active so the user can retry when Wi-Fi is available.
            refreshMessage = "Tillagt bland aktiva. " + error.localizedDescription
        }
    }
    @MainActor private func retryDownload(_ stored: StoredEpisode) async {
        guard let rawURL = stored.audioURL, let url = URL(string: rawURL),
              !downloadingIDs.contains(stored.stableID) else { return }
        downloadingIDs.insert(stored.stableID)
        defer { downloadingIDs.remove(stored.stableID) }
        do {
            let localURL = try await EpisodeDownloadService.download(from: url)
            guard stored.isInCurrent,
                  isStillSubscribed(to: stored) else {
                try? FileManager.default.removeItem(at: localURL)
                return
            }
            stored.downloadedAudioPath = localURL.path
            stored.downloadedAt = .now
            try modelContext.save()
            refreshMessage = "Nedladdningen är klar"
        } catch {
            refreshMessage = error.localizedDescription
        }
    }

    private func isStillSubscribed(to stored: StoredEpisode) -> Bool {
        let feedURL = stored.podcastFeedURL
        let descriptor = FetchDescriptor<PodcastSubscription>(
            predicate: #Predicate { $0.feedURL == feedURL }
        )
        guard let matches = try? modelContext.fetch(descriptor) else { return false }
        return !matches.isEmpty
    }

    private func markPlayed(_ stored: StoredEpisode) {
        stored.isPlayed.toggle()
        if stored.isPlayed {
            stored.isInInbox = false
            stored.isInCurrent = false
            stored.playbackPosition = 0
            EpisodeDownloadService.removeDownload(for: stored)
            for item in queuedItems where item.episodeID == stored.stableID {
                modelContext.delete(item)
            }
            normalizeQueuePositions()
        }
        try? modelContext.save()
    }

    private func hasValidDownload(_ stored: StoredEpisode) -> Bool {
        guard let path = stored.downloadedAudioPath else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    private func normalizeQueuePositions() {
        let remaining = (try? modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )) ?? []
        for (index, item) in remaining.enumerated() {
            item.position = index
        }
    }

    private func isQueued(_ stored: StoredEpisode) -> Bool {
        queuedItems.contains { $0.episodeID == stored.stableID }
    }

    private func addToQueue(_ stored: StoredEpisode) {
        guard stored.isInCurrent, !stored.isPlayed, !isQueued(stored) else { return }
        let nextPosition = (queuedItems.map(\.position).max() ?? -1) + 1
        modelContext.insert(QueuedEpisode(episodeID: stored.stableID, position: nextPosition))
        try? modelContext.save()
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        let localURL: URL? = stored.downloadedAudioPath.flatMap { path in
            FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        return Episode(
            persistentID: stored.stableID, podcast: stored.podcastTitle, title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0, artworkSymbol: "waveform", artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localURL ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed, isSaved: stored.isSaved, isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }

    @MainActor private func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            try await PodcastLibraryService.addOrRefresh(from: subscription.feedURL, in: modelContext)
            refreshMessage = "Podcasten är uppdaterad"
        } catch {
            // Keep the underlying network/parser error visible. A generic message
            // made feed-specific failures impossible to diagnose.
            refreshMessage = "Kunde inte uppdatera podcasten: \(error.localizedDescription)"
        }
    }
}


private struct AddPodcastView: View {
    let onAdd: (String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var feedURL = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("Lägg till podcast").font(PoddyTheme.titleFont(28)).foregroundStyle(PoddyTheme.ink)
                Text("Klistra in podcastens RSS-adress för att börja lyssna.")
                    .font(.subheadline).foregroundStyle(PoddyTheme.secondaryInk)
                TextField("https://exempel.se/podcast.rss", text: $feedURL)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(15).background(PoddyTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 14))
                Text("Hela avsnittsarkivet läggs till i biblioteket. Inga äldre avsnitt markeras som nya eller laddas ner automatiskt. Välj själv vilka avsnitt du vill lägga i inkorgen och hämta offline.")
                    .font(.subheadline)
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .padding(16)
                    .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 18))
                if let errorMessage { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
                Button { Task { await addFeed() } } label: {
                    HStack {
                        Spacer()
                        if isLoading { ProgressView().tint(.white) }
                        else { Text("Hämta podcast").fontWeight(.semibold) }
                        Spacer()
                    }.padding(15).foregroundStyle(.white).background(PoddyTheme.accent, in: Capsule())
                }.disabled(isLoading || feedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
            }.padding(22).background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Avbryt") { dismiss() } } }
        }
        .tint(PoddyTheme.accent)
    }

    @MainActor private func addFeed() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do { try await onAdd(feedURL); dismiss() }
        catch { errorMessage = error.localizedDescription }
    }
}


private struct EpisodeInformationSheet: View {
    let episode: StoredEpisode
    let onMarkPlayed: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text(episode.podcastTitle.uppercased())
                        .font(.system(size: 10, weight: .bold)).tracking(1.1)
                        .foregroundStyle(PoddyTheme.accent)
                    Text(episode.title)
                        .font(PoddyTheme.titleFont(25)).foregroundStyle(PoddyTheme.ink)
                    HStack(spacing: 12) {
                        if let date = episode.publishedAt {
                            Label(date.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
                        }
                        if let duration = episode.duration, duration > 0 {
                            Label("\(Int(duration / 60)) min", systemImage: "clock")
                        }
                    }
                    .font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
                    if !episode.summary.isEmpty {
                        Text(RSSFeedParser.cleanHTML(episode.summary))
                            .font(.body).foregroundStyle(PoddyTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Ingen avsnittsbeskrivning finns tillgänglig.")
                            .font(.subheadline).foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    Button {
                        onMarkPlayed()
                        dismiss()
                    } label: {
                        Label(episode.isPlayed ? "Markera som ospelad" : "Markera som spelad",
                              systemImage: episode.isPlayed ? "arrow.uturn.backward.circle" : "checkmark.circle")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 15)
                            .background(PoddyTheme.accent, in: Capsule())
                    }
                }
                .padding(22)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .navigationTitle("Avsnittsinformation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Stäng") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
