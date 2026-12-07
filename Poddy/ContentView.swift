import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    @State private var isRefreshingFeeds = false
    @State private var selectedEpisode: Episode?
    @State private var selectedTab = 0
    @State private var discoverResetToken = 0
    @State private var homeResetToken = 0
    @State private var showingPlayer = false
    @State private var isMiniPlayerHidden = false
    @State private var lastSavedPosition: TimeInterval = 0
    @AppStorage("poddy.activeEpisodeID") private var persistedActiveEpisodeID = ""
    @AppStorage("poddy.lastPlaybackPosition") private var persistedPlaybackPosition = 0.0
    @AppStorage("poddy.defaultIntroSkipSeconds") private var defaultIntroSkipSeconds = 0.0
    @AppStorage("poddy.defaultOutroSkipSeconds") private var defaultOutroSkipSeconds = 0.0
    @AppStorage("poddy.automaticDownloadDefaultsMigrated") private var automaticDownloadDefaultsMigrated = false
    @StateObject private var playback = AudioPlaybackController()

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch selectedTab {
                case 0: HomeView(
                    onPlay: play,
                    resetToken: homeResetToken,
                    onOpenInbox: { selectedTab = 1 },
                    onOpenLibrary: { selectedTab = 3 },
                    isPlayingEpisode: { episode in
                        selectedEpisode?.persistentID == episode.persistentID && playback.isPlaying
                    },
                    onTogglePlayback: { episode in
                        if selectedEpisode?.persistentID == episode.persistentID {
                            playback.togglePlayback()
                        } else {
                            play(episode)
                        }
                    }
                )
                case 1: InboxView(
                    onPlay: play,
                    isPlayingEpisode: { episode in
                        selectedEpisode?.persistentID == episode.persistentID && playback.isPlaying
                    },
                    onTogglePlayback: { episode in
                        if selectedEpisode?.persistentID == episode.persistentID {
                            playback.togglePlayback()
                        } else {
                            play(episode)
                        }
                    }
                )
                case 2: DiscoverView(onAddPodcast: addPodcastFromDirectory, onPlay: play, resetToken: discoverResetToken)
                case 3: LibraryView(
                    onPlay: play,
                    isPlayingEpisode: { episode in
                        selectedEpisode?.persistentID == episode.persistentID && playback.isPlaying
                    },
                    onTogglePlayback: { episode in
                        if selectedEpisode?.persistentID == episode.persistentID {
                            playback.togglePlayback()
                        } else {
                            play(episode)
                        }
                    }
                )
                default: QueueView(onPlay: play)
                }
            }
            customTabBar
        }
        .tint(PoddyTheme.accent)
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let selectedEpisode, (!isMiniPlayerHidden || playback.isPlaying) {
                MiniPlayerView(episode: selectedEpisode, playback: playback, onOpen: { showingPlayer = true }, onDismiss: {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        isMiniPlayerHidden = true
                    }
                })
                .padding(.horizontal, 12)
                .padding(.bottom, 62)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.9), value: isMiniPlayerHidden)
        .fullScreenCover(isPresented: $showingPlayer) {
            if let selectedEpisode {
                NowPlayingView(episode: selectedEpisode, playback: playback)
                    .preferredColorScheme(.dark)
            }
        }
        .onChange(of: playback.currentTime) { _, time in persistPlaybackPosition(time, force: false) }
        .onChange(of: playback.isPlaying) { _, isPlaying in
            if !isPlaying { persistPlaybackPosition(playback.currentTime, force: true) }
        }
        .onChange(of: playback.playbackFinishedCount) { _, _ in
            persistPlaybackPosition(playback.currentTime, force: true)
            markCurrentEpisodePlayed()
            persistedActiveEpisodeID = ""
            persistedPlaybackPosition = 0
            let stopAfterEpisode = playback.consumeQueueStopAfterCurrentEpisode()
            if !stopAfterEpisode { playNextQueuedEpisode() }
        }
        .task {
            restorePlaybackSessionIfNeeded()
            await migrateAutomaticDownloadDefaultsIfNeeded()
            await refreshSubscribedFeedsIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await refreshSubscribedFeedsIfNeeded() }
        }
    }

    /// Automatic downloads are enabled by default for existing libraries as
    /// well as newly added podcasts. Run once so older subscriptions created
    /// before this default existed receive the same behaviour.
    @MainActor private func migrateAutomaticDownloadDefaultsIfNeeded() async {
        guard !automaticDownloadDefaultsMigrated else { return }
        for subscription in subscriptions {
            subscription.automaticDownloadsEnabled = true
        }
        try? modelContext.save()
        automaticDownloadDefaultsMigrated = true

        // Queue pending audio transfers without blocking launch or the first RSS refresh.
        for subscription in subscriptions {
            PodcastLibraryService.schedulePendingAutomaticDownloads(
                for: subscription,
                in: modelContext
            )
        }
    }

    /// Refresh subscribed RSS feeds automatically on launch and when the app
    /// returns to the foreground. A per-subscription timestamp avoids repeatedly
    /// downloading the same feeds during frequent app switches.
    @MainActor private func refreshSubscribedFeedsIfNeeded() async {
        guard !isRefreshingFeeds else { return }
        let now = Date()
        let minimumInterval: TimeInterval = 30 * 60
        let feedsToRefresh = subscriptions.filter { subscription in
            guard let lastRefresh = subscription.lastRefreshedAt else { return true }
            return now.timeIntervalSince(lastRefresh) >= minimumInterval
        }
        guard !feedsToRefresh.isEmpty else { return }

        isRefreshingFeeds = true
        defer { isRefreshingFeeds = false }

        // Refresh a small batch concurrently so slow hosts do not make startup
        // wait for every preceding podcast. SwiftData writes remain serialized
        // by PodcastLibraryService's MainActor isolation.
        let feedURLs = feedsToRefresh.map(\.feedURL)
        let maximumConcurrentRefreshes = 6
        await withTaskGroup(of: Void.self) { group in
            var nextIndex = 0
            for _ in 0..<min(maximumConcurrentRefreshes, feedURLs.count) {
                let feedURL = feedURLs[nextIndex]
                nextIndex += 1
                group.addTask {
                    try? await PodcastLibraryService.addOrRefresh(
                        from: feedURL,
                        in: modelContext
                    )
                }
            }

            for await _ in group {
                if nextIndex < feedURLs.count {
                    let feedURL = feedURLs[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        try? await PodcastLibraryService.addOrRefresh(
                            from: feedURL,
                            in: modelContext
                        )
                    }
                }
            }
        }
    }

    private var customTabBar: some View {
        HStack(spacing: 0) {
            tabButton("Hem", symbol: "house.fill", index: 0)
            tabButton("Inkorg", symbol: "tray.full", index: 1)
            tabButton("Upptäck", symbol: "safari", index: 2)
            tabButton("Bibliotek", symbol: "books.vertical", index: 3)
            tabButton("Kö", symbol: "text.line.first.and.arrowtriangle.forward", index: 4)
        }
        .padding(.top, 9)
        .padding(.bottom, 5)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Rectangle().fill(PoddyTheme.separator).frame(height: 0.7) }
    }

    private func tabButton(_ title: String, symbol: String, index: Int) -> some View {
        Button {
            if index == 0 {
                // The home tab can contain pushed screens (for example the
                // notification inbox). Tapping Home must always return to root.
                homeResetToken += 1
                selectedTab = 0
            } else if selectedTab == index {
                if index == 2 { discoverResetToken += 1 }
            } else {
                selectedTab = index
                if index == 2 { discoverResetToken += 1 }
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: selectedTab == index ? .semibold : .regular))
                    .frame(height: 25)
                Text(title)
                    .font(.system(size: 10, weight: selectedTab == index ? .semibold : .medium))
            }
            .foregroundStyle(selectedTab == index ? PoddyTheme.accent : PoddyTheme.secondaryInk)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selectedTab == index ? .isSelected : [])
    }

    @MainActor private func addPodcastFromDirectory(_ feedURL: String) async throws {
        try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
    }

    private func play(_ episode: Episode) {
        guard let url = episode.audioURL else { return }

        // Save the outgoing episode before changing selectedEpisode. Otherwise
        // the next currentTime observation can be written to the newly selected episode.
        if let outgoing = selectedEpisode,
           outgoing.persistentID != episode.persistentID,
           let stored = storedEpisode(for: outgoing),
           !stored.isPlayed {
            persistPlaybackPosition(playback.currentTime, force: true)
        }

        selectedEpisode = episode
        if let id = episode.persistentID { persistedActiveEpisodeID = id }
        isMiniPlayerHidden = false
        removeFromQueue(episode)
        if let stored = storedEpisode(for: episode) {
            // Replaying an item from history makes it active again, but does not
            // put it back in the inbox because playback has already started.
            if stored.isPlayed {
                stored.isPlayed = false
                stored.playbackPosition = 0
            }
            // Explicit playback from a playlist or archive activates the episode.
            // Keep inbox membership until the listener marks it played or archives it.
            stored.isInCurrent = true
            try? modelContext.save()
        }
        let stored = storedEpisode(for: episode)
        let startAt = stored?.playbackPosition ?? 0
        lastSavedPosition = startAt
        let feedURL = stored?.podcastFeedURL
        let subscription: PodcastSubscription? = {
            guard let feedURL else { return nil }
            let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
            return try? modelContext.fetch(descriptor).first
        }()
        playback.load(
            url: url,
            title: episode.title,
            artist: episode.podcast,
            artworkURL: episode.artworkURL,
            startAt: startAt,
            introSkipSeconds: subscription?.usesGlobalPlaybackSkips == false ? subscription!.introSkipSeconds : defaultIntroSkipSeconds,
            outroSkipSeconds: subscription?.usesGlobalPlaybackSkips == false ? subscription!.outroSkipSeconds : defaultOutroSkipSeconds
        )
    }

    private func removeFromQueue(_ episode: Episode) {
        guard let persistentID = episode.persistentID else { return }
        let descriptor = FetchDescriptor<QueuedEpisode>(predicate: #Predicate { $0.episodeID == persistentID })
        let queuedItems = (try? modelContext.fetch(descriptor)) ?? []
        guard !queuedItems.isEmpty else { return }
        // Remove every matching record so an old duplicate can never replay later.
        for queued in queuedItems {
            modelContext.delete(queued)
        }
        normalizeQueuePositions()
        try? modelContext.save()
    }

    private func normalizeQueuePositions() {
        let remaining = (try? modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )) ?? []
        for (index, item) in remaining.enumerated() {
            item.position = index
        }
    }

    private func markCurrentEpisodePlayed() {
        guard let episode = selectedEpisode, let stored = storedEpisode(for: episode) else { return }
        stored.isPlayed = true
        stored.lastListenedAt = .now
        stored.isInInbox = false
        stored.playbackPosition = 0
        let feedURL = stored.podcastFeedURL
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        if let subscription = try? modelContext.fetch(descriptor).first,
           subscription.effectiveDeleteAfterListening, !stored.isSaved {
            EpisodeDownloadService.removeDownload(for: stored)
        }
        try? modelContext.save()
    }

    private func playNextQueuedEpisode() {
        let descriptor = FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\QueuedEpisode.position, order: .forward)])
        while let next = (try? modelContext.fetch(descriptor))?.first {
            let episodeID = next.episodeID
            modelContext.delete(next)
            normalizeQueuePositions()
            try? modelContext.save()
            let episodeDescriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == episodeID })
            guard let stored = try? modelContext.fetch(episodeDescriptor).first else { continue }
            // Queue membership is only valid while an episode remains explicitly active.
            // Re-check at playback time because its state may have changed after enqueueing.
            guard stored.isInCurrent, !stored.isPlayed else { continue }
            let episode = makeEpisode(stored)
            guard episode.audioURL != nil else { continue }
            play(episode)
            return
        }
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        Episode(
            persistentID: stored.stableID, podcast: stored.podcastTitle, title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0, artworkSymbol: "waveform", artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localAudioURL(for: stored) ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed, isSaved: stored.isSaved, isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }

    private func storedEpisode(for episode: Episode) -> StoredEpisode? {
        guard let persistentID = episode.persistentID else { return nil }
        let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == persistentID })
        return try? modelContext.fetch(descriptor).first
    }

    private func persistPlaybackPosition(_ time: TimeInterval, force: Bool) {
        guard time.isFinite else { return }
        let nonNegativeTime = max(0, time)
        let safeTime = playback.duration.isFinite && playback.duration > 0
            ? min(nonNegativeTime, playback.duration)
            : nonNegativeTime
        guard force || abs(safeTime - lastSavedPosition) >= 5 else { return }
        guard let episode = selectedEpisode, let stored = storedEpisode(for: episode) else { return }
        stored.playbackPosition = safeTime
        stored.lastListenedAt = .now
        lastSavedPosition = safeTime
        persistedPlaybackPosition = safeTime
        try? modelContext.save()
    }

    /// Restore the selected episode after iOS has recreated the app process.
    /// Restore the mini-player paused; never unexpectedly start audio on launch.
    @MainActor private func restorePlaybackSessionIfNeeded() {
        guard case nil = selectedEpisode,
              !persistedActiveEpisodeID.isEmpty else { return }
        let id = persistedActiveEpisodeID
        let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == id })
        guard let stored = try? modelContext.fetch(descriptor).first else {
            persistedActiveEpisodeID = ""
            persistedPlaybackPosition = 0
            return
        }
        let episode = makeEpisode(stored)
        guard let url = episode.audioURL else {
            persistedActiveEpisodeID = ""
            persistedPlaybackPosition = 0
            return
        }
        // Local downloads must still exist; remote feed URLs are valid playback
        // sources even though FileManager.fileExists(atPath:) is false for them.
        let hasPlayableSource = url.isFileURL
            ? FileManager.default.fileExists(atPath: url.path)
            : (url.scheme == "https" || url.scheme == "http")
        guard hasPlayableSource else {
            persistedActiveEpisodeID = ""
            persistedPlaybackPosition = 0
            return
        }
        selectedEpisode = episode
        isMiniPlayerHidden = false
        lastSavedPosition = max(0, persistedPlaybackPosition)
        playback.load(url: url, title: episode.title, artist: episode.podcast,
                      artworkURL: episode.artworkURL,
                      startAt: lastSavedPosition, autoplay: false)
    }
}



private struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    let onPlay: (Episode) -> Void
    let resetToken: Int
    let onOpenInbox: () -> Void
    let onOpenLibrary: () -> Void
    let isPlayingEpisode: (Episode) -> Bool
    let onTogglePlayback: (Episode) -> Void
    @Query(
        filter: #Predicate<StoredEpisode> { $0.isInInbox || $0.isInCurrent },
        sort: \StoredEpisode.firstSeenAt,
        order: .reverse
    ) private var allEpisodes: [StoredEpisode]
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    @Query(sort: \QueuedEpisode.position, order: .forward) private var queue: [QueuedEpisode]
    @State private var isFeaturedDescriptionExpanded = false
    @State private var expandedHomeEpisodeID: String?
    private var inbox: [StoredEpisode] { allEpisodes.filter { $0.isInInbox && !$0.isPlayed } }
    private var unreadNotificationCount: Int {
        inbox.filter { !$0.isNotificationRead }.count
    }
    private var inProgress: [StoredEpisode] {
        allEpisodes.filter { $0.isInCurrent && !$0.isPlayed && $0.playbackPosition > 5 }
            .sorted { $0.firstSeenAt > $1.firstSeenAt }
    }
    private var featured: StoredEpisode? {
        inbox.first ?? inProgress.first ?? allEpisodes.first(where: { $0.isInCurrent && !$0.isPlayed })
    }
    private var upcomingQueue: [StoredEpisode] {
        queue.compactMap { queued in
            allEpisodes.first(where: {
                $0.stableID == queued.episodeID && $0.isInCurrent && !$0.isPlayed
            })
        }
    }
    private var featuredPodcastDescription: String {
        guard let featured else { return "" }
        return subscriptions.first(where: { $0.feedURL == featured.podcastFeedURL })?.summary ?? ""
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    header

                    if let featured {
                        ZStack(alignment: .bottomLeading) {
                                GeometryReader { proxy in
                                    PodcastArtwork(symbol: "waveform", tint: "charcoal", artworkURL: featured.artworkURL, size: proxy.size.width)
                                        .frame(width: proxy.size.width, height: proxy.size.height)
                                        .clipped()
                                }
                                .frame(height: 218)
                                .clipped()
                                LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .center, endPoint: .bottom)
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(featured.isInInbox ? "I INKORGEN" : (featured.playbackPosition > 5 && !featured.isPlayed ? "FORTSÄTT LYSSNA" : "AKTIVT AVSNITT"))
                                        .font(.system(size: 10, weight: .heavy))
                                        .tracking(1)
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(PoddyTheme.accent, in: Capsule())
                                    Text(featured.title)
                                        .font(.system(size: 23, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white).lineLimit(2)
                                    Text(featured.podcastTitle)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.85))
                                    if !featuredPodcastDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(featuredPodcastDescription)
                                                .font(.system(size: 11, weight: .regular))
                                                .foregroundStyle(.white.opacity(0.82))
                                                .lineLimit(isFeaturedDescriptionExpanded ? nil : 2)
                                                .fixedSize(horizontal: false, vertical: true)
                                            Button(isFeaturedDescriptionExpanded ? "Visa mindre" : "Läs mer") {
                                                withAnimation(.easeInOut(duration: 0.18)) {
                                                    isFeaturedDescriptionExpanded.toggle()
                                                }
                                            }
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .padding(18)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .overlay(alignment: .bottomTrailing) {
                                let featuredEpisode = makeEpisode(featured)
                                let featuredIsPlaying = isPlayingEpisode(featuredEpisode)
                                Button { onTogglePlayback(featuredEpisode) } label: {
                                    Image(systemName: featuredIsPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 46, height: 46)
                                        .background(PoddyTheme.accent, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .padding(17)
                                .accessibilityLabel(featuredIsPlaying ? "Pausa \(featured.title)" : "Spela \(featured.title)")
                            }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Fortsätt lyssna")
                                .font(.system(size: 21, weight: .bold, design: .rounded))
                                .foregroundStyle(PoddyTheme.ink)
                            Spacer()
                            if !inProgress.isEmpty {
                                Text("\(inProgress.count) pågående")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .monospacedDigit()
                            }
                        }

                        if inProgress.isEmpty {
                            HStack(spacing: 12) {
                                Image(systemName: "headphones")
                                    .font(.system(size: 21, weight: .medium))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .frame(width: 54, height: 54)
                                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 15))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Redo när du är det")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text("Dina påbörjade avsnitt visas här.")
                                        .font(.system(size: 12))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 5)
                        } else {
                            ForEach(inProgress.prefix(3)) { stored in
                                VStack(spacing: 0) {
                                    HStack(spacing: 12) {
                                        PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: stored.artworkURL, size: 58)
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                expandedHomeEpisodeID = expandedHomeEpisodeID == stored.stableID ? nil : stored.stableID
                                            }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(stored.podcastTitle)
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.ink).lineLimit(1)
                                                Text(stored.title)
                                                    .font(.system(size: 13, weight: .medium))
                                                    .foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                                                HStack(spacing: 8) {
                                                    GeometryReader { proxy in
                                                        ZStack(alignment: .leading) {
                                                            Capsule().fill(PoddyTheme.separator)
                                                            Capsule().fill(PoddyTheme.accent)
                                                                .frame(width: proxy.size.width * min(1, max(0, stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0)))
                                                        }
                                                    }
                                                    .frame(height: 4)
                                                    if let duration = stored.duration, duration > 0 {
                                                        Text("\(Int(max(0, duration - stored.playbackPosition) / 60)) min kvar")
                                                            .font(.system(size: 10, weight: .medium))
                                                            .foregroundStyle(PoddyTheme.secondaryInk)
                                                            .fixedSize()
                                                    }
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        let rowEpisode = makeEpisode(stored)
                                        let rowIsPlaying = isPlayingEpisode(rowEpisode)
                                        Button { onTogglePlayback(rowEpisode) } label: {
                                            Image(systemName: rowIsPlaying ? "pause.circle.fill" : "play.circle.fill")
                                                .font(.system(size: 28))
                                                .foregroundStyle(PoddyTheme.accent)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(rowIsPlaying ? "Pausa \(stored.title)" : "Spela \(stored.title)")
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                expandedHomeEpisodeID = expandedHomeEpisodeID == stored.stableID ? nil : stored.stableID
                                            }
                                        } label: {
                                            Image(systemName: expandedHomeEpisodeID == stored.stableID ? "chevron.up" : "ellipsis")
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(PoddyTheme.secondaryInk)
                                                .frame(width: 26, height: 38)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Visa val för \(stored.title)")
                                    }
                                    .padding(.vertical, 7)
                                    if expandedHomeEpisodeID == stored.stableID {
                                        HStack(spacing: 0) {
                                            homeEpisodeAction(isPlayingEpisode(makeEpisode(stored)) ? "pause.fill" : "play.fill", isPlayingEpisode(makeEpisode(stored)) ? "Pausa" : "Spela") { onTogglePlayback(makeEpisode(stored)) }
                                            homeEpisodeAction("text.line.first.and.arrowtriangle.forward", "Kö") { addToQueue(stored) }
                                            homeEpisodeAction(stored.isSaved ? "bookmark.fill" : "bookmark", stored.isSaved ? "Sparat" : "Spara") { toggleSaved(stored) }
                                            homeEpisodeAction(stored.isPlayed ? "arrow.uturn.backward.circle" : "checkmark.circle", stored.isPlayed ? "Ospelat" : "Spelad") {
                                                stored.isPlayed.toggle()
                                                if stored.isPlayed { stored.isInCurrent = false; stored.isInInbox = false; stored.playbackPosition = 0 }
                                                try? modelContext.save()
                                            }
                                            homeEpisodeAction("archivebox", "Arkivera", destructive: true) { archive(stored) }
                                        }
                                        .padding(.vertical, 9)
                                        .overlay(alignment: .top) { Rectangle().fill(PoddyTheme.separator).frame(height: 1) }
                                    }
                                }
                            }
                        }
                    }

                    if !upcomingQueue.isEmpty {
                        VStack(alignment: .leading, spacing: 11) {
                            HStack(alignment: .firstTextBaseline) {
                                Text("Nästa i kön")
                                    .font(.system(size: 19, weight: .bold, design: .rounded))
                                    .foregroundStyle(PoddyTheme.ink)
                                Spacer()
                                Text("\(upcomingQueue.count) avsnitt")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .monospacedDigit()
                            }

                            ForEach(upcomingQueue.prefix(2)) { stored in
                                    Button { onPlay(makeEpisode(stored)) } label: {
                                        HStack(spacing: 11) {
                                            PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: stored.artworkURL, size: 46)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(stored.podcastTitle)
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                                    .lineLimit(1)
                                                Text(stored.title)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.ink)
                                                    .lineLimit(1)
                                            }
                                            Spacer(minLength: 4)
                                            Image(systemName: "play.circle.fill")
                                                .font(.system(size: 24))
                                                .foregroundStyle(PoddyTheme.accent)
                                        }
                                        .padding(10)
                                        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                            }
                        }
                    }

                    if !inbox.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("I inkorgen")
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                    .foregroundStyle(PoddyTheme.ink)
                                Spacer()
                                Button(action: onOpenInbox) {
                                    Text("Visa alla")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.accent)
                                }
                                .buttonStyle(.plain)
                            }
                            ForEach(inbox.prefix(3)) { stored in
                                Button { onPlay(makeEpisode(stored)) } label: {
                                    HStack(spacing: 11) {
                                        PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: stored.artworkURL, size: 48)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(stored.podcastTitle).font(.system(size: 12, weight: .semibold)).foregroundStyle(PoddyTheme.ink)
                                            Text(stored.title).font(.system(size: 12)).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        Menu {
                                            Button { onPlay(makeEpisode(stored)) } label: {
                                                Label("Spela", systemImage: "play.fill")
                                            }
                                            Button { addToQueue(stored) } label: {
                                                Label("Lägg i kön", systemImage: "text.line.first.and.arrowtriangle.forward")
                                            }
                                            Button { toggleSaved(stored) } label: {
                                                Label(stored.isSaved ? "Ta bort från sparade" : "Spara avsnitt", systemImage: stored.isSaved ? "bookmark.slash" : "bookmark")
                                            }
                                            Button { archive(stored) } label: {
                                                Label("Arkivera", systemImage: "archivebox")
                                            }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.system(size: 17, weight: .semibold))
                                                .foregroundStyle(PoddyTheme.secondaryInk)
                                                .frame(width: 34, height: 40)
                                                .contentShape(Rectangle())
                                        }
                                        .accessibilityLabel("Fler alternativ för \(stored.title)")
                                        Button { onPlay(makeEpisode(stored)) } label: {
                                            Image(systemName: "play.circle.fill")
                                                .font(.system(size: 25))
                                                .foregroundStyle(PoddyTheme.accent)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.vertical, 5)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Button(action: onOpenLibrary) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("DINA PODDAR").font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(PoddyTheme.secondaryInk)
                                Text("\(subscriptions.count) prenumerationer")
                                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(PoddyTheme.ink)
                            }
                            Spacer()
                            Image(systemName: "arrow.right").foregroundStyle(PoddyTheme.accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 34)
                .frame(maxWidth: .infinity)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            // Keep startup interaction responsive. Feed refresh remains available
            // from the library; importing large archives here can block SwiftData
            // work on the main actor while the home screen is opening.
        }
        // Reset the NavigationStack itself, not just its root ScrollView, so
        // selecting Home also clears any pushed notification/detail destination.
        .id(resetToken)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    PoddyMascotView(pose: .newPodcasts, size: 82)
                    Text("PODDY")
                        .font(.system(size: 14, weight: .heavy, design: .rounded))
                        .tracking(2.0)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Hej Niklas 👋")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .tracking(-0.85)
                        .foregroundStyle(PoddyTheme.ink)
                    Text("Dags för något riktigt bra att lyssna på.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                NavigationLink { MoreView(onPlay: onPlay) } label: {
                    Circle()
                        .fill(PoddyTheme.surface)
                        .overlay(Circle().strokeBorder(PoddyTheme.separator, lineWidth: 1))
                        .frame(width: 42, height: 42)
                        .overlay {
                            Image(systemName: "gearshape")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(PoddyTheme.ink)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Inställningar och mer")

                NavigationLink { EpisodeNotificationsView(onPlay: onPlay) } label: {
                    ZStack(alignment: .topTrailing) {
                        Circle()
                            .fill(PoddyTheme.surface)
                            .overlay(Circle().strokeBorder(PoddyTheme.separator, lineWidth: 1))
                            .frame(width: 46, height: 46)
                            .overlay {
                                Image(systemName: "bell")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                            }
                        if unreadNotificationCount > 0 {
                            Text(unreadNotificationCount > 99 ? "99+" : "\(unreadNotificationCount)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 3)
                                .background(PoddyTheme.accent, in: Capsule())
                                .offset(x: 8, y: -5)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Öppna notiser för nya avsnitt")
            }
        }
        .padding(.top, 2)
    }

    private func homeEpisodeAction(_ symbol: String, _ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(destructive ? Color.red : PoddyTheme.accent)
                Text(title).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(destructive ? Color.red : PoddyTheme.secondaryInk)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func addToQueue(_ stored: StoredEpisode) {
        guard stored.isInCurrent, !stored.isPlayed else { return }
        let episodeID = stored.stableID
        let descriptor = FetchDescriptor<QueuedEpisode>(predicate: #Predicate { $0.episodeID == episodeID })
        guard (try? modelContext.fetch(descriptor).isEmpty) == true else { return }
        let queued = (try? modelContext.fetch(FetchDescriptor<QueuedEpisode>())) ?? []
        let nextPosition = (queued.map(\.position).max() ?? -1) + 1
        modelContext.insert(QueuedEpisode(episodeID: episodeID, position: nextPosition))
        stored.isInInbox = false
        try? modelContext.save()
    }

    private func toggleSaved(_ stored: StoredEpisode) {
        stored.isSaved.toggle()
        if stored.isSaved { stored.isInInbox = false }
        try? modelContext.save()
    }

    private func archive(_ stored: StoredEpisode) {
        stored.isInInbox = false
        try? modelContext.save()
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        Episode(
            persistentID: stored.stableID, podcast: stored.podcastTitle, title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0, artworkSymbol: "waveform", artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localAudioURL(for: stored) ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed, isSaved: stored.isSaved, isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }
}
private struct DiscoverView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let onAddPodcast: (String) async throws -> Void
    let onPlay: (Episode) -> Void
    let resetToken: Int
    @State private var query = ""
    @State private var results: [PodcastDirectoryResult] = []
    @State private var isSearching = false
    @State private var addingID: Int?
    @State private var message: String?
    @State private var activeSearchID = UUID()
    @State private var selectedResult: PodcastDirectoryResult?
    @State private var selectedCategory: String?
    @State private var popularPodcasts: [ApplePodcastChartItem] = []
    @State private var newPodcasts: [ApplePodcastChartItem] = []
    @State private var personalizedPodcastRecommendations: [PodcastDirectoryResult] = []
    @State private var personalizedPodcastReasons: [Int: String] = [:]
    @State private var isLoadingPersonalizedPodcasts = false
    @State private var personalizedRecommendationsFailed = false
    @State private var personalizedRequestID = UUID()
    @State private var isLoadingCharts = false
    @State private var lastChartsRefresh: Date?
    @Query(
        filter: #Predicate<StoredEpisode> { $0.isPlayed || $0.playbackPosition >= 60 },
        sort: \StoredEpisode.firstSeenAt,
        order: .reverse
    ) private var listeningHistory: [StoredEpisode]
    @Query private var subscriptions: [PodcastSubscription]

    /// Normalize only URL components that are case-insensitive or non-identifying.
    /// Keep the path and query intact because podcast hosts may use them to identify a feed.
    private func normalizedFeedIdentity(_ rawURL: String) -> String {
        guard var components = URLComponents(string: rawURL) else { return rawURL }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        components.fragment = nil
        return components.string ?? rawURL
    }

    private func isSubscribed(_ result: PodcastDirectoryResult) -> Bool {
        guard let feedURL = result.usableFeedURL else { return false }
        let identity = normalizedFeedIdentity(feedURL)
        return subscriptions.contains { normalizedFeedIdentity($0.feedURL) == identity }
    }
    private var visibleResults: [PodcastDirectoryResult] { results }
    /// A feed-level signature catches subscription replacement as well as count changes.
    private var subscriptionSignature: String {
        subscriptions.map(\.feedURL).sorted().joined(separator: "|")
    }
    /// Hide a recommendation immediately if its feed has entered the library,
    /// even before the asynchronous recommendation refresh completes.
    private var visiblePersonalizedRecommendations: [PodcastDirectoryResult] {
        personalizedPodcastRecommendations.filter { !isSubscribed($0) }
    }

    /// Score a bounded sample of listened episodes. The archive itself remains untouched.
    /// Prefer actual playback time; use firstSeenAt only for legacy records without it.
    private var boundedListeningSample: [StoredEpisode] {
        listeningHistory
            .sorted {
                let leftDate = $0.lastListenedAt ?? $0.firstSeenAt
                let rightDate = $1.lastListenedAt ?? $1.firstSeenAt
                if leftDate != rightDate { return leftDate > rightDate }
                // A stable tie-break keeps the sample and its refresh signature deterministic.
                return $0.stableID < $1.stableID
            }
            .prefix(200)
            .map { $0 }
    }

    /// Changes only when a meaningful listening milestone is reached. This avoids
    /// re-querying the podcast catalogue for every small playback-position update.
    private var listeningHistorySignature: String {
        boundedListeningSample.map { episode in
            let duration = max(episode.duration ?? 0, 1)
            let progress = min(4, max(0, Int((episode.playbackPosition / duration * 4).rounded(.down))))
            // Feed metadata can change the topic match even when playback state does not.
            // Include the text used by the matcher, while deliberately excluding exact
            // timestamps and raw playback seconds to avoid refreshes on every position save.
            let feedIdentity = normalizedFeedIdentity(episode.podcastFeedURL)
            return "\(episode.stableID):\(feedIdentity):\(episode.isPlayed ? 1 : 0):\(progress):\(episode.podcastTitle):\(episode.title):\(episode.summary)"
        }
        .joined(separator: "|")
    }

    private func normalizedTokens(_ value: String) -> [String] {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Match complete words/phrases. This prevents short terms such as "AI"
    /// from matching unrelated text in words like "familj" or "mail".
    /// Stronger evidence comes from specific phrases and multiple distinct topic terms.
    private func topicMatchStrength(_ tokens: [String], keywords: [String]) -> Double {
        var matchedKeywords = 0
        var phraseMatches = 0

        for keyword in keywords {
            let phrase = normalizedTokens(keyword)
            guard !phrase.isEmpty, phrase.count <= tokens.count else { continue }
            let matches: Bool
            if phrase.count == 1 {
                matches = tokens.contains(phrase[0])
            } else {
                matches = (0...(tokens.count - phrase.count)).contains { start in
                    tokens[start..<(start + phrase.count)].elementsEqual(phrase)
                }
            }
            if matches {
                matchedKeywords += 1
                if phrase.count > 1 { phraseMatches += 1 }
            }
        }

        guard matchedKeywords > 0 else { return 0 }
        return min(2.4, 1.0 + Double(matchedKeywords - 1) * 0.35 + Double(phraseMatches) * 0.45)
    }

    private var personalizedSuggestions: [(title: String, query: String, detail: String, podcastCount: Int, episodeCount: Int)] {
        let listened = boundedListeningSample
        guard listened.count >= 3 else { return [] }

        let candidates: [(String, String, [String])] = [
            ("True Crime", "true crime", ["true crime", "krim", "mord", "brott", "rättegång", "polis", "utredning"]),
            ("Historia", "historia", ["historia", "historisk", "viking", "romarriket", "andra världskriget", "medeltiden"]),
            ("Samhälle", "samhälle", ["samhälle", "politik", "nyheter", "debatt", "omvärld", "granskning", "riksdag", "ekonomi"]),
            ("Vetenskap", "vetenskap", ["vetenskap", "forskning", "science", "rymden", "psykologi", "biologi", "fysik"]),
            ("Teknik", "teknik", ["teknik", "teknologi", "digitalisering", "artificiell intelligens", "ai", "apple", "dator"]),
            ("Hälsa", "hälsa", ["hälsa", "träning", "meditation", "välmående", "kost", "motion", "sömn"]),
            ("Sport", "sport", ["sport", "fotboll", "hockey", "ishockey", "idrott", "allsvenskan", "basket", "tennis", "motorsport"]),
            ("Humor", "humor", ["humor", "komedi", "standup", "satir", "skämt", "improvisation"])
        ]

        let scored = candidates.compactMap { candidate -> (title: String, query: String, score: Double, podcastCount: Int, episodeCount: Int)? in
            var matchingShows = Set<String>()
            var engagementByShow: [String: [Double]] = [:]
            var matchingEpisodeCount = 0

            for (listeningIndex, episode) in listened.enumerated() {
                // The sample is ordered newest first. Give recent listening more
                // influence while retaining a meaningful signal from older history.
                let recencyProgress = Double(listeningIndex) / Double(max(listened.count - 1, 1))
                let recencyWeight = 1.0 - (0.35 * recencyProgress)

                // Episode title and description are the strongest evidence of topic.
                // A podcast's name is useful context, but alone it is weaker evidence:
                // a show can mention a subject without every episode being about it.
                let episodeTokens = normalizedTokens("\(episode.title) \(episode.summary)")
                let showTokens = normalizedTokens(episode.podcastTitle)
                let episodeStrength = topicMatchStrength(episodeTokens, keywords: candidate.2)
                let showStrength = topicMatchStrength(showTokens, keywords: candidate.2) * 0.55

                // A podcast title alone must never create a listening-interest match.
                // Require evidence in the actual listened episode, then let the show
                // name provide only a small contextual boost. This avoids recommending
                // a topic just because a feed happens to contain a broad keyword.
                guard episodeStrength > 0 else { continue }
                let topicStrength = episodeStrength + min(showStrength, 0.25)

                matchingEpisodeCount += 1
                let feedIdentity = normalizedFeedIdentity(episode.podcastFeedURL)
                matchingShows.insert(feedIdentity)

                // Completed listens are stronger than a brief start. Partial listens
                // still count, but are capped so one abandoned episode cannot dominate.
                let engagement: Double
                if episode.isPlayed {
                    engagement = 1.0
                } else {
                    let duration = max(episode.duration ?? 0, 1)
                    // Do not give a short, abandoned start the same minimum weight
                    // as a meaningful listen. Preserve its proportional contribution.
                    engagement = min(0.9, max(0.05, episode.playbackPosition / duration))
                }

                // Combine explicit completion/progress, topic evidence and recency.
                // Import timestamps alone are never treated as proof of listening.
                engagementByShow[feedIdentity, default: []].append(
                    engagement * topicStrength * recencyWeight
                )
            }

            // Require multiple shows: a large archive from one podcast must not
            // be mistaken for a broad interest.
            guard matchingShows.count >= 2, matchingEpisodeCount >= 2 else { return nil }

            // Cap each show's influence to its three strongest listens. This keeps
            // a single high-volume feed from overpowering broader listening tastes.
            let balancedEngagement = engagementByShow.values.reduce(0.0) { total, values in
                total + values.sorted(by: >).prefix(3).reduce(0, +)
            }
            let diversityBonus = Double(matchingShows.count) * 1.8
            let score = balancedEngagement + diversityBonus
            return (
                title: candidate.0,
                query: candidate.1,
                score: score,
                podcastCount: matchingShows.count,
                episodeCount: matchingEpisodeCount
            )
        }

        return scored
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.title < $1.title
            }
            .prefix(3)
            .map {
                (
                    title: $0.title,
                    query: $0.query,
                    detail: "Du har lyssnat på \($0.episodeCount) avsnitt från \($0.podcastCount) olika poddar",
                    podcastCount: $0.podcastCount,
                    episodeCount: $0.episodeCount
                )
            }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 27) {
                    HStack(alignment: .center, spacing: 12) {
                        PoddyMascotView(pose: .discover, size: 82)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Upptäck")
                                .font(.system(size: 36, weight: .bold, design: .rounded))
                                .tracking(-1.2)
                                .foregroundStyle(PoddyTheme.ink)
                            Text("Hitta nästa favorit att lyssna på")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 18)

                    HStack(spacing: 11) {
                        Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(PoddyTheme.secondaryInk)
                        TextField("Sök poddar och avsnitt", text: $query)
                            .font(.system(size: 14)).foregroundStyle(PoddyTheme.ink)
                            .tint(PoddyTheme.accent).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.search).onSubmit { Task { await search() } }
                        if !query.isEmpty {
                            Button {
                                // Invalidate any in-flight request so clearing the field
                                // cannot be followed by stale results from the old query.
                                activeSearchID = UUID()
                                isSearching = false
                                query = ""
                                results = []
                                message = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            .accessibilityLabel("Rensa sökning")
                        }
                        Button { Task { await search() } } label: {
                            if isSearching { ProgressView().tint(PoddyTheme.accent) }
                            else { Text("Sök").font(.system(size: 13, weight: .bold)).foregroundStyle(PoddyTheme.accent) }
                        }
                        .disabled(isSearching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 15)
                    .background(PoddyTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(PoddyTheme.separator, lineWidth: 1))

                    if let message {
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: message.hasPrefix("Sökningen kunde inte") ? "wifi.exclamationmark" : "info.circle")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(PoddyTheme.accent)
                            Text(message)
                                .font(.system(size: 12))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if message.hasPrefix("Sökningen kunde inte") {
                                Button {
                                    Task { await search() }
                                } label: {
                                    Text("Försök igen")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(PoddyTheme.accent)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Försök söka igen")
                            }
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 11)
                        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(PoddyTheme.separator, lineWidth: 0.8))
                    }

                    if results.isEmpty && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !personalizedSuggestions.isEmpty {
                        let featuredSuggestion = personalizedSuggestions[0]
                        Button {
                            selectedCategory = featuredSuggestion.title
                            query = featuredSuggestion.query
                        } label: {
                            ZStack(alignment: .leading) {
                                Image(categoryArtworkName(featuredSuggestion.title))
                                    .resizable()
                                    .scaledToFill()
                                    .overlay {
                                        LinearGradient(
                                            colors: [.black.opacity(0.72), .black.opacity(0.35), .black.opacity(0.12)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    }
                                Circle()
                                    .fill(.white.opacity(0.08))
                                    .frame(width: 190, height: 190)
                                    .offset(x: 210, y: -50)
                                Circle()
                                    .stroke(.white.opacity(0.13), lineWidth: 1)
                                    .frame(width: 150, height: 150)
                                    .offset(x: 230, y: 38)
                                Image(systemName: featuredSuggestion.title == "True Crime" ? "eye.fill" :
                                      featuredSuggestion.title == "Historia" ? "hourglass" :
                                      featuredSuggestion.title == "Teknik" ? "cpu.fill" :
                                      featuredSuggestion.title == "Vetenskap" ? "atom" :
                                      featuredSuggestion.title == "Hälsa" ? "heart.fill" :
                                      featuredSuggestion.title == "Sport" ? "figure.run" :
                                      featuredSuggestion.title == "Humor" ? "face.smiling.fill" : "building.2.fill")
                                    .font(.system(size: 66, weight: .light))
                                    .foregroundStyle(.white.opacity(0.17))
                                    .offset(x: 245, y: 12)
                                VStack(alignment: .leading, spacing: 9) {
                                    Text("PODDY HAR HITTAT EN MATCH")
                                        .font(.system(size: 9, weight: .heavy))
                                        .tracking(1.3)
                                        .foregroundStyle(.white.opacity(0.78))
                                    Text("Mer \(featuredSuggestion.title.lowercased())?")
                                        .font(.system(size: 23, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                    Text(featuredSuggestion.detail)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.82))
                                        .lineLimit(2)
                                    HStack(spacing: 7) {
                                        Text("Utforska")
                                        Image(systemName: "arrow.right")
                                    }
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 8)
                                    .background(PoddyTheme.accent, in: Capsule())
                                }
                                .padding(18)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(height: 172)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(.white.opacity(0.12), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Utforska \(featuredSuggestion.title), rekommenderat utifrån din lyssningshistorik")

                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Rekommenderat för dig")
                                        .font(PoddyTheme.sectionFont())
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text("Automatiska tips utifrån din lyssningshistorik")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                Spacer()
                                Image(systemName: "sparkles")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                            }
                            if !visiblePersonalizedRecommendations.isEmpty {
                                LazyVStack(spacing: 10) {
                                    ForEach(visiblePersonalizedRecommendations) { recommendation in
                                        Button {
                                            selectedResult = recommendation
                                        } label: {
                                            HStack(spacing: 12) {
                                                AsyncImage(url: recommendation.artworkURL) { phase in
                                                    if let image = phase.image { image.resizable().scaledToFill() }
                                                    else { artworkFallback }
                                                }
                                                .frame(width: 58, height: 58)
                                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                                VStack(alignment: .leading, spacing: 4) {
                                                    Text(recommendation.title)
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(PoddyTheme.ink)
                                                        .lineLimit(2)
                                                        .multilineTextAlignment(.leading)
                                                    Text(recommendation.artist)
                                                        .font(.system(size: 10))
                                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                                        .lineLimit(1)
                                                    Text(personalizedPodcastReasons[recommendation.id] ?? "Matchar ämnen du brukar lyssna på")
                                                        .font(.system(size: 10, weight: .medium))
                                                        .foregroundStyle(PoddyTheme.accent)
                                                        .lineLimit(2)
                                                }
                                                Spacer(minLength: 0)
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                            }
                                            .padding(10)
                                            .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(PoddyTheme.separator, lineWidth: 0.8))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            } else if isLoadingPersonalizedPodcasts {
                                HStack(spacing: 8) {
                                    ProgressView().tint(PoddyTheme.accent)
                                    Text("Hittar poddar som passar din lyssning…")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                .padding(.vertical, 4)
                            } else if personalizedRecommendationsFailed {
                                HStack(spacing: 10) {
                                    Image(systemName: "wifi.exclamationmark")
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                    Text("Personliga förslag kunde inte hämtas just nu.")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                    Spacer(minLength: 0)
                                    Button("Försök igen") {
                                        refreshPersonalizedPodcastRecommendations()
                                    }
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .buttonStyle(.plain)
                                }
                                .padding(.vertical, 4)
                            }
                            ForEach(personalizedSuggestions, id: \.query) { suggestion in
                                Button {
                                    query = suggestion.query
                                    // The query observer performs the debounced search.
                                    // Avoid issuing a second overlapping catalogue request.
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "waveform.path")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.accent)
                                            .frame(width: 42, height: 42)
                                            .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(suggestion.title)
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(PoddyTheme.ink)
                                            Text(suggestion.detail)
                                                .font(.system(size: 11))
                                                .foregroundStyle(PoddyTheme.secondaryInk)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.up.right")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.accent)
                                    }
                                    .padding(.vertical, 7)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if results.isEmpty
                        && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && personalizedSuggestions.isEmpty {
                        HStack(spacing: 13) {
                            Image(systemName: "waveform.path")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(PoddyTheme.accent)
                                .frame(width: 44, height: 44)
                                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Dina personliga poddtips växer fram här")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("Fortsätt lyssna som vanligt. När Poddy hittar återkommande ämnen i din lyssningshistorik visas rekommendationer här.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(PoddyTheme.separator, lineWidth: 0.8))
                    }

                    if results.isEmpty && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSearching {
                        ContentUnavailableView.search(text: query)
                            .frame(maxWidth: .infinity, minHeight: 180)
                    } else if results.isEmpty {
                        chartSection("Populära poddar", subtitle: "Sveriges topplista just nu", podcasts: popularPodcasts, style: .ranked)
                        chartSection("Nya poddar", subtitle: "Poddar med färska avsnitt att upptäcka", podcasts: newPodcasts, style: .new)

                        VStack(alignment: .leading, spacing: 13) {
                            HStack {
                                Text("Utforska kategorier")
                                    .font(PoddyTheme.sectionFont()).foregroundStyle(PoddyTheme.ink)
                                Spacer()
                            }
                            LazyVGrid(
                                columns: Array(
                                    repeating: GridItem(.flexible(), spacing: 10),
                                    count: horizontalSizeClass == .regular ? 3 : 2
                                ),
                                spacing: 10
                            ) {
                                categoryTile("True Crime", searchTerm: "true crime", symbol: "eye.fill", color: Color(red: 0.62, green: 0.25, blue: 0.22))
                                categoryTile("Historia", searchTerm: "historia", symbol: "hourglass", color: Color(red: 0.48, green: 0.34, blue: 0.24))
                                categoryTile("Samhälle", searchTerm: "samhälle", symbol: "building.2.fill", color: Color(red: 0.45, green: 0.38, blue: 0.59))
                                categoryTile("Vetenskap", searchTerm: "vetenskap", symbol: "atom", color: Color(red: 0.22, green: 0.43, blue: 0.62))
                                categoryTile("Teknik", searchTerm: "teknik", symbol: "cpu.fill", color: Color(red: 0.20, green: 0.48, blue: 0.52))
                                categoryTile("Hälsa", searchTerm: "hälsa", symbol: "heart.fill", color: Color(red: 0.30, green: 0.47, blue: 0.28))
                                categoryTile("Sport", searchTerm: "sport", symbol: "figure.run", color: Color(red: 0.62, green: 0.40, blue: 0.18))
                                categoryTile("Humor", searchTerm: "humor", symbol: "face.smiling.fill", color: Color(red: 0.58, green: 0.38, blue: 0.58))
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(alignment: .center) {
                                if let selectedCategory {
                                    Button {
                                        self.selectedCategory = nil
                                        query = ""
                                        results = []
                                        message = nil
                                    } label: {
                                        Label("Upptäck", systemImage: "chevron.left")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(selectedCategory?.uppercased() ?? "SÖKRESULTAT")
                                        .font(.system(size: 10, weight: .bold)).tracking(1.25)
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                    if let selectedCategory {
                                        Text("Poddar inom \(selectedCategory.lowercased())")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(PoddyTheme.secondaryInk)
                                    }
                                }
                                Spacer()
                                Text("\(visibleResults.count) träffar").font(.system(size: 11)).foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            LazyVStack(spacing: 10) {
                                ForEach(visibleResults) { result in
                                    Button {
                                        selectedResult = result
                                    } label: {
                                        HStack(spacing: 13) {
                                            AsyncImage(url: result.artworkURL) { phase in
                                                if let image = phase.image { image.resizable().scaledToFill() }
                                                else { artworkFallback }
                                            }
                                            .frame(width: 70, height: 70)
                                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                    .stroke(PoddyTheme.separator, lineWidth: 0.8)
                                            }
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(result.title).font(.system(size: 14, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.ink).lineLimit(2).multilineTextAlignment(.leading)
                                                Text(result.artist).font(.system(size: 11)).foregroundStyle(PoddyTheme.secondaryInk)
                                                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                                if let genre = result.genre {
                                                    Text(genre.uppercased()).font(.system(size: 9, weight: .bold)).tracking(0.7)
                                                        .foregroundStyle(PoddyTheme.accent).lineLimit(1)
                                                }
                                                if isSubscribed(result) {
                                                    Label("I ditt bibliotek", systemImage: "checkmark.circle.fill")
                                                        .font(.system(size: 10, weight: .semibold))
                                                        .foregroundStyle(PoddyTheme.turquoise)
                                                }
                                                HStack(spacing: 5) {
                                                    Text("Visa podd och avsnitt")
                                                    Image(systemName: "arrow.up.right")
                                                }
                                                .font(.system(size: 10, weight: .semibold)).foregroundStyle(PoddyTheme.accent)
                                            }
                                            Spacer(minLength: 0)
                                            if result.usableFeedURL == nil {
                                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                            } else {
                                                Color.clear.frame(width: 32, height: 32)
                                            }
                                        }
                                        .padding(11)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
                                            .stroke(PoddyTheme.separator, lineWidth: 0.8))
                                        .contentShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .overlay(alignment: .trailing) {
                                        if result.usableFeedURL != nil && !isSubscribed(result) {
                                            Button {
                                                Task { await quickSubscribe(result) }
                                            } label: {
                                                Image(systemName: addingID == result.id ? "hourglass" : "plus")
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .frame(width: 32, height: 32)
                                                    .background(PoddyTheme.accent, in: Circle())
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(addingID != nil)
                                            .padding(.trailing, 16)
                                            .accessibilityLabel("Prenumerera på \(result.title)")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 34)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selectedResult) { result in
                PodcastDirectoryDetailView(result: result, isAlreadySubscribed: isSubscribed(result), onAddPodcast: onAddPodcast, onPlay: onPlay)
            }
            .task {
                await loadDiscoverCharts()
                let requestID = UUID()
                personalizedRequestID = requestID
                await loadPersonalizedPodcastRecommendations(requestID: requestID)
            }
            .onChange(of: resetToken) { _, _ in
                resetToDiscoverHome()
                if shouldRefreshCharts {
                    Task { await loadDiscoverCharts() }
                }
            }
            .onChange(of: listeningHistorySignature) { _, _ in
                refreshPersonalizedPodcastRecommendations()
            }
            .onChange(of: subscriptionSignature) { _, _ in
                refreshPersonalizedPodcastRecommendations()
            }
            .onChange(of: query) { _, value in
                let debounceID = UUID()
                activeSearchID = debounceID
                isSearching = false
                results = []
                message = nil
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    guard activeSearchID == debounceID,
                          query.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
                    await search()
                }
            }
        }
    }

    private func resetToDiscoverHome() {
        activeSearchID = UUID()
        isSearching = false
        selectedCategory = nil
        query = ""
        results = []
        message = nil
        selectedResult = nil
    }

    @MainActor private func refreshPersonalizedPodcastRecommendations() {
        personalizedRequestID = UUID()
        let requestID = personalizedRequestID
        // Keep the last successful recommendations visible while a refresh runs.
        // A transient catalogue failure should not make the section flash empty.
        personalizedRecommendationsFailed = false
        Task { await loadPersonalizedPodcastRecommendations(requestID: requestID) }
    }

    @MainActor private func loadPersonalizedPodcastRecommendations(requestID: UUID) async {
        guard requestID == personalizedRequestID else { return }
        let suggestions = personalizedSuggestions
        guard !suggestions.isEmpty else {
            personalizedPodcastRecommendations = []
            personalizedPodcastReasons = [:]
            isLoadingPersonalizedPodcasts = false
            personalizedRecommendationsFailed = false
            return
        }
        personalizedRecommendationsFailed = false
        isLoadingPersonalizedPodcasts = true
        defer {
            if requestID == personalizedRequestID {
                isLoadingPersonalizedPodcasts = false
            }
        }

        var collected: [PodcastDirectoryResult] = []
        var reasons: [Int: String] = [:]
        var seenFeedURLs = Set<String>()
        var successfulTopicLookups = 0
        guard let endpoint = URL(string: "https://itunes.apple.com/search") else { return }

        // Limit this to the strongest three inferred interests and a small result
        // count per topic. Discovery should not generate a burst of catalogue calls.
        for suggestion in suggestions.prefix(3) {
            guard !Task.isCancelled, requestID == personalizedRequestID else { return }
            var recommendationsForTopic = 0
            var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
            components.queryItems = [
                URLQueryItem(name: "term", value: suggestion.query),
                URLQueryItem(name: "entity", value: "podcast"),
                URLQueryItem(name: "country", value: "se"),
                URLQueryItem(name: "limit", value: "12")
            ]
            guard let url = components.url else { continue }
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 12
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                guard !Task.isCancelled, requestID == personalizedRequestID else { return }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }

                // Keep directory responses bounded just like the Apple chart feeds.
                // A catalogue response should never be able to allocate unbounded memory.
                let maximumBytes = 2 * 1_024 * 1_024
                if response.expectedContentLength > Int64(maximumBytes) { continue }
                var data = Data()
                if response.expectedContentLength > 0 {
                    data.reserveCapacity(min(Int(response.expectedContentLength), maximumBytes))
                }
                var responseTooLarge = false
                for try await byte in bytes {
                    try Task.checkCancellation()
                    guard requestID == personalizedRequestID else { return }
                    if data.count >= maximumBytes {
                        responseTooLarge = true
                        break
                    }
                    data.append(byte)
                }
                guard !responseTooLarge, !data.isEmpty else { continue }
                let decoded = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: data)
                successfulTopicLookups += 1
                for result in decoded.results {
                    guard let feedURL = result.usableFeedURL,
                          !result.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          !isSubscribed(result),
                          seenFeedURLs.insert(normalizedFeedIdentity(feedURL)).inserted else { continue }
                    collected.append(result)
                    recommendationsForTopic += 1
                    reasons[result.id] = "Matchar \(suggestion.title.lowercased()) – \(suggestion.episodeCount) avsnitt från \(suggestion.podcastCount) poddar i din historik"
                    if recommendationsForTopic >= 2 || collected.count >= 6 { break }
                }
            } catch {
                // A failed topic lookup must not prevent other recommendations.
                continue
            }
            if collected.count >= 6 { break }
        }
        guard !Task.isCancelled, requestID == personalizedRequestID else { return }
        // Replace the previous set only after at least one topic lookup succeeds.
        // If every request fails, retain the last known-good recommendations.
        if successfulTopicLookups > 0 {
            personalizedPodcastRecommendations = Array(collected.prefix(6))
            personalizedPodcastReasons = reasons
        }
        personalizedRecommendationsFailed = successfulTopicLookups == 0
    }

    private var shouldRefreshCharts: Bool {
        guard let lastChartsRefresh else { return true }
        return Date().timeIntervalSince(lastChartsRefresh) >= 15 * 60
            || popularPodcasts.isEmpty || newPodcasts.isEmpty
    }

    @MainActor private func loadDiscoverCharts() async {
        guard !isLoadingCharts else { return }
        isLoadingCharts = true
        defer { isLoadingCharts = false }

        async let popular = fetchAppleChart("top")
        async let fresh = fetchRecentlyUpdatedPodcasts()
        let values = await (popular, fresh)

        // Keep the last known-good chart visible if Apple's endpoint temporarily
        // fails. An empty response is treated as unavailable, not as an instruction
        // to erase useful content already on screen.
        if !values.0.isEmpty { popularPodcasts = values.0 }
        if !values.1.isEmpty { newPodcasts = values.1 }

        // Failed requests should remain eligible for retry on the next visit.
        if !values.0.isEmpty || !values.1.isEmpty {
            lastChartsRefresh = Date()
        }
    }

    /// Apple does not publish a "new podcasts" chart in its marketing RSS feed.
    /// Search Swedish discovery topics and rank the results by their latest release.
    private func fetchRecentlyUpdatedPodcasts() async -> [ApplePodcastChartItem] {
        let terms = ["podcast", "dokumentär", "historia", "true crime", "nyheter", "humor"]
        var collected: [PodcastDirectoryResult] = []
        await withTaskGroup(of: [PodcastDirectoryResult].self) { group in
            for term in terms { group.addTask { await fetchDirectoryResults(term: term) } }
            for await results in group { collected.append(contentsOf: results) }
        }
        let unique = Dictionary(
            collected.filter { $0.usableFeedURL != nil }.map { ($0.id, $0) },
            uniquingKeysWith: { first, second in
                let a = first.releaseDate.flatMap(Self.parseDirectoryDate) ?? .distantPast
                let b = second.releaseDate.flatMap(Self.parseDirectoryDate) ?? .distantPast
                return b > a ? second : first
            }
        )
        return unique.values.sorted {
            let a = $0.releaseDate.flatMap(Self.parseDirectoryDate) ?? .distantPast
            let b = $1.releaseDate.flatMap(Self.parseDirectoryDate) ?? .distantPast
            if a != b { return a > b }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }.prefix(25).map {
            ApplePodcastChartItem(id: String($0.id), name: $0.title, artistName: $0.artist, artworkUrl100: $0.artworkURL, url: nil)
        }
    }

    private func fetchDirectoryResults(term: String) async -> [PodcastDirectoryResult] {
        guard var components = URLComponents(string: "https://itunes.apple.com/search") else { return [] }
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "country", value: "se"),
            URLQueryItem(name: "limit", value: "50")
        ]
        guard let url = components.url else { return [] }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count <= 2 * 1_024 * 1_024 else { return [] }
            return try JSONDecoder().decode(PodcastDirectoryResponse.self, from: data).results
        } catch { return [] }
    }

    private static func parseDirectoryDate(_ value: String) -> Date? {
        ISO8601DateFormatter().date(from: value)
    }

    private func fetchAppleChart(_ chart: String) async -> [ApplePodcastChartItem] {
        guard let url = URL(string: "https://rss.marketingtools.apple.com/api/v2/se/podcasts/\(chart)/25/podcasts.json") else { return [] }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            let maximumBytes = 2 * 1_024 * 1_024
            if response.expectedContentLength > Int64(maximumBytes) { return [] }

            var data = Data()
            if response.expectedContentLength > 0 {
                data.reserveCapacity(min(Int(response.expectedContentLength), maximumBytes))
            }
            for try await byte in bytes {
                try Task.checkCancellation()
                guard data.count < maximumBytes else { return [] }
                data.append(byte)
            }
            guard !data.isEmpty else { return [] }
            return try JSONDecoder().decode(ApplePodcastChartResponse.self, from: data).feed.results
        } catch {
            return []
        }
    }

    @MainActor private func openChartPodcast(_ podcast: ApplePodcastChartItem) async {
        guard let podcastID = Int(podcast.id),
              var components = URLComponents(string: "https://itunes.apple.com/lookup") else {
            query = podcast.name
            await search()
            return
        }
        components.queryItems = [
            URLQueryItem(name: "id", value: String(podcastID)),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "country", value: "se")
        ]
        guard let url = components.url else {
            query = podcast.name
            await search()
            return
        }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw PodcastDirectoryError.requestFailed
            }
            let lookup = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: data)
            if let result = lookup.results.first {
                selectedResult = result
            } else {
                query = podcast.name
                await search()
            }
        } catch {
            query = podcast.name
            await search()
        }
    }

    private enum DiscoverChartStyle {
        case ranked
        case new
    }

    private func chartSection(_ title: String, subtitle: String, podcasts: [ApplePodcastChartItem], style: DiscoverChartStyle) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(PoddyTheme.sectionFont()).foregroundStyle(PoddyTheme.ink)
                    Text(subtitle).font(.system(size: 11, weight: .medium)).foregroundStyle(PoddyTheme.secondaryInk)
                }
                Spacer()
                if podcasts.isEmpty && isLoadingCharts {
                    ProgressView().tint(PoddyTheme.accent)
                }
            }
            if !podcasts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(Array(podcasts.prefix(15).enumerated()), id: \.element.id) { index, podcast in
                            Button {
                                Task { await openChartPodcast(podcast) }
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    ZStack(alignment: .topLeading) {
                                        AsyncImage(url: podcast.artworkURL) { phase in
                                            if let image = phase.image { image.resizable().scaledToFill() }
                                            else { artworkFallback }
                                        }
                                        .frame(width: 132, height: 132)
                                        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                                        if style == .ranked {
                                            Text("#\(index + 1)")
                                                .font(.system(size: 11, weight: .heavy, design: .rounded)).monospacedDigit()
                                                .foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 6)
                                                .background(PoddyTheme.accent, in: Capsule()).padding(8)
                                        } else {
                                            Text("NY").font(.system(size: 9, weight: .heavy)).tracking(0.8)
                                                .foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 6)
                                                .background(PoddyTheme.turquoise, in: Capsule()).padding(8)
                                        }
                                        Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(.white).frame(width: 28, height: 28)
                                            .background(.black.opacity(0.48), in: Circle())
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(8)
                                    }
                                    .overlay { RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 0.8) }
                                    Text(podcast.name).font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink).lineLimit(2).multilineTextAlignment(.leading)
                                        .frame(width: 132, height: 32, alignment: .topLeading)
                                    Text(podcast.artistName).font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1).frame(width: 132, alignment: .leading)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Sök efter \(podcast.name), \(podcast.artistName)")
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if isLoadingCharts {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(0..<3, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 8) {
                                RoundedRectangle(cornerRadius: 18).fill(PoddyTheme.subtleSurface).frame(width: 132, height: 132)
                                RoundedRectangle(cornerRadius: 4).fill(PoddyTheme.subtleSurface).frame(width: 112, height: 9)
                                RoundedRectangle(cornerRadius: 4).fill(PoddyTheme.subtleSurface).frame(width: 76, height: 7)
                            }
                            .frame(width: 132, alignment: .leading)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 9) {
                        Image(systemName: "wifi.slash").foregroundStyle(PoddyTheme.secondaryInk)
                        Text("Listan kunde inte hämtas just nu.")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    Button {
                        Task { await loadDiscoverCharts() }
                    } label: {
                        Label("Försök igen", systemImage: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PoddyTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Hämtar topplistorna från Apple på nytt")
                }
                .padding(.vertical, 12)
            }
        }
    }


    private func categoryArtworkName(_ title: String) -> String {
        switch title {
        case "True Crime": return "CategoryTrueCrime"
        case "Historia": return "CategoryHistoria"
        case "Samhälle": return "CategorySamhalle"
        case "Vetenskap": return "CategoryVetenskap"
        case "Teknik": return "CategoryTeknik"
        case "Hälsa": return "CategoryHalsa"
        case "Sport": return "CategorySport"
        case "Humor": return "CategoryHumor"
        default: return "CategorySamhalle"
        }
    }

    private func categoryTile(_ title: String, searchTerm: String, symbol: String, color: Color) -> some View {
        Button {
            selectedCategory = title
            query = searchTerm
        } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("Utforska ämnet")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 88)
            .background {
                GeometryReader { proxy in
                    Image(categoryArtworkName(title))
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .overlay {
                            LinearGradient(
                                colors: [.black.opacity(0.68), .black.opacity(0.28), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.white.opacity(0.16), lineWidth: 0.8))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Sök poddar inom \(title)")
    }
    private var artworkFallback: some View {
        RoundedRectangle(cornerRadius: 12).fill(PoddyTheme.subtleSurface)
            .overlay(Image(systemName: "waveform").foregroundStyle(PoddyTheme.accent))
    }

    private func topicColor(_ topic: String) -> Color {
        switch topic {
        case "Historia": return Color(red: 0.72, green: 0.48, blue: 0.28)
        case "True crime": return Color(red: 0.55, green: 0.35, blue: 0.55)
        case "Teknik": return PoddyTheme.turquoise
        case "Vetenskap": return Color(red: 0.35, green: 0.55, blue: 0.75)
        default: return PoddyTheme.accent
        }
    }

    @MainActor private func quickSubscribe(_ result: PodcastDirectoryResult) async {
        guard let feedURL = result.usableFeedURL, addingID == nil else { return }
        addingID = result.id
        message = nil
        defer { addingID = nil }
        do {
            try await onAddPodcast(feedURL)
            results.removeAll { $0.id == result.id }
            message = "\(result.title) har lagts till i ditt bibliotek."
        } catch {
            message = "Kunde inte prenumerera på \(result.title): \(error.localizedDescription)"
        }
    }

    private func categorySearchTerms(for category: String?) -> [String] {
        switch category {
        case "True Crime": return ["true crime", "krim", "brott"]
        case "Historia": return ["historia", "historiska dokumentärer", "historia Sverige"]
        case "Samhälle": return ["samhälle", "dokumentär samhälle", "politik"]
        case "Vetenskap": return ["vetenskap", "forskning", "psykologi"]
        case "Teknik": return ["teknik", "teknologi", "digitalisering"]
        case "Hälsa": return ["hälsa", "träning", "välmående"]
        case "Sport": return ["sport", "fotboll", "idrott"]
        case "Humor": return ["humor", "komedi", "underhållning"]
        default: return []
        }
    }

    @MainActor private func search() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        let searchID = UUID()
        activeSearchID = searchID
        isSearching = true
        message = nil
        results = []
        defer { if activeSearchID == searchID { isSearching = false } }
        do {
            guard let endpoint = URL(string: "https://itunes.apple.com/search") else {
                throw PodcastDirectoryError.invalidEndpoint
            }
            // Category pages combine a small set of related terms so a category
            // is not limited to one literal phrase. Ordinary search remains exact.
            let categoryTerms = categorySearchTerms(for: selectedCategory)
            let terms = categoryTerms.isEmpty ? [term] : categoryTerms
            // Preserve Apple's relevance order for the primary term, then append
            // genuinely new matches from related terms instead of alphabetizing them.
            var orderedResults: [PodcastDirectoryResult] = []
            var seenIDs = Set<Int>()
            for searchTerm in terms {
                var termResults: [PodcastDirectoryResult] = []
                for country in ["se", ""] {
                    guard activeSearchID == searchID else { return }
                    var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
                    var items = [
                        URLQueryItem(name: "term", value: searchTerm),
                        URLQueryItem(name: "entity", value: "podcast"),
                        URLQueryItem(name: "limit", value: "50")
                    ]
                    if !country.isEmpty { items.append(URLQueryItem(name: "country", value: country)) }
                    components.queryItems = items
                    guard let requestURL = components.url else { throw PodcastDirectoryError.invalidEndpoint }
                    var request = URLRequest(url: requestURL)
                    request.timeoutInterval = 15
                    request.cachePolicy = .reloadIgnoringLocalCacheData
                    let (data, response) = try await URLSession.shared.data(for: request)
                    guard activeSearchID == searchID else { return }
                    guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
                        throw PodcastDirectoryError.requestFailed
                    }
                    termResults = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: data).results
                    if !termResults.isEmpty { break }
                }
                for result in termResults where seenIDs.insert(result.id).inserted {
                    orderedResults.append(result)
                    if orderedResults.count == 75 { break }
                }
                if orderedResults.count == 75 { break }
            }
            results = orderedResults
            if results.isEmpty { message = "Inga poddar hittades. Prova ett annat sökord." }
        } catch is CancellationError { return }
        catch {
            guard activeSearchID == searchID else { return }
            message = "Sökningen kunde inte genomföras. Kontrollera anslutningen och försök igen."
        }
    }
}

