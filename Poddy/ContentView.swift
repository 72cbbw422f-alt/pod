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
    @State private var showingPlayer = false
    @State private var isMiniPlayerHidden = false
    @State private var lastSavedPosition: TimeInterval = 0
    @AppStorage("poddy.activeEpisodeID") private var persistedActiveEpisodeID = ""
    @AppStorage("poddy.lastPlaybackPosition") private var persistedPlaybackPosition = 0.0
    @AppStorage("poddy.defaultIntroSkipSeconds") private var defaultIntroSkipSeconds = 0.0
    @AppStorage("poddy.defaultOutroSkipSeconds") private var defaultOutroSkipSeconds = 0.0
    @StateObject private var playback = AudioPlaybackController()

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch selectedTab {
                case 0: HomeView(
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
                case 1: InboxView(onPlay: play)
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
            await refreshSubscribedFeedsIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await refreshSubscribedFeedsIfNeeded() }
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
        for subscription in feedsToRefresh {
            do {
                try await PodcastLibraryService.addOrRefresh(from: subscription.feedURL, in: modelContext)
            } catch {
                // Keep going: one unavailable podcast must not block other feeds.
                continue
            }
            // Let SwiftUI process playback controls, scrolling and animations
            // between feed transactions instead of monopolizing the main actor.
            await Task.yield()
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
            if selectedTab == index {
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
            stored.isInCurrent = true
            stored.isInInbox = false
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
            introSkipSeconds: subscription?.introSkipSeconds ?? defaultIntroSkipSeconds,
            outroSkipSeconds: subscription?.outroSkipSeconds ?? defaultOutroSkipSeconds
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
        stored.isInInbox = false
        stored.playbackPosition = 0
        let feedURL = stored.podcastFeedURL
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        if let subscription = try? modelContext.fetch(descriptor).first,
           subscription.deleteAfterListening, !stored.isSaved {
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
    let isPlayingEpisode: (Episode) -> Bool
    let onTogglePlayback: (Episode) -> Void
    @Query(filter: #Predicate<StoredEpisode> { $0.isInInbox || $0.isInCurrent }, sort: \StoredEpisode.firstSeenAt, order: .reverse) private var allEpisodes: [StoredEpisode]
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

                    NavigationLink { InboxView(onPlay: onPlay) } label: {
                        HStack(spacing: 13) {
                            Image(systemName: "tray.fill")
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(PoddyTheme.accent)
                                .frame(width: 48, height: 48)
                                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 15))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Inkorg")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Text(inbox.isEmpty ? "Du är ikapp – inga nya avsnitt" : "\(inbox.count) nya avsnitt väntar på dig")
                                    .font(.system(size: 12))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            Spacer()
                            if !inbox.isEmpty {
                                Text("\(inbox.count)")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .frame(minWidth: 28, minHeight: 28)
                                    .background(PoddyTheme.accent, in: Circle())
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        .padding(13)
                        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 19).stroke(PoddyTheme.separator, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    if !inbox.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("I inkorgen")
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                    .foregroundStyle(PoddyTheme.ink)
                                Spacer()
                                NavigationLink {
                                    InboxView(onPlay: onPlay)
                                } label: {
                                    Text("Visa alla")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.accent)
                                }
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

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("DINA PODDAR").font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(PoddyTheme.secondaryInk)
                            Text("\(subscriptions.count) prenumerationer")
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(PoddyTheme.ink)
                        }
                        Spacer()
                        NavigationLink { LibraryView(onPlay: onPlay) } label: {
                            Image(systemName: "arrow.right").foregroundStyle(PoddyTheme.accent)
                        }
                    }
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
                        if !inbox.isEmpty {
                            Text(inbox.count > 99 ? "99+" : "\(inbox.count)")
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
    @State private var selectedCategory: DiscoverCategory?
    @State private var popularPodcasts: [ApplePodcastChartItem] = []
    @State private var newPodcasts: [ApplePodcastChartItem] = []
    @State private var isLoadingPopular = false
    @State private var isLoadingNew = false
    @Query private var listeningHistory: [StoredEpisode]
    @Query private var subscriptions: [PodcastSubscription]

    init(onAddPodcast: @escaping (String) async throws -> Void, onPlay: @escaping (Episode) -> Void, resetToken: Int) {
        self.onAddPodcast = onAddPodcast
        self.onPlay = onPlay
        self.resetToken = resetToken

        // Discovery recommendations only need a recent sample of listened-to
        // episodes. Loading the entire 10k+ episode archive here causes expensive
        // SwiftData observation and repeated text scoring whenever this view redraws.
        var history = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.isPlayed || $0.playbackPosition > 60 },
            sortBy: [SortDescriptor(\.firstSeenAt, order: .reverse)]
        )
        history.fetchLimit = 200
        _listeningHistory = Query(history)
    }

    private func isSubscribed(_ result: PodcastDirectoryResult) -> Bool {
        guard let feedURL = result.feedURL else { return false }
        return subscriptions.contains { $0.feedURL == feedURL }
    }
    private let topics = ["Populära", "Nyheter", "True Crime", "Historia"]
    private var visibleResults: [PodcastDirectoryResult] { results }

    private var personalizedSuggestions: [(title: String, query: String, detail: String)] {
        let listened = listeningHistory.filter { $0.isPlayed || $0.playbackPosition > 60 }
        guard !listened.isEmpty else { return [] }

        // A topic should be supported by more than one show when possible.
        // This prevents a single podcast with many episodes from defining the whole profile.
        let candidates: [(String, String, String, [String])] = [
            ("True Crime", "true crime", "brott, utredningar och dokumentärer", ["true crime", "krim", "mord", "brott", "rättegång", "polis", "spår"]),
            ("Historia", "historia", "historia, historiska händelser och människor", ["historia", "historisk", "krig", "viking", "romarriket", "andra världskriget"]),
            ("Samhälle", "samhälle", "samhälle, politik och aktuella frågor", ["samhälle", "politik", "nyheter", "debatt", "dokumentär"]),
            ("Vetenskap", "vetenskap", "vetenskap, forskning och teknik", ["vetenskap", "forskning", "science", "rymden", "psykologi", "teknik"]),
            ("Hälsa", "hälsa", "hälsa, träning och välmående", ["hälsa", "träning", "meditation", "välmående", "kost", "relationer"])
        ]

        let scored = candidates.compactMap { candidate -> (title: String, query: String, detail: String, podcastCount: Int, episodeCount: Int)? in
            let matchingEpisodes = listened.filter { episode in
                let searchableText = "\(episode.podcastTitle) \(episode.title) \(episode.summary)"
                    .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                return candidate.3.contains { keyword in
                    searchableText.contains(keyword.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current))
                }
            }
            guard !matchingEpisodes.isEmpty else { return nil }

            let matchingPodcasts = Set(matchingEpisodes.map(\.podcastFeedURL)).count
            let detail = matchingPodcasts == 1
                ? "Hittat i 1 podd och \(matchingEpisodes.count) avsnitt"
                : "Hittat i \(matchingPodcasts) poddar och \(matchingEpisodes.count) avsnitt"
            return (candidate.0, candidate.1, detail, matchingPodcasts, matchingEpisodes.count)
        }

        return scored.sorted {
            if $0.podcastCount != $1.podcastCount { return $0.podcastCount > $1.podcastCount }
            if $0.episodeCount != $1.episodeCount { return $0.episodeCount > $1.episodeCount }
            return $0.title < $1.title
        }
        .prefix(3)
        .map { (title: $0.title, query: $0.query, detail: $0.detail) }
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
                        Text(message).font(.system(size: 12)).foregroundStyle(PoddyTheme.secondaryInk)
                    }

                    if results.isEmpty && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !personalizedSuggestions.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Baserat på vad du lyssnat på")
                                        .font(PoddyTheme.sectionFont())
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text("Personliga spår från din lyssningshistorik")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                Spacer()
                                Image(systemName: "sparkles")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                            }
                            ForEach(personalizedSuggestions, id: \.query) { suggestion in
                                Button {
                                    selectedCategory = categoryForSuggestion(suggestion.title)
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

                    if results.isEmpty && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSearching {
                        ContentUnavailableView.search(text: query)
                            .frame(maxWidth: .infinity, minHeight: 180)
                    } else if results.isEmpty {
                        chartSection("Populära poddar", subtitle: "Sveriges topplista just nu", podcasts: popularPodcasts, style: .ranked)
                        chartSection("Nya poddar", subtitle: "Nya röster att upptäcka", podcasts: newPodcasts, style: .new)

                        VStack(alignment: .leading, spacing: 13) {
                            HStack {
                                Text("Utforska kategorier")
                                    .font(PoddyTheme.sectionFont()).foregroundStyle(PoddyTheme.ink)
                                Spacer()
                            }
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                categoryTile(DiscoverCategory(title: "Samhälle", genreID: 1324, subtitle: "Samtid, politik och kultur"), symbol: "building.2.fill", color: Color(red: 0.45, green: 0.38, blue: 0.59))
                                categoryTile(DiscoverCategory(title: "Historia", genreID: 1487, subtitle: "Historiska händelser och personer"), symbol: "hourglass", color: Color(red: 0.48, green: 0.34, blue: 0.24))
                                categoryTile(DiscoverCategory(title: "Krim", genreID: 1488, subtitle: "Brott, mysterier och utredningar"), symbol: "scope", color: Color(red: 0.77, green: 0.25, blue: 0.12))
                                categoryTile(DiscoverCategory(title: "Hälsa", genreID: 1512, subtitle: "Hälsa, träning och välmående"), symbol: "leaf.fill", color: Color(red: 0.30, green: 0.47, blue: 0.28))
                                categoryTile(DiscoverCategory(title: "Nyheter", genreID: 1489, subtitle: "Sverige och världen"), symbol: "newspaper.fill", color: Color(red: 0.25, green: 0.43, blue: 0.58))
                                categoryTile(DiscoverCategory(title: "Vetenskap", genreID: 1533, subtitle: "Forskning och upptäckter"), symbol: "atom", color: Color(red: 0.23, green: 0.49, blue: 0.55))
                                categoryTile(DiscoverCategory(title: "Teknik", genreID: 1318, subtitle: "Digitalt, prylar och framtid"), symbol: "desktopcomputer", color: Color(red: 0.31, green: 0.38, blue: 0.62))
                                categoryTile(DiscoverCategory(title: "Humor", genreID: 1303, subtitle: "Komik och underhållning"), symbol: "face.smiling.fill", color: Color(red: 0.70, green: 0.43, blue: 0.22))
                                categoryTile(DiscoverCategory(title: "Kultur", genreID: 1301, subtitle: "Konst, böcker och kultur"), symbol: "theatermasks.fill", color: Color(red: 0.52, green: 0.35, blue: 0.55))
                                categoryTile(DiscoverCategory(title: "Sport", genreID: 1545, subtitle: "Sport och prestation"), symbol: "sportscourt.fill", color: Color(red: 0.30, green: 0.48, blue: 0.34))
                                categoryTile(DiscoverCategory(title: "Barn & familj", genreID: 1305, subtitle: "Berättelser för hela familjen"), symbol: "figure.2.and.child.holdinghands", color: Color(red: 0.66, green: 0.39, blue: 0.49))
                                categoryTile(DiscoverCategory(title: "Företagande", genreID: 1321, subtitle: "Ekonomi, karriär och ledarskap"), symbol: "briefcase.fill", color: Color(red: 0.35, green: 0.42, blue: 0.49))
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("SÖKRESULTAT").font(.system(size: 10, weight: .bold)).tracking(1.25).foregroundStyle(PoddyTheme.secondaryInk)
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
                                            if result.feedURL == nil {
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
                                        if result.feedURL != nil && !isSubscribed(result) {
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
            .navigationDestination(item: $selectedCategory) { category in
                PodcastCategoryBrowseView(
                    category: category,
                    isSubscribed: isSubscribed,
                    onAddPodcast: onAddPodcast,
                    onPlay: onPlay
                )
            }
            .sheet(item: $selectedResult) { result in
                PodcastDirectoryDetailView(result: result, isAlreadySubscribed: isSubscribed(result), onAddPodcast: onAddPodcast, onPlay: onPlay)
            }
            .task { await loadDiscoverCharts() }
            .onChange(of: resetToken) { _, _ in
                resetToDiscoverHome()
                if popularPodcasts.isEmpty || newPodcasts.isEmpty {
                    Task { await loadDiscoverCharts() }
                }
            }
            .onChange(of: query) { _, value in
                activeSearchID = UUID()
                isSearching = false
                results = []
                message = nil
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    guard query.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
                    await search()
                }
            }
        }
    }

    private func resetToDiscoverHome() {
        activeSearchID = UUID()
        isSearching = false
        query = ""
        results = []
        message = nil
        selectedResult = nil
    }

    @MainActor private func loadDiscoverCharts() async {
        // Await both requests here. The previous fire-and-forget Tasks marked
        // the load as started before either shelf had data, which prevented a
        // retry after a temporary network/API failure.
        guard !isLoadingPopular && !isLoadingNew else { return }
        isLoadingPopular = true
        isLoadingNew = true

        async let popularRequest = fetchAppleChart("top")
        async let newRequest = fetchAppleChart("new-releases")
        let (popular, newest) = await (popularRequest, newRequest)

        popularPodcasts = popular
        newPodcasts = newest
        isLoadingPopular = false
        isLoadingNew = false
    }

    private func fetchAppleChart(_ chart: String) async -> [ApplePodcastChartItem] {
        guard let url = URL(string: "https://rss.applemarketingtools.com/api/v2/se/podcasts/\(chart)/25/podcasts.json") else { return [] }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            request.cachePolicy = .returnCacheDataElseLoad
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            return try JSONDecoder().decode(ApplePodcastChartResponse.self, from: data).feed.results
        } catch {
            return []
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
                if podcasts.isEmpty && (title == "Populära poddar" ? isLoadingPopular : isLoadingNew) {
                    ProgressView().tint(PoddyTheme.accent)
                }
            }
            if !podcasts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(podcasts.prefix(10).enumerated()), id: \.element.id) { index, podcast in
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
                                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold))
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
                            .accessibilityLabel("Visa \(podcast.name), \(podcast.artistName)")
                        }
                    }
                    .padding(.vertical, 1)
                }
            } else if (title == "Populära poddar" ? isLoadingPopular : isLoadingNew) {
                // Keep the skeleton cards inside a horizontal viewport. An unconstrained
                // HStack here expands the parent ScrollView beyond the device width,
                // shifting and clipping every section on the Discover page.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(0..<3, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 8) {
                                RoundedRectangle(cornerRadius: 18).fill(PoddyTheme.subtleSurface).frame(width: 132, height: 132)
                                RoundedRectangle(cornerRadius: 4).fill(PoddyTheme.subtleSurface).frame(width: 112, height: 9)
                                RoundedRectangle(cornerRadius: 4).fill(PoddyTheme.subtleSurface).frame(width: 76, height: 7)
                            }
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 9) {
                    Image(systemName: "wifi.slash").foregroundStyle(PoddyTheme.secondaryInk)
                    Text("Listan kunde inte hämtas just nu.").font(.system(size: 11, weight: .medium)).foregroundStyle(PoddyTheme.secondaryInk)
                    Spacer(minLength: 4)
                    Button("Försök igen") {
                        Task { await loadDiscoverCharts() }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PoddyTheme.accent)
                    .disabled(isLoadingPopular || isLoadingNew)
                }
                .padding(.vertical, 12)
            }
        }
    }


    private func categoryTile(_ category: DiscoverCategory, symbol: String, color: Color) -> some View {
        Button {
            selectedCategory = category
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(category.title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Text("Utforska ämnet")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                }
                Spacer(minLength: 0)
                CategoryArtworkView(title: category.title)
                    .frame(width: 58, height: 58)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 86)
            .background(
                LinearGradient(colors: [color.opacity(0.96), color.opacity(0.76)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(alignment: .topTrailing) {
                Circle()
                    .stroke(.white.opacity(0.12), lineWidth: 1)
                    .frame(width: 74, height: 74)
                    .offset(x: 24, y: -30)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Öppna kategorin \(category.title)")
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

    private func categoryForSuggestion(_ title: String) -> DiscoverCategory {
        switch title {
        case "Historia":
            return DiscoverCategory(title: "Historia", genreID: 1487, subtitle: "Historiska händelser och personer")
        case "Samhälle":
            return DiscoverCategory(title: "Samhälle", genreID: 1324, subtitle: "Samtid, politik och kultur")
        case "Hälsa":
            return DiscoverCategory(title: "Hälsa", genreID: 1512, subtitle: "Hälsa, träning och välmående")
        case "Vetenskap":
            return DiscoverCategory(title: "Vetenskap", genreID: 1533, subtitle: "Forskning, teknik och upptäckter")
        default:
            return DiscoverCategory(title: "Krim", genreID: 1488, subtitle: "Brott, mysterier och utredningar")
        }
    }

    @MainActor private func openChartPodcast(_ podcast: ApplePodcastChartItem) async {
        guard let id = Int(podcast.id) else {
            message = "Podden kunde inte öppnas just nu."
            return
        }
        // Open a detail page even if Apple's lookup endpoint is temporarily
        // unavailable. Chart data already contains the essential identity and artwork.
        let chartFallback = PodcastDirectoryResult(
            id: id,
            title: podcast.name,
            artist: podcast.artistName,
            feedURL: nil,
            artworkURL: podcast.artworkURL,
            genre: nil
        )
        guard var components = URLComponents(string: "https://itunes.apple.com/lookup") else {
            selectedResult = chartFallback
            return
        }
        components.queryItems = [URLQueryItem(name: "id", value: String(id)), URLQueryItem(name: "country", value: "se")]
        guard let url = components.url else {
            selectedResult = chartFallback
            return
        }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 200,
               let result = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: data).results.first {
                selectedResult = result
            } else {
                selectedResult = chartFallback
            }
        } catch {
            selectedResult = chartFallback
        }
    }

    @MainActor private func quickSubscribe(_ result: PodcastDirectoryResult) async {
        guard let feedURL = result.feedURL, addingID == nil else { return }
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
            guard var components = URLComponents(string: "https://itunes.apple.com/search") else {
                throw PodcastDirectoryError.invalidEndpoint
            }
            // Search the Swedish catalogue first, then retry the broader Apple
            // catalogue if it returns no matches. Some Swedish publishers are
            // indexed inconsistently between storefronts.
            var found: [PodcastDirectoryResult] = []
            let countries: [String?] = ["se", nil]
            for country in countries {
                guard activeSearchID == searchID else { return }
                var items = [
                    URLQueryItem(name: "term", value: term),
                    URLQueryItem(name: "entity", value: "podcast"),
                    URLQueryItem(name: "limit", value: "50")
                ]
                if let country { items.append(URLQueryItem(name: "country", value: country)) }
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
                found = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: data).results
                if !found.isEmpty { break }
            }
            results = found
            if results.isEmpty { message = "Inga poddar hittades. Prova ett annat sökord." }
        } catch is CancellationError { return }
        catch {
            guard activeSearchID == searchID else { return }
            message = "Sökningen kunde inte genomföras. Kontrollera anslutningen och försök igen."
        }
    }
}

