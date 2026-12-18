import SwiftUI
import SwiftData

private struct PlaybackEventObserver: View {
    @ObservedObject var playback: AudioPlaybackController
    let onTimeChange: (TimeInterval) -> Void
    let onStopped: () -> Void
    let onFinished: () -> Void

    var body: some View {
        Color.clear
            .onChange(of: playback.currentTime) { _, time in onTimeChange(time) }
            .onChange(of: playback.isPlaying) { _, isPlaying in
                if !isPlaying { onStopped() }
            }
            .onChange(of: playback.playbackFinishedCount) { _, _ in onFinished() }
    }
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    // Keep root-level observation bounded: the previous unfiltered query loaded
    // the entire episode archive just to calculate a badge and Discover signature.
    @Query(
        filter: #Predicate<StoredEpisode> { $0.isInInbox && !$0.isNotificationRead }
    )
    private var unreadInboxEpisodes: [StoredEpisode]
    @Query private var discoverHistoryEpisodes: [StoredEpisode]

    init() {
        var descriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.isPlayed || $0.playbackPosition > 60 },
            sortBy: [SortDescriptor(\StoredEpisode.firstSeenAt, order: .reverse)]
        )
        descriptor.fetchLimit = 300
        _discoverHistoryEpisodes = Query(descriptor)
    }

    @State private var isRefreshingFeeds = false
    @State private var selectedEpisode: Episode?
    @State private var selectedTab = 0
    @State private var inboxNavigationResetToken = 0
    @State private var queueNavigationResetToken = 0
    @State private var hasVisitedDiscover = false
    @State private var hasVisitedLibrary = false
    @State private var libraryNavigationResetToken = 0
    @State private var hasVisitedQueue = false
    @State private var discoverResetToken = 0
    @State private var showingPlayer = false
    @State private var isMiniPlayerHidden = false
    @State private var queuePersistenceError: String?
    @State private var lastSavedPosition: TimeInterval = 0
    @AppStorage("poddy.activeEpisodeID") private var persistedActiveEpisodeID = ""
    @AppStorage("poddy.lastPlaybackPosition") private var persistedPlaybackPosition = 0.0
    @AppStorage("poddy.defaultIntroSkipSeconds") private var defaultIntroSkipSeconds = 0.0
    @AppStorage("poddy.defaultOutroSkipSeconds") private var defaultOutroSkipSeconds = 0.0
    @State private var playback = AudioPlaybackController()

    @AppStorage(PoddyLanguage.preferenceKey) private var languagePreference = PoddyLanguage.system

    private var appLocale: Locale {
        PoddyLanguage.locale(for: languagePreference)
    }

    private var discoverListeningHistorySignature: String {
        discoverHistoryEpisodes
            .map { episode in
                let duration = max(episode.duration ?? 0, 1)
                let progress = min(4, max(0, Int((episode.playbackPosition / duration * 4).rounded(.down))))
                // Recommendation invalidation needs identity and listening progress only.
                // Long titles/summaries made this signature expensive to rebuild whenever
                // SwiftData published unrelated episode or playback changes.
                return "\(episode.stableID):\(episode.isPlayed ? 1 : 0):\(progress)"
            }
            .joined(separator: "|")
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                // Keep visited tabs mounted. Rebuilding large SwiftData-backed
                // lists on every switch loses scroll state and adds avoidable
                // layout/database work to the interaction.
                InboxView(
                    onPlay: { play($0) },
                    isCurrentEpisode: { selectedEpisode?.persistentID == $0.persistentID },
                    isPlayingEpisode: { selectedEpisode?.persistentID == $0.persistentID && playback.isPlaybackRequested },
                    onTogglePlayback: { episode in
                        if selectedEpisode?.persistentID == episode.persistentID {
                            // Re-selecting the active episode from a list must
                            // also restore the mini-player if it was dismissed.
                            isMiniPlayerHidden = false
                            playback.togglePlayback()
                        } else {
                            play(episode)
                        }
                    },
                    onSeekChapter: { episode, seconds in
                        if selectedEpisode?.persistentID == episode.persistentID {
                            playback.seek(to: seconds)
                        } else {
                            play(episode, startingAt: seconds)
                        }
                    }
                )
                    .environment(\.podcastArtworkLoadingEnabled, selectedTab == 0)
                    .opacity(selectedTab == 0 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 0)
                    .accessibilityHidden(selectedTab != 0)
                    .id(inboxNavigationResetToken)

                if hasVisitedDiscover {
                    DiscoverView(
                        onAddPodcast: addPodcastFromDirectory,
                        onPlay: { play($0) },
                        resetToken: discoverResetToken,
                        listeningHistorySignature: discoverListeningHistorySignature
                    )
                    .environment(\.podcastArtworkLoadingEnabled, selectedTab == 1)
                    .opacity(selectedTab == 1 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 1)
                    .accessibilityHidden(selectedTab != 1)
                }

                if hasVisitedLibrary {
                    LibraryView(
                        onPlay: { play($0) },
                        isPlayingEpisode: { episode in
                            selectedEpisode?.persistentID == episode.persistentID && playback.isPlaybackRequested
                        },
                        onTogglePlayback: { episode in
                            if selectedEpisode?.persistentID == episode.persistentID {
                                // Keep list playback controls and the mini-player
                                // in sync after the listener has dismissed the bar.
                                isMiniPlayerHidden = false
                                playback.togglePlayback()
                            } else {
                                play(episode)
                            }
                        },
                        onSeekChapter: { episode, seconds in
                            if selectedEpisode?.persistentID == episode.persistentID {
                                playback.seek(to: seconds)
                            } else {
                                play(episode, startingAt: seconds)
                            }
                        }
                    )
                    .environment(\.podcastArtworkLoadingEnabled, selectedTab == 2)
                    .opacity(selectedTab == 2 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 2)
                    .accessibilityHidden(selectedTab != 2)
                    // Recreate the library navigation stack when its tab is
                    // selected so a pushed podcast detail never traps the user
                    // below the persistent global tab bar.
                    .id(libraryNavigationResetToken)
                }

                if hasVisitedQueue {
                    QueueView(onPlay: { play($0) })
                        .environment(\.podcastArtworkLoadingEnabled, selectedTab == 3)
                        .opacity(selectedTab == 3 ? 1 : 0)
                        .allowsHitTesting(selectedTab == 3)
                        .accessibilityHidden(selectedTab != 3)
                        .id(queueNavigationResetToken)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            customTabBar
        }
        .tint(PoddyTheme.accent)
        .environment(\.locale, appLocale)
        // Playback time updates once per second. Observe them in a tiny child
        // view so the entire tab hierarchy is not invalidated on every tick.
        .background {
            PlaybackEventObserver(
                playback: playback,
                onTimeChange: { time in persistPlaybackPosition(time, force: false) },
                onStopped: {
                    persistPlaybackPosition(playback.currentTime, force: true)
                },
                onFinished: {
                    persistPlaybackPosition(playback.currentTime, force: true)
                    let finishedEpisodeID = selectedEpisode?.persistentID
                    // The item has completed; it is now safe for the played
                    // policy to remove its local file before queue advancement.
                    EpisodeDownloadService.setActivePlaybackEpisode(nil)
                    markCurrentEpisodePlayed()
                    persistedActiveEpisodeID = ""
                    persistedPlaybackPosition = 0
                    let stopAfterEpisode = playback.consumeQueueStopAfterCurrentEpisode()
                    if !stopAfterEpisode { playNextQueuedEpisode() }

                    // A completed episode should not leave a stale mini player
                    // on screen. Keep the newly selected episode if queue
                    // playback successfully advanced to another item.
                    if selectedEpisode?.persistentID == finishedEpisodeID {
                        selectedEpisode = nil
                        EpisodeDownloadService.setActivePlaybackEpisode(nil)
                        playback.clearCompletedItem()
                    }
                }
            )
            .frame(width: 0, height: 0)
        }
        .alert("Köändringen kunde inte sparas", isPresented: Binding(
            get: { queuePersistenceError != nil },
            set: { if !$0 { queuePersistenceError = nil } }
        )) {
            Button("OK", role: .cancel) { queuePersistenceError = nil }
        } message: {
            Text(queuePersistenceError ?? "Försök igen.")
        }
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let selectedEpisode, !isMiniPlayerHidden {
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
        // Snapshot only feed URLs before suspending. Sorting by oldest refresh
        // time prevents recently added feeds from monopolizing foreground refreshes.
        let feedURLs = subscriptions
            .filter { subscription in
                guard let lastRefresh = subscription.lastRefreshedAt else { return true }
                return now.timeIntervalSince(lastRefresh) >= minimumInterval
            }
            .sorted {
                ($0.lastRefreshedAt ?? .distantPast) < ($1.lastRefreshedAt ?? .distantPast)
            }
            .map(\.feedURL)
        guard !feedURLs.isEmpty else { return }

        isRefreshingFeeds = true
        defer { isRefreshingFeeds = false }
        for feedURL in feedURLs {
            guard !Task.isCancelled else { break }
            do {
                _ = try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
            } catch {
                // Keep going: one unavailable podcast must not block other feeds.
                if Task.isCancelled { break }
                continue
            }
        }
    }

    /// Only unread new episodes are counted; the badge belongs to the Inbox tab.
    private var inboxBadgeCount: Int {
        unreadInboxEpisodes.count
    }

    private var customTabBar: some View {
        HStack(spacing: 0) {
            tabButton("Inkorg", symbol: "tray.full", index: 0)
            tabButton("Upptäck", symbol: "safari", index: 1)
            tabButton("Bibliotek", symbol: "books.vertical", index: 2)
            tabButton("Kö", symbol: "text.line.first.and.arrowtriangle.forward", index: 3)
        }
        .padding(.top, 9)
        .padding(.bottom, 5)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Rectangle().fill(PoddyTheme.separator).frame(height: 0.7) }
    }

    private func tabButton(_ title: String, symbol: String, index: Int) -> some View {
        Button {
            // A tab tap always returns that section to its root. In particular,
            // this pops a pushed podcast detail when the user selects Library.
            switch index {
            case 0: inboxNavigationResetToken += 1
            case 1: discoverResetToken += 1
            case 2: libraryNavigationResetToken += 1
            case 3: queueNavigationResetToken += 1
            default: break
            }
            if selectedTab == index {
            } else {
                if index == 1 { hasVisitedDiscover = true }
                if index == 2 { hasVisitedLibrary = true }
                if index == 3 { hasVisitedQueue = true }
                selectedTab = index
            }
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: symbol)
                        .font(.system(size: 21, weight: selectedTab == index ? .semibold : .regular))
                        .frame(height: 25)
                    if index == 0 && inboxBadgeCount > 0 {
                        Text(inboxBadgeCount > 99 ? "99+" : "\(inboxBadgeCount)")
                            .font(.system(size: 9, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(PoddyTheme.accent, in: Capsule())
                            .offset(x: 10, y: -7)
                            .accessibilityLabel("\(inboxBadgeCount) nya avsnitt")
                    }
                }
                .frame(height: 25)
                Text(LocalizedStringKey(title))
                    .font(.system(size: 10, weight: selectedTab == index ? .semibold : .medium))
            }
            .foregroundStyle(selectedTab == index ? PoddyTheme.accent : PoddyTheme.secondaryInk)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(LocalizedStringKey(title)))
        .accessibilityAddTraits(selectedTab == index ? .isSelected : [])
    }

    @MainActor private func addPodcastFromDirectory(_ feedURL: String) async throws {
        _ = try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
    }

    private func play(_ episode: Episode, startingAt requestedStart: TimeInterval? = nil) {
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
        if let id = episode.persistentID {
            persistedActiveEpisodeID = id
            EpisodeDownloadService.setActivePlaybackEpisode(id)
        }
        isMiniPlayerHidden = false
        removeFromQueue(episode)
        if let stored = storedEpisode(for: episode) {
            // Replaying an item from history makes it active again, but does not
            // put it back in the inbox because playback has already started.
            let wasPlayed = stored.isPlayed
            let previousPosition = stored.playbackPosition
            let wasInCurrent = stored.isInCurrent
            if stored.isPlayed {
                stored.isPlayed = false
                stored.playbackPosition = 0
            }
            // Starting playback does not dismiss an inbox item. It remains
            // there until the listener explicitly archives it or marks it played.
            stored.isInCurrent = true
            do {
                try modelContext.save()
            } catch {
                stored.isPlayed = wasPlayed
                stored.playbackPosition = previousPosition
                stored.isInCurrent = wasInCurrent
                queuePersistenceError = "Uppspelningsstatusen kunde inte sparas: \(error.localizedDescription)"
            }
        }
        let stored = storedEpisode(for: episode)
        let startAt = requestedStart.map { $0.isFinite ? max(0, $0) : 0 } ?? (stored?.playbackPosition ?? 0)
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
            introSkipSeconds: subscription.map { $0.effectiveIntroSkipSeconds(globalDefault: defaultIntroSkipSeconds) } ?? defaultIntroSkipSeconds,
            outroSkipSeconds: subscription.map { $0.effectiveOutroSkipSeconds(globalDefault: defaultOutroSkipSeconds) } ?? defaultOutroSkipSeconds,
            playbackRate: Float(subscription?.effectivePlaybackRate(globalDefault: (UserDefaults.standard.object(forKey: "poddy.playbackRate") as? NSNumber)?.doubleValue ?? 1.0) ?? ((UserDefaults.standard.object(forKey: "poddy.playbackRate") as? NSNumber)?.doubleValue ?? 1.0)),
            voiceBoostEnabled: subscription?.effectiveVoiceBoostEnabled(globalDefault: UserDefaults.standard.bool(forKey: "poddy.voiceBoostEnabled")) ?? UserDefaults.standard.bool(forKey: "poddy.voiceBoostEnabled"),
            onPlaybackRateChange: { rate in
                if let subscription, !subscription.usesGlobalPlaybackRate { subscription.podcastPlaybackRate = Double(rate); try? modelContext.save() }
                else { UserDefaults.standard.set(Double(rate), forKey: "poddy.playbackRate") }
            },
            onVoiceBoostChange: { enabled in
                if let subscription, !subscription.usesGlobalVoiceBoost { subscription.podcastVoiceBoostEnabled = enabled; try? modelContext.save() }
                else { UserDefaults.standard.set(enabled, forKey: "poddy.voiceBoostEnabled") }
            }
        )
    }

    private func removeFromQueue(_ episode: Episode) {
        guard let persistentID = episode.persistentID else { return }
        let allQueueItems: [QueuedEpisode]
        do {
            allQueueItems = try modelContext.fetch(
                FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
            )
        } catch {
            queuePersistenceError = "Kön kunde inte läsas: \(error.localizedDescription)"
            return
        }
        let queuedItems = allQueueItems.filter { $0.episodeID == persistentID }
        guard !queuedItems.isEmpty else { return }
        let previousPositions = allQueueItems.map { ($0, $0.position) }
        for queued in queuedItems {
            modelContext.delete(queued)
        }
        do {
            try normalizeQueuePositions()
            try modelContext.save()
        } catch {
            for queued in queuedItems {
                modelContext.insert(queued)
            }
            for (item, position) in previousPositions {
                item.position = position
            }
            queuePersistenceError = error.localizedDescription
        }
    }

    private func normalizeQueuePositions() throws {
        let remaining = try modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )
        for (index, item) in remaining.enumerated() {
            item.position = index
        }
    }

    private func markCurrentEpisodePlayed() {
        guard let episode = selectedEpisode, let stored = storedEpisode(for: episode) else { return }
        let feedURL = stored.podcastFeedURL
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        let subscription = try? modelContext.fetch(descriptor).first
        let deleteAfterListening = subscription?.effectiveDeleteAfterListening(
            globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultDeleteAfterListening")
        ) ?? false
        let shouldDeleteDownload = deleteAfterListening && !stored.isSaved
        let originalDownloadPath = shouldDeleteDownload && !EpisodeDownloadService.isActivePlaybackEpisode(stored.stableID)
            ? stored.downloadedAudioPath : nil
        let originalDownloadDate = shouldDeleteDownload ? stored.downloadedAt : nil
        let previousPlayed = stored.isPlayed
        let previousInbox = stored.isInInbox
        let previousPosition = stored.playbackPosition
        let previousDownloadPath = stored.downloadedAudioPath
        let previousDownloadDate = stored.downloadedAt

        // Reaching the end is the listener's "marked as played" action.
        // Remove it from the new-episode Inbox in the same transaction so the
        // list and its unread badge update immediately after completion.
        stored.isPlayed = true
        stored.isInInbox = false
        stored.playbackPosition = 0
        if shouldDeleteDownload,
           !EpisodeDownloadService.isActivePlaybackEpisode(stored.stableID) {
            // Persist the played state and cleared download metadata before
            // touching the file. A failed save must leave offline audio intact.
            stored.downloadedAudioPath = nil
            stored.downloadedAt = nil
        }

        do {
            try modelContext.save()
        } catch {
            stored.isPlayed = previousPlayed
            stored.isInInbox = previousInbox
            stored.playbackPosition = previousPosition
            stored.downloadedAudioPath = previousDownloadPath
            stored.downloadedAt = previousDownloadDate
            queuePersistenceError = "Avsnittets lyssningsstatus kunde inte sparas: \(error.localizedDescription)"
            return
        }

        guard let path = originalDownloadPath else { return }
        do {
            if FileManager.default.fileExists(atPath: path) {
                try FileManager.default.removeItem(at: URL(fileURLWithPath: path))
            }
        } catch {
            // Preserve a retryable download record if the file could not be removed.
            stored.downloadedAudioPath = path
            stored.downloadedAt = originalDownloadDate
            do {
                try modelContext.save()
            } catch {
                queuePersistenceError = "Nedladdningen kunde inte återställas efter filfelet: \(error.localizedDescription)"
            }
        }
    }

    private func playNextQueuedEpisode() {
        let descriptor = FetchDescriptor<QueuedEpisode>(
            sortBy: [SortDescriptor(\QueuedEpisode.position, order: .forward)]
        )
        let queuedItems: [QueuedEpisode]
        do {
            queuedItems = try modelContext.fetch(descriptor)
        } catch {
            queuePersistenceError = error.localizedDescription
            return
        }

        let previousPositions = queuedItems.map { ($0, $0.position) }
        var discardedItems: [QueuedEpisode] = []

        for queued in queuedItems {
            let episodeID = queued.episodeID
            let episodeDescriptor = FetchDescriptor<StoredEpisode>(
                predicate: #Predicate { $0.stableID == episodeID }
            )
            let stored: StoredEpisode?
            do {
                stored = try modelContext.fetch(episodeDescriptor).first
            } catch {
                // A failed read is not proof that the episode is stale. Keep the
                // queue entry intact so a transient store error cannot lose it.
                for item in discardedItems {
                    modelContext.insert(item)
                }
                for (item, position) in previousPositions {
                    item.position = position
                }
                queuePersistenceError = "Kunde inte läsa avsnittet i uppspelningskön: \(error.localizedDescription)"
                return
            }

            // Revalidate membership at playback time; only a successful read
            // that confirms stale state is allowed to discard the queue entry.
            guard let stored, stored.isInCurrent, !stored.isPlayed else {
                modelContext.delete(queued)
                discardedItems.append(queued)
                continue
            }

            let episode = makeEpisode(stored)
            guard episode.audioURL != nil else {
                // A broken source must not block later playable queue entries.
                modelContext.delete(queued)
                discardedItems.append(queued)
                continue
            }

            // play(_:) owns queue removal. Do not consume a valid item twice.
            play(episode)
            return
        }

        do {
            try normalizeQueuePositions()
            try modelContext.save()
        } catch {
            for item in discardedItems {
                modelContext.insert(item)
            }
            for (item, position) in previousPositions {
                item.position = position
            }
            queuePersistenceError = error.localizedDescription
        }
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath, EpisodeDownloadService.hasUsableLocalFile(at: path) else { return nil }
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
        // Persist progress often enough for crash recovery without forcing
        // every SwiftData-backed screen to refresh several times per minute.
        // Pauses, episode changes and completion still force an immediate save.
        guard force || abs(safeTime - lastSavedPosition) >= 15 else { return }
        guard let episode = selectedEpisode, let stored = storedEpisode(for: episode) else { return }
        stored.playbackPosition = safeTime
        do {
            try modelContext.save()
            // Advance the retry threshold and app-session snapshot only after
            // SwiftData confirms the position was persisted. Otherwise the old
            // threshold remains and a later playback tick retries the save.
            lastSavedPosition = safeTime
            persistedPlaybackPosition = safeTime
        } catch {
            // Keep the new value staged in the context. Do not mark it as saved:
            // the next forced save or five-second playback tick can retry it.
        }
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
            EpisodeDownloadService.setActivePlaybackEpisode(nil)
            return
        }
        let episode = makeEpisode(stored)
        guard let url = episode.audioURL else {
            persistedActiveEpisodeID = ""
            persistedPlaybackPosition = 0
            EpisodeDownloadService.setActivePlaybackEpisode(nil)
            return
        }
        // Local downloads must still exist; remote feed URLs are valid playback
        // sources even though FileManager.fileExists(atPath:) is false for them.
        let hasPlayableSource = url.isFileURL
            ? EpisodeDownloadService.hasUsableLocalFile(at: url.path)
            : (url.scheme == "https" || url.scheme == "http")
        guard hasPlayableSource else {
            persistedActiveEpisodeID = ""
            persistedPlaybackPosition = 0
            EpisodeDownloadService.setActivePlaybackEpisode(nil)
            return
        }
        selectedEpisode = episode
        EpisodeDownloadService.setActivePlaybackEpisode(id)
        isMiniPlayerHidden = false
        lastSavedPosition = max(0, persistedPlaybackPosition)
        let feedURL = stored.podcastFeedURL
        let subscriptionDescriptor = FetchDescriptor<PodcastSubscription>(
            predicate: #Predicate { $0.feedURL == feedURL }
        )
        let subscription = try? modelContext.fetch(subscriptionDescriptor).first
        playback.load(
            url: url,
            title: episode.title,
            artist: episode.podcast,
            artworkURL: episode.artworkURL,
            startAt: lastSavedPosition,
            introSkipSeconds: subscription.map {
                $0.usesGlobalIntroSkip ? defaultIntroSkipSeconds : $0.introSkipSeconds
            } ?? defaultIntroSkipSeconds,
            outroSkipSeconds: subscription.map {
                $0.usesGlobalOutroSkip ? defaultOutroSkipSeconds : $0.outroSkipSeconds
            } ?? defaultOutroSkipSeconds,
            playbackRate: Float(subscription?.effectivePlaybackRate(globalDefault: (UserDefaults.standard.object(forKey: "poddy.playbackRate") as? NSNumber)?.doubleValue ?? 1.0) ?? ((UserDefaults.standard.object(forKey: "poddy.playbackRate") as? NSNumber)?.doubleValue ?? 1.0)),
            voiceBoostEnabled: subscription?.effectiveVoiceBoostEnabled(globalDefault: UserDefaults.standard.bool(forKey: "poddy.voiceBoostEnabled")) ?? UserDefaults.standard.bool(forKey: "poddy.voiceBoostEnabled"),
            onPlaybackRateChange: { rate in
                if let subscription, !subscription.usesGlobalPlaybackRate { subscription.podcastPlaybackRate = Double(rate); try? modelContext.save() }
                else { UserDefaults.standard.set(Double(rate), forKey: "poddy.playbackRate") }
            },
            onVoiceBoostChange: { enabled in
                if let subscription, !subscription.usesGlobalVoiceBoost { subscription.podcastVoiceBoostEnabled = enabled; try? modelContext.save() }
                else { UserDefaults.standard.set(enabled, forKey: "poddy.voiceBoostEnabled") }
            },
            autoplay: false
        )
    }
}



private struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    let onPlay: (Episode) -> Void
    let isPlayingEpisode: (Episode) -> Bool
    let onTogglePlayback: (Episode) -> Void
    @Query(
        filter: #Predicate<StoredEpisode> { $0.isInInbox },
        sort: [SortDescriptor(\StoredEpisode.firstSeenAt, order: .reverse)]
    )
    private var inboxEpisodes: [StoredEpisode]
    @Query(
        filter: #Predicate<StoredEpisode> { $0.isInCurrent },
        sort: [SortDescriptor(\StoredEpisode.firstSeenAt, order: .reverse)]
    )
    private var currentEpisodes: [StoredEpisode]
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    @Query(sort: \QueuedEpisode.position, order: .forward) private var queue: [QueuedEpisode]
    @State private var isFeaturedDescriptionExpanded = false
    @State private var expandedHomeEpisodeID: String?
    @State private var queuePersistenceError: String?
    private var inbox: [StoredEpisode] { inboxEpisodes }
    private var unreadNotificationCount: Int {
        inbox.filter { !$0.isNotificationRead }.count
    }
    private var inProgress: [StoredEpisode] {
        // currentEpisodes is already fetched in descending firstSeenAt order.
        // Filtering preserves that order, so sorting the full result again on
        // every SwiftUI body evaluation only adds avoidable main-thread work.
        currentEpisodes.filter { !$0.isPlayed && $0.playbackPosition > 5 }
    }
    private var featured: StoredEpisode? {
        inbox.first ?? inProgress.first ?? currentEpisodes.first(where: { !$0.isPlayed })
    }
    private var upcomingQueue: [StoredEpisode] {
        // Build one index instead of scanning the full episode collection for
        // every queued item. Large libraries otherwise make this O(queue × episodes).
        let episodesByID = Dictionary(
            currentEpisodes.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return queue.compactMap { queued in
            guard let episode = episodesByID[queued.episodeID],
                  episode.isInCurrent, !episode.isPlayed else { return nil }
            return episode
        }
    }
    private var featuredPodcastDescription: String {
        guard let featured else { return "" }
        return subscriptions.first(where: { $0.feedURL == featured.podcastFeedURL })?.summary ?? ""
    }

    var body: some View {
        let inProgressEpisodes = inProgress
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    header

                    featuredSection

                    continueListeningSection(episodes: inProgressEpisodes)

                    upcomingQueueSection

                    inboxSection

                    subscriptionsFooter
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
            .alert("Köändringen kunde inte sparas", isPresented: Binding(
                get: { queuePersistenceError != nil },
                set: { if !$0 { queuePersistenceError = nil } }
            )) {
                Button("OK", role: .cancel) { queuePersistenceError = nil }
            } message: {
                Text(queuePersistenceError ?? "Försök igen.")
            }
            // Keep startup interaction responsive. Feed refresh remains available
            // from the library; importing large archives here can block SwiftData
            // work on the main actor while the home screen is opening.

        }
    }


    @ViewBuilder
    private var featuredSection: some View {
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
    }

    @ViewBuilder
    private func continueListeningSection(episodes: [StoredEpisode]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text("Fortsätt lyssna")
                                        .font(.system(size: 21, weight: .bold, design: .rounded))
                                        .foregroundStyle(PoddyTheme.ink)
                                    Spacer()
                                    if !episodes.isEmpty {
                                        Text("\(episodes.count) pågående")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.secondaryInk)
                                            .monospacedDigit()
                                    }
                                }
        
                                if episodes.isEmpty {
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
                                    ForEach(episodes.prefix(3)) { stored in
                                    continueListeningRow(stored)
                                }
                            }
    }
    }

    /// Keep each listening row's SwiftUI type-checking scope small without changing its actions or layout.
    private func continueListeningRow(_ stored: StoredEpisode) -> some View {
        let rowEpisode = makeEpisode(stored)
        let rowIsPlaying = isPlayingEpisode(rowEpisode)
        return VStack(spacing: 0) {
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
                                                    homeEpisodeAction(rowIsPlaying ? "pause.fill" : "play.fill", rowIsPlaying ? "Pausa" : "Spela") { onTogglePlayback(rowEpisode) }
                                                    homeEpisodeAction("text.line.first.and.arrowtriangle.forward", "Kö") { addToQueue(stored) }
                                                    homeEpisodeAction(stored.isSaved ? "bookmark.fill" : "bookmark", stored.isSaved ? "Sparat" : "Spara") { toggleSaved(stored) }
                                                    homeEpisodeAction(stored.isPlayed ? "arrow.uturn.backward.circle" : "checkmark.circle", stored.isPlayed ? "Ospelat" : "Spelad") {
                                                        setPlayedManually(stored, played: !stored.isPlayed)
                                                    }
                                                    homeEpisodeAction("archivebox", "Arkivera", destructive: true) { archive(stored) }
                                                }
                                                .padding(.vertical, 9)
                                                .overlay(alignment: .top) { Rectangle().fill(PoddyTheme.separator).frame(height: 1) }
                                            }
                                        }
                                    }

    @ViewBuilder
    private var upcomingQueueSection: some View {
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
    }

    @ViewBuilder
    private var inboxSection: some View {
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
                                        let rowEpisode = makeEpisode(stored)
                                        Button { onPlay(rowEpisode) } label: {
                                            HStack(spacing: 11) {
                                                PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: stored.artworkURL, size: 48)
                                                VStack(alignment: .leading, spacing: 3) {
                                                    Text(stored.podcastTitle).font(.system(size: 12, weight: .semibold)).foregroundStyle(PoddyTheme.ink)
                                                    Text(stored.title).font(.system(size: 12)).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                                                }
                                                Spacer(minLength: 4)
                                                Menu {
                                                    Button { onPlay(rowEpisode) } label: {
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
                                                Button { onPlay(rowEpisode) } label: {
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
    }

    @ViewBuilder
    private var subscriptionsFooter: some View {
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
        }
        .padding(.top, 2)
    }

    private func homeEpisodeAction(_ symbol: String, _ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(destructive ? Color.red : PoddyTheme.accent)
                Text(LocalizedStringKey(title)).font(.system(size: 10, weight: .medium))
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
        do {
            guard try modelContext.fetch(descriptor).isEmpty else { return }
            let queued = try modelContext.fetch(FetchDescriptor<QueuedEpisode>())
            let nextPosition = (queued.map(\.position).max() ?? -1) + 1
            let newQueueItem = QueuedEpisode(episodeID: episodeID, position: nextPosition)
            modelContext.insert(newQueueItem)
            saveHomeChanges("Avsnittet kunde inte läggas i kön") {
                modelContext.delete(newQueueItem)
            }
        } catch {
            queuePersistenceError = "Kön kunde inte läsas: \(error.localizedDescription)"
        }
    }

    private func toggleSaved(_ stored: StoredEpisode) {
        let previousValue = stored.isSaved
        stored.isSaved.toggle()
        saveHomeChanges("Sparstatusen kunde inte uppdateras") {
            stored.isSaved = previousValue
        }
    }

    /// Handles the explicit "played" action, including the podcast-specific
    /// delete-after-listening preference. Persist metadata before deleting audio
    /// so a failed database write never destroys an otherwise valid download.
    private func setPlayedManually(_ stored: StoredEpisode, played: Bool) {
        let feedURL = stored.podcastFeedURL
        let descriptor = FetchDescriptor<PodcastSubscription>(
            predicate: #Predicate { $0.feedURL == feedURL }
        )
        let subscription = try? modelContext.fetch(descriptor).first
        let deleteAfterListening = subscription?.effectiveDeleteAfterListening(
            globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultDeleteAfterListening")
        ) ?? false
        let shouldDeleteDownload = played && deleteAfterListening && !stored.isSaved
        let previousPlayed = stored.isPlayed
        let previousCurrent = stored.isInCurrent
        let previousInbox = stored.isInInbox
        let previousPosition = stored.playbackPosition
        let previousPath = stored.downloadedAudioPath
        let previousDate = stored.downloadedAt

        stored.isPlayed = played
        if played {
            stored.isInCurrent = false
            stored.isInInbox = false
            stored.playbackPosition = 0
            if shouldDeleteDownload,
               !EpisodeDownloadService.isActivePlaybackEpisode(stored.stableID) {
                stored.downloadedAudioPath = nil
                stored.downloadedAt = nil
            }
        } else {
            stored.isInCurrent = true
            stored.isInInbox = true
        }

        do {
            try modelContext.save()
        } catch {
            stored.isPlayed = previousPlayed
            stored.isInCurrent = previousCurrent
            stored.isInInbox = previousInbox
            stored.playbackPosition = previousPosition
            stored.downloadedAudioPath = previousPath
            stored.downloadedAt = previousDate
            queuePersistenceError = "Avsnittets status kunde inte sparas: \(error.localizedDescription)"
            return
        }

        guard shouldDeleteDownload,
              !EpisodeDownloadService.isActivePlaybackEpisode(stored.stableID),
              let path = previousPath else { return }
        do {
            if FileManager.default.fileExists(atPath: path) {
                try FileManager.default.removeItem(at: URL(fileURLWithPath: path))
            }
        } catch {
            // Restore retryable download metadata if the file could not be removed.
            stored.downloadedAudioPath = path
            stored.downloadedAt = previousDate
            do {
                try modelContext.save()
            } catch {
                queuePersistenceError = "Nedladdningen kunde inte återställas efter filfelet: \(error.localizedDescription)"
                return
            }
            queuePersistenceError = "Den lokala ljudfilen kunde inte raderas: \(error.localizedDescription)"
        }
    }

    private func archive(_ stored: StoredEpisode) {
        let previousValue = stored.isInInbox
        stored.isInInbox = false
        saveHomeChanges("Avsnittet kunde inte arkiveras") {
            stored.isInInbox = previousValue
        }
    }

    private func saveHomeChanges(_ message: String, onFailure restoreChange: () -> Void) {
        do {
            try modelContext.save()
        } catch {
            restoreChange()
            queuePersistenceError = "\(message): \(error.localizedDescription)"
        }
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath, EpisodeDownloadService.hasUsableLocalFile(at: path) else { return nil }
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
    let listeningHistorySignature: String
    @State private var query = ""
    @FocusState private var isSearchFieldFocused: Bool
    @State private var shouldSearchImmediately = false
    @State private var activeCategoryTitle: String?
    @State private var results: [PodcastDirectoryResult] = []
    @State private var isSearching = false
    @State private var addingID: Int?
    @State private var message: String?
    @State private var activeSearchID = UUID()
    @State private var selectedResult: PodcastDirectoryResult?
    @State private var popularPodcasts: [ApplePodcastChartItem] = []
    @State private var newPodcasts: [ApplePodcastChartItem] = []
    @State private var englishNewPodcasts: [ApplePodcastChartItem] = []
    @State private var isLoadingCharts = false
    @State private var selectedTopChartSource = "combined"
    @State private var showingTopCharts = false
    @State private var combinedTopPodcasts: [ApplePodcastChartItem] = []
    @State private var isLoadingCombinedTopChart = false
    @State private var combinedTopChartError: String?
    @State private var listeningHistory: [StoredEpisode] = []
    @State private var personalizedPodcastRecommendations: [PodcastDirectoryResult] = []
    @State private var personalizedPodcastReasons: [Int: String] = [:]
    @State private var isLoadingPersonalizedPodcasts = false
    @State private var personalizedRecommendationsFailed = false
    @State private var personalizedRequestID = UUID()
    @State private var lastPersonalizedListeningSignature = ""
    @Environment(\.modelContext) private var modelContext
    @Query private var subscriptions: [PodcastSubscription]

    private func isSubscribed(_ result: PodcastDirectoryResult) -> Bool {
        guard let feedURL = result.feedURL else { return false }
        return subscriptions.contains { $0.feedURL == feedURL }
    }
    private var subscriptionSignature: String {
        subscriptions.map(\.feedURL).sorted().joined(separator: "|")
    }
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

        // Normalize each episode once. Previously the same title/summary was
        // folded again for every topic candidate, multiplying text work during
        // SwiftUI body updates.
        let searchableEpisodes = listened.map { episode in
            let text = "\(episode.podcastTitle) \(episode.title) \(episode.summary)"
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            return (episode: episode, searchableText: text)
        }
        let scored = candidates.compactMap { candidate -> (title: String, query: String, detail: String, podcastCount: Int, episodeCount: Int)? in
            let keywords = candidate.3.map {
                $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            }
            let matchingEpisodes = searchableEpisodes.compactMap { item in
                keywords.contains(where: item.searchableText.contains) ? item.episode : nil
            }
            guard !matchingEpisodes.isEmpty else { return nil }

            let matchingPodcasts = Set(matchingEpisodes.map(\.podcastFeedURL)).count
            let detail = matchingPodcasts == 1
                ? "Hittat i 1 podd och \(matchingEpisodes.count) avsnitt"
                : "Hittat i \(matchingPodcasts) poddar och \(matchingEpisodes.count) avsnitt"
            return (candidate.0, candidate.1, detail, matchingPodcasts, matchingEpisodes.count)
        }

        let topicSuggestions = scored.sorted {
            if $0.podcastCount != $1.podcastCount { return $0.podcastCount > $1.podcastCount }
            if $0.episodeCount != $1.episodeCount { return $0.episodeCount > $1.episodeCount }
            return $0.title < $1.title
        }
        .prefix(3)
        .map { (title: $0.title, query: $0.query, detail: $0.detail) }

        // Do not hide recommendations when listening history has no matches
        // among the predefined topic keywords. Seed catalogue searches from
        // recently played shows instead; subscribed shows are filtered later.
        guard topicSuggestions.isEmpty else { return topicSuggestions }
        var seenShows = Set<String>()
        return listened
            .sorted { $0.firstSeenAt > $1.firstSeenAt }
            .compactMap { episode -> (title: String, query: String, detail: String)? in
                let show = episode.podcastTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = show.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                guard !show.isEmpty, seenShows.insert(key).inserted else { return nil }
                return (title: show, query: show, detail: "Liknande poddar baserat på din lyssning")
            }
            .prefix(3)
            .map { $0 }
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
                            .focused($isSearchFieldFocused)
                            .submitLabel(.search)
                            .onSubmit {
                                Task {
                                    await search()
                                    isSearchFieldFocused = false
                                }
                            }
                        if !query.isEmpty {
                            Button {
                                // Invalidate any in-flight request so clearing the field
                                // cannot be followed by stale results from the old query.
                                activeSearchID = UUID()
                                isSearching = false
                                query = ""
                                isSearchFieldFocused = false
                                results = []
                                message = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            .accessibilityLabel("Rensa sökning")
                        }
                        Button {
                            Task {
                                await search()
                                isSearchFieldFocused = false
                            }
                        } label: {
                            if isSearching { ProgressView().tint(PoddyTheme.accent) }
                            else { Text("Sök").font(.system(size: 13, weight: .bold)).foregroundStyle(PoddyTheme.accent) }
                        }
                        .disabled(isSearching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 15)
                    .background(PoddyTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(PoddyTheme.separator, lineWidth: 1))

                    if results.isEmpty && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        topChartsEntryCard
                    }

                    if let message {
                        Text(message).font(.system(size: 12)).foregroundStyle(PoddyTheme.secondaryInk)
                    }

                    if results.isEmpty && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: 13) {
                            Text("Utforska kategorier")
                                .font(PoddyTheme.sectionFont())
                                .foregroundStyle(PoddyTheme.ink)
                            // These eight local illustration tiles are intentionally kept in a
                            // regular stack rather than a lazy grid. The small fixed set does not
                            // need lazy creation, and keeping every image mounted avoids visible
                            // re-creation when the scroll view recalculates its visible cells.
                            VStack(spacing: 10) {
                                HStack(spacing: 10) {
                                    categoryTile("True Crime", searchTerm: "true crime", symbol: "eye.fill", color: Color(red: 0.62, green: 0.25, blue: 0.22))
                                    categoryTile("Historia", searchTerm: "historia", symbol: "hourglass", color: Color(red: 0.48, green: 0.34, blue: 0.24))
                                }
                                HStack(spacing: 10) {
                                    categoryTile("Samhälle", searchTerm: "samhälle", symbol: "building.2.fill", color: Color(red: 0.45, green: 0.38, blue: 0.59))
                                    categoryTile("Vetenskap", searchTerm: "vetenskap", symbol: "atom", color: Color(red: 0.22, green: 0.43, blue: 0.62))
                                }
                                HStack(spacing: 10) {
                                    categoryTile("Teknik", searchTerm: "teknik", symbol: "cpu.fill", color: Color(red: 0.20, green: 0.48, blue: 0.52))
                                    categoryTile("Hälsa", searchTerm: "hälsa", symbol: "heart.fill", color: Color(red: 0.30, green: 0.47, blue: 0.28))
                                }
                                HStack(spacing: 10) {
                                    categoryTile("Sport", searchTerm: "sport", symbol: "figure.run", color: Color(red: 0.62, green: 0.40, blue: 0.18))
                                    categoryTile("Humor", searchTerm: "humor", symbol: "face.smiling.fill", color: Color(red: 0.58, green: 0.38, blue: 0.58))
                                }
                            }
                            // Category artwork is static UI. Do not animate it when
                            // unrelated Discover state (charts, search, recommendations)
                            // changes, and render the illustration stack as one stable layer.
                            .transaction { transaction in
                                transaction.animation = nil
                                transaction.disablesAnimations = true
                            }
                            .drawingGroup()
                        }
                    }

                    if results.isEmpty && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Rekommenderat för dig")
                                        .font(PoddyTheme.sectionFont())
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text("Poddar valda utifrån det du brukar lyssna på")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                Spacer()
                                Image(systemName: "sparkles")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                            }
                            if !personalizedPodcastRecommendations.isEmpty {
                                LazyVStack(spacing: 10) {
                                    ForEach(personalizedPodcastRecommendations) { recommendation in
                                        Button {
                                            selectedResult = recommendation
                                        } label: {
                                            HStack(spacing: 12) {
                                                PodcastArtwork(
                                                    symbol: "waveform", tint: "orange",
                                                    artworkURL: recommendation.artworkURL?.absoluteString,
                                                    size: 58, cornerRadius: 13
                                                )
                                                VStack(alignment: .leading, spacing: 4) {
                                                    Text(recommendation.title)
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(PoddyTheme.ink)
                                                        .lineLimit(2)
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
                                    Text("Kunde inte hämta personliga tips just nu.")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                    Spacer()
                                    Button("Försök igen") {
                                        refreshPersonalizedPodcastRecommendations()
                                    }
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                }
                            } else if personalizedPodcastRecommendations.isEmpty {
                                Text("Vi behöver lite mer lyssningshistorik för att hitta fler poddar.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                        }
                    }
                    if results.isEmpty && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if isSearching {
                            HStack(spacing: 10) {
                                ProgressView().tint(PoddyTheme.accent)
                                Text(activeCategoryTitle.map { "Hämtar poddar inom (\($0))..." } ?? "Söker poddar...")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            .frame(maxWidth: .infinity, minHeight: 150)
                        } else {
                            VStack(spacing: 12) {
                                ContentUnavailableView.search(text: query)
                                    .frame(maxWidth: .infinity, minHeight: 140)
                                if activeCategoryTitle != nil {
                                    Button {
                                        resetToDiscoverHome()
                                    } label: {
                                        Label("Tillbaka till Upptäck", systemImage: "chevron.left")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else if results.isEmpty {
                        chartSection("Populära poddar", subtitle: "Sveriges topplista just nu", podcasts: popularPodcasts, style: .ranked, layout: .horizontal)
                        chartSection("Nya poddar i svenska katalogen", subtitle: "Nyligen uppdaterade poddar i svenska App Store-katalogen", podcasts: newPodcasts, style: .new, layout: .horizontal)
                        chartSection("Nya poddar i amerikanska katalogen", subtitle: "Nyligen uppdaterade poddar i amerikanska App Store-katalogen", podcasts: englishNewPodcasts, style: .new, layout: .horizontal)

                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(alignment: .center) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(activeCategoryTitle.map { "PODDAR INOM \($0.uppercased())" } ?? "SÖKRESULTAT")
                                        .font(.system(size: 10, weight: .bold))
                                        .tracking(1.25)
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                    Text(activeCategoryTitle == nil ? "Hitta och utforska poddar" : "Utvalda poddar från katalogen")
                                        .font(.system(size: 11))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                Spacer()
                                Text("\(visibleResults.count) träffar")
                                    .font(.system(size: 11))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            if activeCategoryTitle != nil {
                                Button {
                                    resetToDiscoverHome()
                                } label: {
                                    Label("Tillbaka till Upptäck", systemImage: "chevron.left")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.accent)
                                }
                                .buttonStyle(.plain)
                            }
                            LazyVStack(spacing: 10) {
                                ForEach(visibleResults) { result in
                                    Button {
                                        selectedResult = result
                                    } label: {
                                        HStack(spacing: 13) {
                                            PodcastArtwork(
                                                symbol: "waveform", tint: "orange",
                                                artworkURL: result.artworkURL?.absoluteString,
                                                size: 70, cornerRadius: 13
                                            )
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
            .simultaneousGesture(
                DragGesture(minimumDistance: 35)
                    .onEnded { value in
                        let horizontal = value.translation.width
                        let vertical = value.translation.height
                        guard activeCategoryTitle != nil,
                              value.startLocation.x < 34,
                              horizontal > 75,
                              horizontal > abs(vertical) * 1.35 else { return }
                        resetToDiscoverHome()
                    }
            )
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selectedResult) { result in
                PodcastDirectoryDetailView(result: result, isAlreadySubscribed: isSubscribed(result), onAddPodcast: onAddPodcast, onPlay: onPlay)
            }
            .sheet(isPresented: $showingTopCharts) {
                NavigationStack {
                    ScrollView(showsIndicators: false) {
                        topChartsSection.padding(18)
                    }
                    .background(PoddyTheme.canvas.ignoresSafeArea())
                    .navigationTitle("Topplistor")
                    .navigationBarTitleDisplayMode(.large)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Stäng") { showingTopCharts = false }
                                .foregroundStyle(PoddyTheme.accent)
                        }
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .scrollDismissesKeyboard(.interactively)
            .task {
                loadListeningHistory()
                lastPersonalizedListeningSignature = personalizedListeningSignature
                await loadDiscoverCharts()
                await loadPersonalizedPodcastRecommendations(requestID: personalizedRequestID)
            }
            .onChange(of: resetToken) { _, _ in
                resetToDiscoverHome()
                if popularPodcasts.isEmpty || newPodcasts.isEmpty {
                    Task { await loadDiscoverCharts() }
                }
                refreshPersonalizedPodcastRecommendations()
            }
            .onChange(of: listeningHistorySignature) { _, _ in
                refreshPersonalizedPodcastRecommendations()
            }
            .onChange(of: subscriptionSignature) { _, _ in
                refreshPersonalizedPodcastRecommendations()
            }
            .onChange(of: query) { _, value in
                activeSearchID = UUID()
                let debounceID = activeSearchID
                isSearching = false
                results = []
                message = nil
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !shouldSearchImmediately { activeCategoryTitle = nil }
                guard !trimmed.isEmpty else {
                    shouldSearchImmediately = false
                    return
                }
                if shouldSearchImmediately {
                    shouldSearchImmediately = false
                    Task { await search() }
                    return
                }
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    guard activeSearchID == debounceID,
                          query.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
                    await search()
                }
            }
        }
    }

    private var topChartsEntryCard: some View {
        Button { showingTopCharts = true } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("PODDY CHARTS").font(.system(size: 9, weight: .heavy)).tracking(1.6).foregroundStyle(Color.white.opacity(0.78))
                    Text("Topplistor").font(.system(size: 21, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text("Upptäck poddarna som trendar just nu").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white.opacity(0.82)).multilineTextAlignment(.leading)
                    HStack(spacing: 5) {
                        Text("UTFORSKA LISTORNA")
                        Image(systemName: "arrow.right")
                    }
                    .font(.system(size: 9, weight: .heavy)).tracking(0.7).foregroundStyle(.white).padding(.top, 5)
                }
                Spacer(minLength: 0)
                ZStack {
                    Circle().fill(LinearGradient(colors: [Color(red: 1.0, green: 0.70, blue: 0.12), Color(red: 0.94, green: 0.30, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 76, height: 76)
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 34, weight: .bold)).foregroundStyle(Color(red: 0.16, green: 0.10, blue: 0.08))
                    Image(systemName: "sparkle").font(.system(size: 16, weight: .bold)).foregroundStyle(.white).offset(x: 31, y: -30)
                }
            }
            .padding(17).frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.12, green: 0.10, blue: 0.11), Color(red: 0.31, green: 0.13, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(alignment: .bottomTrailing) { Circle().stroke(Color.white.opacity(0.08), lineWidth: 1).frame(width: 150, height: 150).offset(x: 42, y: 58) }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Öppna Poddy topplistor")
        .accessibilityHint("Visar topplistor över svenskspråkiga poddar och Apples svenska topplista")
    }

    private var topChartsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    topChartSourceButton("Svenska poddar", id: "combined", symbol: "chart.bar.fill")
                    topChartSourceButton("Apple Podcasts", id: "apple", symbol: "apple.logo")
                }
            }

            if selectedTopChartSource == "combined" {
                if !combinedTopPodcasts.isEmpty {
                    chartSection(
                        "Svenskspråkiga poddar",
                        subtitle: "Topp 10 – sammanvägd lista över poddar på svenska från flera topplistor",
                        podcasts: combinedTopPodcasts,
                        style: .languageRanked
                    )
                } else if isLoadingCombinedTopChart {
                    ProgressView("Hämtar topplistan över svenskspråkiga poddar…")
                        .tint(PoddyTheme.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(combinedTopChartError ?? "Topplistan kunde inte hämtas just nu.")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                        Button("Försök igen") { Task { await loadCombinedTopChart(force: true) } }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PoddyTheme.accent)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Text("Datakälla:")
                        Link("Charthaus (chart.haus)", destination: URL(string: "https://chart.haus")!)
                    }
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    Text("Listan sammanväger offentliga topplistor från bland annat Apple Podcasts, Spotify och Poddindex.")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                chartSection(
                    "Apple Podcasts Sverige",
                    subtitle: "Apples officiella topplista",
                    podcasts: popularPodcasts,
                    style: .ranked
                )
            }
        }
        .task {
            await loadCombinedTopChart()
            if popularPodcasts.isEmpty { await loadDiscoverCharts() }
        }
    }

    private func topChartSourceButton(_ title: String, id: String, symbol: String) -> some View {
        Button {
            selectedTopChartSource = id
            if id == "combined" && combinedTopPodcasts.isEmpty {
                Task { await loadCombinedTopChart() }
            } else if id == "apple" && popularPodcasts.isEmpty {
                Task { await loadDiscoverCharts() }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(LocalizedStringKey(title)).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(selectedTopChartSource == id ? .white : PoddyTheme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(selectedTopChartSource == id ? PoddyTheme.accent : PoddyTheme.surface, in: Capsule())
            .overlay(Capsule().stroke(PoddyTheme.separator, lineWidth: selectedTopChartSource == id ? 0 : 1))
        }
        .buttonStyle(.plain)
    }

    @MainActor private func loadCombinedTopChart(force: Bool = false) async {
        guard !isLoadingCombinedTopChart else { return }
        if !force, !combinedTopPodcasts.isEmpty { return }
        isLoadingCombinedTopChart = true
        combinedTopChartError = nil
        defer { isLoadingCombinedTopChart = false }

        guard let url = URL(string: "https://api.chart.haus/language-charts/sv?limit=10") else {
            combinedTopChartError = "Ogiltig adress till topplistan."
            return
        }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 18
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                combinedTopChartError = "Topplistan svarade inte som förväntat."
                return
            }
            let root = try JSONSerialization.jsonObject(with: data)
            let dictionaries = Self.chartDictionaries(in: root)
            let parsed = dictionaries.compactMap { item -> ApplePodcastChartItem? in
                func string(_ keys: [String]) -> String? {
                    for key in keys {
                        if let value = item[key] as? String, !value.isEmpty { return value }
                    }
                    return nil
                }
                guard let name = string(["title", "name", "podcast_name", "podcastTitle"]) else { return nil }
                let publisher = string(["publisher", "publisher_name", "artist", "author", "creator"]) ?? ""
                let id = string(["id", "uuid", "podcast_id", "slug"]) ?? name
                let artwork = string(["artwork_url", "artwork", "image_url", "image", "cover_url", "thumbnail"])
                    .flatMap(URL.init(string:))
                let page = string(["url", "link", "web_url"]).flatMap(URL.init(string:))
                return ApplePodcastChartItem(
                    id: id,
                    name: name,
                    artistName: publisher,
                    artworkUrl100: artwork,
                    url: page
                )
            }
            var seen = Set<String>()
            let unique = parsed.filter { seen.insert($0.name.lowercased()).inserted }
            guard !unique.isEmpty else {
                combinedTopChartError = "Topplistan hämtades, men formatet kunde inte läsas."
                return
            }
            combinedTopPodcasts = Array(unique.prefix(10))
        } catch {
            combinedTopChartError = "Kunde inte hämta topplistan. Kontrollera anslutningen och försök igen."
        }
    }

    private static func chartDictionaries(in value: Any) -> [[String: Any]] {
        if let array = value as? [Any] {
            return array.flatMap { chartDictionaries(in: $0) }
        }
        guard let dictionary = value as? [String: Any] else { return [] }
        let keys = Set(dictionary.keys)
        if keys.contains("title") || keys.contains("name") || keys.contains("podcast_name") || keys.contains("podcastTitle") {
            return [dictionary]
        }
        return dictionary.values.flatMap { chartDictionaries(in: $0) }
    }

    private func openCategory(title: String, searchTerm: String) {
        activeCategoryTitle = title
        searchImmediately(for: searchTerm)
    }

    private func searchImmediately(for term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard query != trimmed else {
            Task { await search() }
            return
        }
        shouldSearchImmediately = true
        query = trimmed
    }

    private func resetToDiscoverHome() {
        activeCategoryTitle = nil
        shouldSearchImmediately = false
        activeSearchID = UUID()
        isSearching = false
        query = ""
        results = []
        message = nil
        selectedResult = nil
    }

    @MainActor private func loadListeningHistory() {
        // Recommendations only need a representative recent sample. Loading the
        // entire episode archive here makes Discover increasingly expensive for
        // listeners with large OPML imports.
        var descriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.isPlayed || $0.playbackPosition > 60 },
            sortBy: [SortDescriptor(\.firstSeenAt, order: .reverse)]
        )
        descriptor.fetchLimit = 300
        listeningHistory = (try? modelContext.fetch(descriptor)) ?? []
    }


    private var personalizedListeningSignature: String {
        listeningHistory
            .filter { $0.isPlayed || $0.playbackPosition > 60 }
            .map { episode in
                let duration = max(episode.duration ?? 0, 1)
                let progress = min(4, max(0, Int((episode.playbackPosition / duration * 4).rounded(.down))))
                // Identity and progress determine when recommendations need a
                // refresh; podcast titles and summaries do not.
                return "\(episode.stableID):\(episode.isPlayed ? 1 : 0):\(progress)"
            }
            .joined(separator: "|")
    }

    @MainActor private func refreshPersonalizedPodcastRecommendations() {
        loadListeningHistory()
        let signature = personalizedListeningSignature
        guard signature != lastPersonalizedListeningSignature else { return }
        lastPersonalizedListeningSignature = signature
        personalizedRequestID = UUID()
        let requestID = personalizedRequestID
        personalizedPodcastRecommendations = []
        personalizedPodcastReasons = [:]
        personalizedRecommendationsFailed = false
        Task { await loadPersonalizedPodcastRecommendations(requestID: requestID) }
    }

    @MainActor private func loadPersonalizedPodcastRecommendations(requestID: UUID) async {
        guard requestID == personalizedRequestID else { return }
        let suggestions = personalizedSuggestions
        guard !suggestions.isEmpty else {
            isLoadingPersonalizedPodcasts = false
            personalizedRecommendationsFailed = false
            personalizedPodcastRecommendations = []
            personalizedPodcastReasons = [:]
            return
        }

        isLoadingPersonalizedPodcasts = true
        personalizedRecommendationsFailed = false
        defer {
            if requestID == personalizedRequestID {
                isLoadingPersonalizedPodcasts = false
            }
        }

        guard let endpoint = URL(string: "https://itunes.apple.com/search") else {
            personalizedRecommendationsFailed = true
            return
        }

        var collected: [PodcastDirectoryResult] = []
        var reasons: [Int: String] = [:]
        var seenFeedURLs = Set<String>()
        var successfulLookups = 0

        // At most three small catalogue requests; never fetch the full archive.
        for suggestion in suggestions.prefix(3) {
            guard !Task.isCancelled, requestID == personalizedRequestID else { return }
            var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
            components?.queryItems = [
                URLQueryItem(name: "term", value: suggestion.query),
                URLQueryItem(name: "entity", value: "podcast"),
                URLQueryItem(name: "country", value: "se"),
                URLQueryItem(name: "limit", value: "12")
            ]
            guard let url = components?.url else { continue }

            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 12
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled, requestID == personalizedRequestID else { return }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }

                let decoded = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: data)
                successfulLookups += 1
                var countForTopic = 0
                for result in decoded.results {
                    guard let feedURL = result.feedURL,
                          !isSubscribed(result),
                          seenFeedURLs.insert(feedURL).inserted else { continue }
                    collected.append(result)
                    reasons[result.id] = "Matchar \(suggestion.title.lowercased()) – \(suggestion.detail.lowercased())"
                    countForTopic += 1
                    if countForTopic >= 2 || collected.count >= 6 { break }
                }
            } catch {
                // One failed topic lookup must not suppress the other interests.
                continue
            }
            if collected.count >= 6 { break }
        }

        guard !Task.isCancelled, requestID == personalizedRequestID else { return }
        personalizedPodcastRecommendations = Array(collected.prefix(6))
        personalizedPodcastReasons = reasons
        personalizedRecommendationsFailed = successfulLookups == 0
    }

    @MainActor private func loadDiscoverCharts() async {
        guard !isLoadingCharts else { return }

        if popularPodcasts.isEmpty {
            popularPodcasts = ApplePodcastChartCache.load("top")
        }
        if newPodcasts.isEmpty {
            newPodcasts = ApplePodcastChartCache.load("new-releases-se")
        }
        if englishNewPodcasts.isEmpty {
            englishNewPodcasts = ApplePodcastChartCache.load("new-releases-en")
        }

        let refreshPopular = !ApplePodcastChartCache.isFresh("top")
        let refreshSwedish = !ApplePodcastChartCache.isFresh("new-releases-se")
        let refreshEnglish = !ApplePodcastChartCache.isFresh("new-releases-en")
        guard refreshPopular || refreshSwedish || refreshEnglish else { return }

        isLoadingCharts = true
        defer { isLoadingCharts = false }
        await withTaskGroup(of: (String, [ApplePodcastChartItem]).self) { group in
            if refreshPopular {
                group.addTask { ("top", await fetchAppleChart("top")) }
            }
            if refreshSwedish {
                group.addTask { ("new-releases-se", await fetchRecentlyUpdatedPodcasts(country: "se")) }
            }
            if refreshEnglish {
                group.addTask { ("new-releases-en", await fetchRecentlyUpdatedPodcasts(country: "us")) }
            }

            for await (chart, values) in group {
                guard !values.isEmpty else { continue }
                switch chart {
                case "top": popularPodcasts = values
                case "new-releases-se": newPodcasts = values
                case "new-releases-en": englishNewPodcasts = values
                default: continue
                }
                ApplePodcastChartCache.save(values, for: chart)
            }
        }
    }

    /// The iTunes Search API returns catalog shows with their latest release date.
    /// The US storefront is used as a broad English-language discovery source;
    /// it is not a strict language filter, so the shelf is labeled accordingly.
    private func fetchRecentlyUpdatedPodcasts(country: String) async -> [ApplePodcastChartItem] {
        guard var components = URLComponents(string: "https://itunes.apple.com/search") else { return [] }
        components.queryItems = [
            URLQueryItem(name: "term", value: "podcast"),
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "100")
        ]
        guard let url = components.url else { return [] }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            let decoded = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: data)
            let formatter = ISO8601DateFormatter()
            let sorted = decoded.results
                .filter { $0.artworkURL != nil }
                .sorted {
                    let lhs = $0.releaseDate.flatMap { formatter.date(from: $0) } ?? .distantPast
                    let rhs = $1.releaseDate.flatMap { formatter.date(from: $0) } ?? .distantPast
                    return lhs > rhs
                }
            return sorted.map {
                ApplePodcastChartItem(
                    id: String($0.id),
                    name: $0.title,
                    artistName: $0.artist,
                    artworkUrl100: $0.artworkURL,
                    url: nil,
                    feedURL: $0.feedURL.flatMap(URL.init(string:))
                )
            }
        } catch {
            return []
        }
    }

    private func fetchAppleChart(_ chart: String) async -> [ApplePodcastChartItem] {
        guard let url = URL(string: "https://rss.applemarketingtools.com/api/v2/se/podcasts/\(chart)/25/podcasts.json") else { return [] }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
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
        case languageRanked
        case new
    }

    private enum DiscoverChartLayout {
        case vertical
        case horizontal
    }

    private func chartSection(
        _ title: String,
        subtitle: String,
        podcasts: [ApplePodcastChartItem],
        style: DiscoverChartStyle,
        layout: DiscoverChartLayout = .vertical
    ) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey(title)).font(PoddyTheme.sectionFont()).foregroundStyle(PoddyTheme.ink)
                    Text(LocalizedStringKey(subtitle)).font(.system(size: 11, weight: .medium)).foregroundStyle(PoddyTheme.secondaryInk)
                }
                Spacer()
                if podcasts.isEmpty && isLoadingCharts {
                    ProgressView().tint(PoddyTheme.accent)
                }
            }

            if !podcasts.isEmpty {
                if layout == .horizontal {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(Array(podcasts.prefix(25).enumerated()), id: \.element.id) { index, podcast in
                                chartPodcastCard(podcast, index: index, style: style, layout: .horizontal)
                                    .frame(width: 174)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .contentMargins(.trailing, 2, for: .scrollContent)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(Array(podcasts.prefix(25).enumerated()), id: \.element.id) { index, podcast in
                            chartPodcastCard(podcast, index: index, style: style, layout: .vertical)
                        }
                    }
                }
            } else if isLoadingCharts {
                if layout == .horizontal {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(0..<4, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 16)
                                    .fill(PoddyTheme.subtleSurface)
                                    .frame(width: 174, height: 218)
                            }
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        ForEach(0..<4, id: \.self) { _ in
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 15).fill(PoddyTheme.subtleSurface).frame(width: 82, height: 82)
                                VStack(alignment: .leading, spacing: 8) {
                                    RoundedRectangle(cornerRadius: 4).fill(PoddyTheme.subtleSurface).frame(width: 170, height: 11)
                                    RoundedRectangle(cornerRadius: 4).fill(PoddyTheme.subtleSurface).frame(width: 110, height: 8)
                                    RoundedRectangle(cornerRadius: 4).fill(PoddyTheme.subtleSurface).frame(width: 145, height: 8)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            } else {
                HStack(spacing: 9) {
                    Image(systemName: "wifi.slash").foregroundStyle(PoddyTheme.secondaryInk)
                    Text("Listan kunde inte hämtas just nu.").font(.system(size: 11, weight: .medium)).foregroundStyle(PoddyTheme.secondaryInk)
                }
                .padding(.vertical, 12)
            }
        }
    }

    @ViewBuilder
    private func chartPodcastCard(
        _ podcast: ApplePodcastChartItem,
        index: Int,
        style: DiscoverChartStyle,
        layout: DiscoverChartLayout
    ) -> some View {
        Button {
            showingTopCharts = false
            searchImmediately(for: podcast.name)
        } label: {
            if layout == .horizontal {
                VStack(alignment: .leading, spacing: 9) {
                    ZStack(alignment: .topLeading) {
                        PodcastArtwork(
                            symbol: "waveform",
                            tint: "orange",
                            artworkURL: podcast.artworkURL?.absoluteString,
                            size: 148,
                            cornerRadius: 17
                        )
                        chartRankBadge(index: index, style: style)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(podcast.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PoddyTheme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(podcast.artistName.isEmpty ? "Podcast" : podcast.artistName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .lineLimit(1)
                    Text(rankDescription(for: style, index: index, compact: true))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PoddyTheme.accent)
                        .lineLimit(1)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 0.8))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                HStack(spacing: 13) {
                    ZStack(alignment: .topLeading) {
                        PodcastArtwork(
                            symbol: "waveform",
                            tint: "orange",
                            artworkURL: podcast.artworkURL?.absoluteString,
                            size: 82,
                            cornerRadius: 15
                        )
                        chartRankBadge(index: index, style: style)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text(podcast.name)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(PoddyTheme.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(podcast.artistName.isEmpty ? "Podcast" : podcast.artistName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .lineLimit(1)
                        Text(rankDescription(for: style, index: index, compact: false))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(PoddyTheme.accent)
                            .lineLimit(2)
                        HStack(spacing: 5) {
                            Text("Hitta podd och avsnitt")
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 0.8))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sök efter \(podcast.name)")
    }

    private func rankDescription(for style: DiscoverChartStyle, index: Int, compact: Bool) -> String {
        switch style {
        case .ranked:
            return compact ? "Plats #\(index + 1) i Sverige" : "På topplistan i Sverige · plats #\(index + 1)"
        case .languageRanked:
            return compact ? "Svenskspråkig · #\(index + 1)" : "Svenskspråkig topplista · plats #\(index + 1)"
        case .new:
            return compact ? "Nyligen tillagd" : "Nyligen tillagd i katalogen"
        }
    }

    @ViewBuilder
    private func chartRankBadge(index: Int, style: DiscoverChartStyle) -> some View {
        if style != .new {
            Text("#\(index + 1)")
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(PoddyTheme.accent, in: Capsule())
                .padding(5)
        } else {
            Text("NY")
                .font(.system(size: 9, weight: .heavy))
                .tracking(0.7)
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(PoddyTheme.turquoise, in: Capsule())
                .padding(5)
        }
    }

    private func categoryArtworkName(_ title: String) -> String {
        switch title {
        case "True Crime", "Krim": return "CategoryTrueCrime"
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
            openCategory(title: title, searchTerm: searchTerm)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.17), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .fixedSize()
                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey(title))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Utforska ämnet")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 88)
            .background {
                ZStack {
                    Image(categoryArtworkName(title))
                        .resizable()
                        .scaledToFill()
                    LinearGradient(
                        colors: [.black.opacity(0.52), color.opacity(0.30), .black.opacity(0.18)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
                .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 80)
                .clipped()
            }
            .overlay(alignment: .topTrailing) {
                Circle()
                    .stroke(.white.opacity(0.16), lineWidth: 1)
                    .frame(width: 58, height: 58)
                    .offset(x: 17, y: -22)
            }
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
            // Keep the search field focused while live results update.
            // The listener dismisses the keyboard explicitly with Search or Done.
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 16) {
                        PodcastArtwork(
                            symbol: "waveform", tint: "orange",
                            artworkURL: result.artworkURL?.absoluteString,
                            size: 124, cornerRadius: 20
                        )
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
                        if !previewFeed.summary.isEmpty {
                            Text(previewFeed.summary)
                                .font(.system(size: 13))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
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
                    } else if result.feedURL != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Avsnitten kunde inte visas ännu.")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                            Button("Försök hämta igen") {
                                Task { await loadPreview() }
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PoddyTheme.accent)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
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
        guard let feedURL = result.feedURL, !isLoadingPreview else { return }
        isLoadingPreview = true
        errorMessage = nil
        defer { isLoadingPreview = false }
        do {
            let feed = try await PodcastLibraryService.preview(from: feedURL)
            try Task.checkCancellation()
            previewFeed = feed
        } catch is CancellationError {
            return
        } catch {
            previewFeed = nil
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

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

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
                        Text("VERSION \(appVersion)")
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
            let summary = try await OPMLImportService.importSubscriptions(
                entries,
                into: modelContext,
                concurrencyLimit: 8
            )
            if summary.imported == 0 {
                transferMessage = "Importen kunde inte lägga till någon podd. Kontrollera nätverket och att RSS-adresserna fortfarande fungerar. Försök igen."
            } else if summary.failedTitles.isEmpty {
                transferMessage = "Import klar. \(summary.imported) poddar har lagts till eller uppdaterats."
            } else {
                let failedList = summary.failedTitles.prefix(5).joined(separator: ", ")
                let remaining = summary.failedTitles.count > 5
                    ? " och \(summary.failedTitles.count - 5) till"
                    : ""
                transferMessage = "Importen är klar: \(summary.imported) poddar tillagda eller uppdaterade. \(summary.failedTitles.count) kunde inte hämtas: \(failedList)\(remaining)."
            }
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
        Text(LocalizedStringKey(title)).font(.caption.weight(.bold)).tracking(1.1).foregroundStyle(PoddyTheme.secondaryInk)
    }

    private func settingsRow(_ title: String, detail: String, symbol: String, isComingSoon: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(PoddyTheme.turquoise)
                .frame(width: 34, height: 34)
                .background(PoddyTheme.turquoiseSoft, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(title)).font(.subheadline.weight(.medium)).foregroundStyle(PoddyTheme.ink)
                Text(LocalizedStringKey(detail)).font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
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