private struct PodcastDirectoryDetailView: View {
    let result: PodcastDirectoryResult
    let isAlreadySubscribed: Bool
    let onAddPodcast: (String) async throws -> Void
    let onPlay: (Episode) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isAdding = false
    @State private var errorMessage: String?
    @State private var previewFeed: ParsedPodcastFeed?
    @State private var isLoadingPreview = false
    @State private var activePreviewRequestID = UUID()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 16) {
                        AsyncImage(url: result.artworkURL) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                            else { RoundedRectangle(cornerRadius: 20).fill(PoddyTheme.subtleSurface)
                                .overlay(Image(systemName: "waveform").font(.largeTitle).foregroundStyle(PoddyTheme.accent)) }
                        }
                        .frame(width: 124, height: 124).clipShape(RoundedRectangle(cornerRadius: 20))
                        VStack(alignment: .leading, spacing: 8) {
                            Text(result.title).font(.system(size: 22, weight: .bold, design: .rounded))
                                .foregroundStyle(PoddyTheme.ink).fixedSize(horizontal: false, vertical: true)
                            Text(result.artist).font(.system(size: 14)).foregroundStyle(PoddyTheme.secondaryInk)
                            if let genre = result.genre {
                                Text(genre.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1)
                                    .foregroundStyle(PoddyTheme.accent)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    if isAlreadySubscribed {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(PoddyTheme.turquoise)
                            Text("Redan i biblioteket")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                        .accessibilityElement(children: .combine)
                    } else {
                        Button(action: addPodcast) {
                            HStack {
                                if isAdding { ProgressView().tint(.white) }
                                else { Image(systemName: "plus.circle.fill") }
                                Text(isAdding ? "Lägger till podden…" : "Prenumerera")
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(PoddyTheme.accent, in: Capsule())
                        }
                        .disabled(isAdding || result.usableFeedURL == nil)
                    }
                    if let previewFeed {
                        Text(previewFeed.summary)
                            .font(.system(size: 13))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Text("AVSNITT")
                                .font(.system(size: 10, weight: .bold)).tracking(1.1)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                            Spacer()
                            Text("\(previewFeed.episodes.count) avsnitt")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        ForEach(Array(previewFeed.episodes.prefix(30))) { episode in
                            HStack(alignment: .center, spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(episode.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(PoddyTheme.ink)
                                    if let date = episode.publishedAt {
                                        Text(date.formatted(date: .abbreviated, time: .omitted))
                                            .font(.system(size: 11)).foregroundStyle(PoddyTheme.secondaryInk)
                                    }
                                    if !episode.summary.isEmpty {
                                        Text(episode.summary).font(.system(size: 12)).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(3)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                if let audioURL = episode.audioURL {
                                    Button {
                                        onPlay(Episode(
                                            persistentID: "\(result.usableFeedURL ?? "")#\(episode.id)",
                                            podcast: result.title,
                                            title: episode.title,
                                            subtitle: episode.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
                                            duration: episode.duration ?? 0,
                                            artworkSymbol: "waveform",
                                            artworkTint: "orange",
                                            artworkURL: result.artworkURL?.absoluteString,
                                            audioURL: audioURL,
                                            chapterURL: episode.chapterURL
                                        ))
                                    } label: {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 40, height: 40)
                                            .background(PoddyTheme.accent, in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Spela \(episode.title)")
                                }
                            }
                            .padding(.vertical, 9)
                            .overlay(alignment: .bottom) { Rectangle().fill(PoddyTheme.separator).frame(height: 1) }
                        }
                    } else if isLoadingPreview {
                        ProgressView("Hämtar avsnitt…").frame(maxWidth: .infinity).padding()
                    }
                    if let errorMessage {
                        Text(errorMessage).font(.footnote).foregroundStyle(.red)
                    }
                    if result.usableFeedURL == nil {
                        Text("Den här podden har ingen tillgänglig RSS-adress.")
                            .font(.footnote).foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    if !isAlreadySubscribed {
                        Text("När du lägger till podden hämtar Poddy dess RSS-flöde och visar avsnitten i ditt bibliotek.")
                            .font(.system(size: 13)).foregroundStyle(PoddyTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(22)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .navigationTitle("Poddinformation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Stäng") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task(id: result.usableFeedURL) { await loadPreview() }
    }

    @MainActor private func loadPreview() async {
        let requestID = UUID()
        activePreviewRequestID = requestID
        defer {
            // A cancelled older request must not clear the loading state of a
            // newer preview that has already started.
            if activePreviewRequestID == requestID {
                isLoadingPreview = false
            }
        }
        guard let feedURL = result.usableFeedURL else {
            previewFeed = nil
            if activePreviewRequestID == requestID { isLoadingPreview = false }
            return
        }
        // A new directory result must not briefly show the previous podcast's
        // preview or error while its own feed is loading.
        previewFeed = nil
        errorMessage = nil
        isLoadingPreview = true
        do {
            let loadedFeed = try await PodcastLibraryService.preview(from: feedURL)
            guard !Task.isCancelled, activePreviewRequestID == requestID else { return }
            previewFeed = loadedFeed
        } catch is CancellationError {
            // SwiftUI cancels this task when the selected result changes or the sheet closes.
        } catch {
            guard !Task.isCancelled, activePreviewRequestID == requestID else { return }
            errorMessage = "Kunde inte hämta avsnitten: \(error.localizedDescription)"
        }
    }

    @MainActor private func addPodcast() {
        guard let feedURL = result.usableFeedURL else { return }
        isAdding = true
        errorMessage = nil
        Task {
            do {
                try await onAddPodcast(feedURL)
                dismiss()
            } catch {
                errorMessage = "Kunde inte lägga till podden: \(error.localizedDescription)"
            }
            isAdding = false
        }
    }
}

private struct SettingsView: View {
    let onPlay: (Episode) -> Void
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    @State private var showingOPMLImporter = false
    @State private var isImportingOPML = false
    @State private var transferMessage: String?
    @State private var shareURL: URL?
    @AppStorage("poddy.downloadsOverCellular") private var downloadsOverCellular = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $downloadsOverCellular) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Tillåt mobildata")
                                .font(.body.weight(.medium))
                                .foregroundStyle(PoddyTheme.ink)
                            Text(downloadsOverCellular
                                 ? "Avsnitt kan laddas ner via Wi-Fi och mobildata."
                                 : "Nedladdningar sker endast via Wi-Fi.")
                                .font(.caption)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                    }
                    .tint(PoddyTheme.accent)
                } header: {
                    sectionHeader("NEDLADDNINGAR")
                } footer: {
                    Text("När mobildata är avstängt startar nedladdningar bara när Wi-Fi är anslutet. Om du saknar Wi-Fi kan du slå på mobildata här.")
                }

                Section {
                    settingsRow("Uppspelningshastighet", detail: "Ändras direkt i spelaren", symbol: "speedometer")
                    settingsRow("Voice Boost", detail: "För tydligare tal", symbol: "waveform")
                    settingsRow("Smart hastighet", detail: "Kommer senare", symbol: "forward.end", isComingSoon: true)
                } header: {
                    sectionHeader("UPPSPELNING")
                }

                Section {
                    NavigationLink {
                        DownloadsView(onPlay: onPlay)
                    } label: {
                        settingsRow("Nedladdningar", detail: "Hantera avsnitt offline", symbol: "arrow.down.circle")
                    }

                    Button {
                        showingOPMLImporter = true
                    } label: {
                        HStack(spacing: 12) {
                            settingsRow("Importera OPML", detail: "Flytta poddar från Overcast och andra appar", symbol: "square.and.arrow.down")
                            if isImportingOPML { ProgressView() }
                        }
                    }
                    .disabled(isImportingOPML)

                    Button(action: exportOPML) {
                        settingsRow("Exportera OPML", detail: "Spara dina \(subscriptions.count) prenumerationer", symbol: "square.and.arrow.up")
                    }
                    .disabled(subscriptions.isEmpty)
                    .foregroundStyle(PoddyTheme.ink)

                    if let shareURL {
                        ShareLink(item: shareURL) {
                            Label("Dela OPML-filen", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PoddyTheme.turquoise)
                        }
                    }

                    if let transferMessage {
                        Text(transferMessage)
                            .font(.footnote)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    sectionHeader("BIBLIOTEK")
                } footer: {
                    Text("OPML flyttar podcastprenumerationer. Egna spellistor, kö och lyssningshistorik från andra appar följer inte med om de inte finns i exportfilen.")
                }

                Section {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .fill(PoddyTheme.accentSoft)
                                .frame(width: 58, height: 58)
                            PoddyWaveMark()
                                .frame(width: 28, height: 28)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Poddy")
                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                .tracking(-0.4)
                                .foregroundStyle(PoddyTheme.ink)
                            Text("Dina poddar. Ditt tempo.")
                                .font(.system(size: 12))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Spacer()
                        Text("VERSION 0.1.0")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .tracking(0.5)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(.vertical, 8)
                    .listRowBackground(PoddyTheme.surface)
                } header: {
                    sectionHeader("OM PODDY")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .tint(PoddyTheme.accent)
            .navigationTitle("Inställningar")
            .navigationBarTitleDisplayMode(.large)
            .fileImporter(
                isPresented: $showingOPMLImporter,
                allowedContentTypes: [.xml],
                allowsMultipleSelection: false,
                onCompletion: handleOPMLSelection
            )
            .alert("OPML", isPresented: Binding(
                get: { transferMessage != nil && !isImportingOPML },
                set: { if !$0 { transferMessage = nil } }
            )) {
                Button("OK", role: .cancel) { transferMessage = nil }
            } message: {
                Text(transferMessage ?? "")
            }
        }
    }

    private func handleOPMLSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            transferMessage = "Kunde inte öppna filen: \(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else {
                transferMessage = "Ingen fil valdes."
                return
            }
            // Start security-scoped access before leaving the document picker callback.
            let didAccess = url.startAccessingSecurityScopedResource()
            Task { @MainActor in
                await importOPML(from: url, hasSecurityScopedAccess: didAccess)
            }
        }
    }

    @MainActor private func importOPML(from url: URL, hasSecurityScopedAccess didAccess: Bool) async {
        isImportingOPML = true
        defer {
            isImportingOPML = false
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }

        do {
            var coordinationError: NSError?
            var readError: Error?
            var fileData: Data?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
                do { fileData = try readOPMLFileBounded(at: coordinatedURL) }
                catch { readError = error }
            }
            if let coordinationError { throw coordinationError }
            if let readError { throw readError }
            guard let data = fileData else { throw OPMLTransferError.invalidDocument }
            let entries = try OPMLParser.parse(data: data)
            var imported = 0
            var failed = 0
            for (index, entry) in entries.enumerated() {
                do {
                    try await PodcastLibraryService.importArchive(
                        from: entry.feedURL.absoluteString,
                        in: modelContext,
                        saveChanges: false
                    )
                    imported += 1
                } catch {
                    failed += 1
                }
                // Let the interface process progress during large OPML imports.
                if index > 0 && index.isMultiple(of: 8) {
                    await Task.yield()
                }
            }
            // Commit the imported library once instead of saving every feed.
            try modelContext.save()
            transferMessage = failed == 0
                ? "Import klar. \(imported) poddar har lagts till eller uppdaterats."
                : "Importen är klar: \(imported) poddar tillagda eller uppdaterade, \(failed) kunde inte hämtas."
        } catch {
            transferMessage = error.localizedDescription
        }
    }

    /// Read imported OPML in bounded chunks. Checking the size only after
    /// Data(contentsOf:) would be too late: the oversized file is already in RAM.
    private func readOPMLFileBounded(at url: URL) throws -> Data {
        let maximumBytes = 10 * 1_024 * 1_024
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var data = Data()
        data.reserveCapacity(min(maximumBytes, 64 * 1_024))
        while let chunk = try handle.read(upToCount: 64 * 1_024), !chunk.isEmpty {
            guard data.count <= maximumBytes - chunk.count else {
                throw NSError(domain: "Poddy.OPMLImport", code: 1, userInfo: [NSLocalizedDescriptionKey: "OPML-filen är större än 10 MB."])
            }
            data.append(chunk)
        }
        return data
    }

    private func exportOPML() {
        do {
            let data = try OPMLExporter.data(from: subscriptions)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("Poddy-prenumerationer.opml")
            try data.write(to: url, options: .atomic)
            shareURL = url
            transferMessage = "OPML-filen är skapad. Tryck på Dela OPML-filen för att spara eller skicka den."
        } catch {
            transferMessage = error.localizedDescription
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title).font(.caption.weight(.bold)).tracking(1.1).foregroundStyle(PoddyTheme.secondaryInk)
    }

    private func settingsRow(_ title: String, detail: String, symbol: String, isComingSoon: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(PoddyTheme.turquoise)
                .frame(width: 34, height: 34)
                .background(PoddyTheme.turquoiseSoft, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(PoddyTheme.ink)
                Text(detail).font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
            }
            Spacer()
            if isComingSoon {
                Text("SNART").font(.system(size: 9, weight: .bold)).tracking(0.7)
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .padding(.horizontal, 7).padding(.vertical, 5)
                    .background(PoddyTheme.subtleSurface, in: Capsule())
            }
        }
        .padding(.vertical, 3)
        .opacity(isComingSoon ? 0.72 : 1)
    }
}

#Preview {
    ContentView()
}


private struct PoddyWaveMark: View {
    private let heights: [CGFloat] = [8, 15, 21, 13, 7]

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(Array(heights.enumerated()), id: \.offset) { item in
                Capsule()
                    .fill(PoddyTheme.accent)
                    .frame(width: 3.2, height: item.element)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}