private struct DiscoverCategory: Hashable, Identifiable {
    let title: String
    let genreID: Int
    let subtitle: String
    var id: Int { genreID }
}

private struct PodcastCategoryBrowseView: View {
    let category: DiscoverCategory
    let isSubscribed: (PodcastDirectoryResult) -> Bool
    let onAddPodcast: (String) async throws -> Void
    let onPlay: (Episode) -> Void
    @State private var podcasts: [PodcastDirectoryResult] = []
    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var selectedPodcast: PodcastDirectoryResult?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(category.title)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(PoddyTheme.ink)
                    Text(category.subtitle)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isLoading {
                    ProgressView("Hämtar poddar…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if loadFailed {
                    ContentUnavailableView("Kunde inte hämta kategorin", systemImage: "wifi.slash", description: Text("Kontrollera anslutningen och försök igen."))
                        .frame(minHeight: 220)
                    Button("Försök igen") { Task { await loadCategory() } }
                        .buttonStyle(.borderedProminent)
                        .tint(PoddyTheme.accent)
                } else if podcasts.isEmpty {
                    ContentUnavailableView("Inga poddar hittades", systemImage: "mic.slash", description: Text("Det finns inga tillgängliga poddar i den här kategorin just nu."))
                        .frame(minHeight: 220)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(podcasts) { podcast in
                            Button { selectedPodcast = podcast } label: {
                                HStack(spacing: 13) {
                                    AsyncImage(url: podcast.artworkURL) { phase in
                                        if let image = phase.image { image.resizable().scaledToFill() }
                                        else { RoundedRectangle(cornerRadius: 13).fill(PoddyTheme.subtleSurface).overlay(Image(systemName: "waveform").foregroundStyle(PoddyTheme.accent)) }
                                    }
                                    .frame(width: 76, height: 76)
                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(podcast.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(PoddyTheme.ink).lineLimit(2)
                                        Text(podcast.artist).font(.system(size: 12)).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                                        Text(isSubscribed(podcast) ? "I biblioteket" : "Visa podd")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.accent)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                .padding(11)
                                .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedPodcast) { podcast in
            PodcastDirectoryDetailView(result: podcast, isAlreadySubscribed: isSubscribed(podcast), onAddPodcast: onAddPodcast, onPlay: onPlay)
        }
        .task { await loadCategory() }
    }

    @MainActor private func loadCategory() async {
        isLoading = true
        loadFailed = false
        podcasts = []
        defer { isLoading = false }

        guard let endpoint = URL(string: "https://itunes.apple.com/search") else {
            loadFailed = true
            return
        }

        // Keep Apple's genre ID as the actual category filter. The descriptive
        // term helps relevance on the first pass, while the generic fallback
        // prevents a narrow phrase from hiding otherwise valid genre results.
        let categoryTerm: String
        switch category.genreID {
        case 1301: categoryTerm = "arts culture podcast"
        case 1321: categoryTerm = "business entrepreneurship podcast"
        case 1303: categoryTerm = "comedy humor podcast"
        case 1512: categoryTerm = "health fitness podcast"
        case 1487: categoryTerm = "history podcast"
        case 1305: categoryTerm = "kids family podcast"
        case 1489: categoryTerm = "news current affairs podcast"
        case 1533: categoryTerm = "science podcast"
        case 1324: categoryTerm = "society culture podcast"
        case 1545: categoryTerm = "sports podcast"
        case 1318: categoryTerm = "technology podcast"
        case 1488: categoryTerm = "true crime podcast"
        default: categoryTerm = "\(category.title) podcast"
        }

        let attempts: [(country: String?, term: String)] = [
            ("se", categoryTerm),
            ("se", "podcast"),
            (nil, categoryTerm),
            (nil, "podcast")
        ]
        var receivedValidResponse = false

        for attempt in attempts {
            guard !Task.isCancelled else { return }
            var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
            var queryItems = [
                URLQueryItem(name: "term", value: attempt.term),
                URLQueryItem(name: "entity", value: "podcast"),
                URLQueryItem(name: "genreId", value: String(category.genreID)),
                URLQueryItem(name: "limit", value: "50")
            ]
            if let country = attempt.country {
                queryItems.append(URLQueryItem(name: "country", value: country))
            }
            components?.queryItems = queryItems
            guard let url = components?.url else { continue }

            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                request.cachePolicy = .returnCacheDataElseLoad
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled else { return }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }

                receivedValidResponse = true
                let matches = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: data).results
                if !matches.isEmpty {
                    podcasts = matches
                    return
                }
            } catch is CancellationError {
                return
            } catch {
                // A failed storefront/term combination must not prevent the
                // remaining fallbacks from finding the same Apple genre.
                continue
            }
        }

        loadFailed = !receivedValidResponse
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
                        .disabled(isAdding || result.feedURL == nil)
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
                                            persistentID: "\(result.feedURL ?? "")#\(episode.id)",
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
                    if result.feedURL == nil {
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
        .task(id: result.feedURL) { await loadPreview() }
    }

    @MainActor private func loadPreview() async {
        guard let feedURL = result.feedURL else { return }
        isLoadingPreview = true
        defer { isLoadingPreview = false }
        do {
            previewFeed = try await PodcastLibraryService.preview(from: feedURL)
        } catch {
            errorMessage = "Kunde inte hämta avsnitten: \(error.localizedDescription)"
        }
    }

    @MainActor private func addPodcast() {
        guard let feedURL = result.feedURL else { return }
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
                do { fileData = try Data(contentsOf: coordinatedURL) }
                catch { readError = error }
            }
            if let coordinationError { throw coordinationError }
            if let readError { throw readError }
            guard let data = fileData else { throw OPMLTransferError.invalidDocument }
            let entries = try OPMLParser.parse(data: data)
            var imported = 0
            var failed = 0
            for entry in entries {
                do {
                    try await PodcastLibraryService.addOrRefresh(from: entry.feedURL.absoluteString, in: modelContext)
                    imported += 1
                } catch {
                    failed += 1
                }
            }
            transferMessage = failed == 0
                ? "Import klar. \(imported) poddar har lagts till eller uppdaterats."
                : "Importen är klar: \(imported) poddar tillagda eller uppdaterade, \(failed) kunde inte hämtas."
        } catch {
            transferMessage = error.localizedDescription
        }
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


/// Bespoke vector illustrations for Discover categories. Drawn locally with
/// SwiftUI primitives so they are crisp at every display scale and need no
/// downloaded artwork, bundled raster assets or SF Symbol placeholders.
private struct CategoryArtworkView: View {
    let title: String

    private var kind: Int {
        switch title {
        case "Samhälle": return 0
        case "Historia": return 1
        case "Krim": return 2
        case "Hälsa": return 3
        case "Nyheter": return 4
        case "Vetenskap": return 5
        case "Teknik": return 6
        case "Humor": return 7
        case "Kultur": return 8
        case "Sport": return 9
        case "Barn & familj": return 10
        default: return 11
        }
    }

    var body: some View {
        Canvas { context, size in
            let white = Color.white.opacity(0.94)
            let soft = Color.white.opacity(0.34)
            let w = size.width
            let h = size.height
            func line(_ points: [CGPoint], width: CGFloat = 2.2, color: Color = white) {
                guard let first = points.first else { return }
                var path = Path()
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            func circle(_ x: CGFloat, _ y: CGFloat, _ d: CGFloat, fill: Color? = nil, stroke: Color = white, width: CGFloat = 2) {
                let rect = CGRect(x: x, y: y, width: d, height: d)
                let path = Path(ellipseIn: rect)
                if let fill { context.fill(path, with: .color(fill)) }
                context.stroke(path, with: .color(stroke), lineWidth: width)
            }
            func rounded(_ rect: CGRect, radius: CGFloat = 4, fill: Color? = nil) {
                let path = Path(roundedRect: rect, cornerRadius: radius)
                if let fill { context.fill(path, with: .color(fill)) }
                context.stroke(path, with: .color(white), lineWidth: 2)
            }

            switch kind {
            case 0: // Society: connected people
                line([CGPoint(x: w*0.2,y: h*0.7),CGPoint(x: w*0.5,y: h*0.42),CGPoint(x: w*0.8,y: h*0.7)], width: 2.5, color: soft)
                circle(w*0.08,h*0.12,w*0.27,fill:soft)
                circle(w*0.365,h*0.02,w*0.29,fill:soft)
                circle(w*0.66,h*0.12,w*0.27,fill:soft)
                line([CGPoint(x:w*0.1,y:h*0.83),CGPoint(x:w*0.9,y:h*0.83)],width:3)
            case 1: // History: hourglass and timeline
                line([CGPoint(x:w*0.22,y:h*0.13),CGPoint(x:w*0.78,y:h*0.13)],width:3)
                line([CGPoint(x:w*0.22,y:h*0.87),CGPoint(x:w*0.78,y:h*0.87)],width:3)
                line([CGPoint(x:w*0.28,y:h*0.16),CGPoint(x:w*0.72,y:h*0.84),CGPoint(x:w*0.28,y:h*0.84),CGPoint(x:w*0.72,y:h*0.16)],width:2.5)
                line([CGPoint(x:w*0.36,y:h*0.5),CGPoint(x:w*0.64,y:h*0.5)],width:2,color:soft)
            case 2: // Crime: magnifying glass and evidence dot
                circle(w*0.12,h*0.08,w*0.56,stroke:white,width:3)
                line([CGPoint(x:w*0.59,y:h*0.59),CGPoint(x:w*0.9,y:h*0.9)],width:5)
                circle(w*0.32,h*0.28,w*0.14,fill:soft,stroke:soft)
            case 3: // Health: heart and pulse
                var heart = Path()
                heart.move(to: CGPoint(x:w*0.5,y:h*0.83))
                heart.addCurve(to: CGPoint(x:w*0.13,y:h*0.36), control1: CGPoint(x:w*0.05,y:h*0.62), control2: CGPoint(x:w*0.03,y:h*0.32))
                heart.addCurve(to: CGPoint(x:w*0.5,y:h*0.3), control1: CGPoint(x:w*0.27,y:h*0.08), control2: CGPoint(x:w*0.42,y:h*0.18))
                heart.addCurve(to: CGPoint(x:w*0.87,y:h*0.36), control1: CGPoint(x:w*0.58,y:h*0.18), control2: CGPoint(x:w*0.73,y:h*0.08))
                heart.addCurve(to: CGPoint(x:w*0.5,y:h*0.83), control1: CGPoint(x:w*0.97,y:h*0.62), control2: CGPoint(x:w*0.95,y:h*0.32))
                context.stroke(heart,with:.color(white),style:StrokeStyle(lineWidth:2.6,lineCap:.round,lineJoin:.round))
                line([CGPoint(x:w*0.08,y:h*0.55),CGPoint(x:w*0.32,y:h*0.55),CGPoint(x:w*0.43,y:h*0.4),CGPoint(x:w*0.56,y:h*0.68),CGPoint(x:w*0.68,y:h*0.48),CGPoint(x:w*0.92,y:h*0.48)],width:2,color:soft)
            case 4: // News: newspaper sheet
                rounded(CGRect(x:w*0.18,y:h*0.08,width:w*0.64,height:h*0.82),radius:5)
                rounded(CGRect(x:w*0.28,y:h*0.2,width:w*0.25,height:h*0.24),radius:2,fill:soft)
                line([CGPoint(x:w*0.6,y:h*0.23),CGPoint(x:w*0.74,y:h*0.23)],width:2)
                line([CGPoint(x:w*0.6,y:h*0.34),CGPoint(x:w*0.74,y:h*0.34)],width:2)
                for y in [CGFloat(0.57), CGFloat(0.68), CGFloat(0.79)] { line([CGPoint(x:w*0.28,y:h*y),CGPoint(x:w*0.73,y:h*y)],width:2,color:soft) }
            case 5: // Science: atom
                for angle in [CGFloat(0),CGFloat.pi/3,CGFloat(2) * .pi / 3] {
                    var path = Path()
                    path.addEllipse(in:CGRect(x:w*0.12,y:h*0.31,width:w*0.76,height:h*0.38))
                    context.stroke(path.applying(CGAffineTransform(translationX: -w*0.5, y: -h*0.5).rotated(by: angle).translatedBy(x: w*0.5, y: h*0.5)),with:.color(white),lineWidth:1.8)
                }
                circle(w*0.43,h*0.43,w*0.14,fill:white,stroke:white)
            case 6: // Technology: circuit board
                rounded(CGRect(x:w*0.25,y:h*0.25,width:w*0.5,height:h*0.5),radius:7,fill:soft)
                for (a,b,c,d) in [(CGFloat(0.25),CGFloat(0.36),CGFloat(0.08),CGFloat(0.36)),(CGFloat(0.75),CGFloat(0.36),CGFloat(0.92),CGFloat(0.36)),(CGFloat(0.25),CGFloat(0.64),CGFloat(0.08),CGFloat(0.64)),(CGFloat(0.75),CGFloat(0.64),CGFloat(0.92),CGFloat(0.64)),(CGFloat(0.5),CGFloat(0.25),CGFloat(0.5),CGFloat(0.08)),(CGFloat(0.5),CGFloat(0.75),CGFloat(0.5),CGFloat(0.92))] {
                    line([CGPoint(x:w*a,y:h*b),CGPoint(x:w*c,y:h*d)],width:2)
                    circle(w*c-w*0.045,h*d-w*0.045,w*0.09,fill:soft,stroke:white,width:1.5)
                }
            case 7: // Humour: expressive face
                circle(w*0.12,h*0.08,w*0.76,stroke:white,width:2.8)
                circle(w*0.32,h*0.34,w*0.07,fill:white,stroke:white,width:1)
                circle(w*0.61,h*0.34,w*0.07,fill:white,stroke:white,width:1)
                var smile = Path()
                smile.move(to:CGPoint(x:w*0.28,y:h*0.58))
                smile.addQuadCurve(to:CGPoint(x:w*0.72,y:h*0.58),control:CGPoint(x:w*0.5,y:h*0.88))
                context.stroke(smile,with:.color(white),style:StrokeStyle(lineWidth:2.8,lineCap:.round))
            case 8: // Culture: overlapping theatre masks
                circle(w*0.12,h*0.2,w*0.5,fill:soft)
                circle(w*0.39,h*0.2,w*0.5,fill:Color.white.opacity(0.12))
                line([CGPoint(x:w*0.25,y:h*0.43),CGPoint(x:w*0.34,y:h*0.43)],width:2)
                line([CGPoint(x:w*0.56,y:h*0.43),CGPoint(x:w*0.66,y:h*0.43)],width:2)
                line([CGPoint(x:w*0.2,y:h*0.61),CGPoint(x:w*0.43,y:h*0.61)],width:2)
                line([CGPoint(x:w*0.55,y:h*0.62),CGPoint(x:w*0.77,y:h*0.55)],width:2)
            case 9: // Sport: ball and motion
                circle(w*0.12,h*0.12,w*0.68,stroke:white,width:2.8)
                line([CGPoint(x:w*0.2,y:h*0.34),CGPoint(x:w*0.45,y:h*0.47),CGPoint(x:w*0.71,y:h*0.29)],width:1.8,color:soft)
                line([CGPoint(x:w*0.28,y:h*0.72),CGPoint(x:w*0.5,y:h*0.52),CGPoint(x:w*0.72,y:h*0.73)],width:1.8,color:soft)
                line([CGPoint(x:w*0.03,y:h*0.88),CGPoint(x:w*0.24,y:h*0.88)],width:2)
            case 10: // Family: three people
                circle(w*0.37,h*0.08,w*0.25,fill:soft)
                circle(w*0.04,h*0.25,w*0.2,fill:soft)
                circle(w*0.76,h*0.25,w*0.2,fill:soft)
                rounded(CGRect(x:w*0.29,y:h*0.45,width:w*0.42,height:h*0.42),radius:12,fill:soft)
                rounded(CGRect(x:w*0.0,y:h*0.55,width:w*0.28,height:h*0.32),radius:9)
                rounded(CGRect(x:w*0.72,y:h*0.55,width:w*0.28,height:h*0.32),radius:9)
            default: // Business: rising chart
                line([CGPoint(x:w*0.12,y:h*0.86),CGPoint(x:w*0.12,y:h*0.16)],width:2,color:soft)
                line([CGPoint(x:w*0.12,y:h*0.86),CGPoint(x:w*0.9,y:h*0.86)],width:2,color:soft)
                rounded(CGRect(x:w*0.23,y:h*0.58,width:w*0.13,height:h*0.28),radius:3,fill:soft)
                rounded(CGRect(x:w*0.45,y:h*0.39,width:w*0.13,height:h*0.47),radius:3,fill:soft)
                rounded(CGRect(x:w*0.67,y:h*0.17,width:w*0.13,height:h*0.69),radius:3,fill:soft)
                line([CGPoint(x:w*0.22,y:h*0.47),CGPoint(x:w*0.48,y:h*0.27),CGPoint(x:w*0.7,y:h*0.12),CGPoint(x:w*0.85,y:h*0.12)],width:2.2)
            }
        }
    }
}
