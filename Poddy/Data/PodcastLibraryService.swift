import Foundation
import SwiftData
import UserNotifications

@MainActor
final class PodcastFeedOperationGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private var isOccupied = false
    private var waiters: [Waiter] = []
    var pendingWaiterCount: Int { waiters.count }
    var isIdle: Bool { !isOccupied && waiters.isEmpty }

    func withLock<T>(_ operation: () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if !isOccupied {
            isOccupied = true
            return
        }

        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append(Waiter(id: waiterID, continuation: continuation))
                }
            }
        } onCancel: {
            Task { @MainActor in
                cancelWaiter(waiterID)
            }
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func release() {
        if waiters.isEmpty {
            isOccupied = false
        } else {
            waiters.removeFirst().continuation.resume()
        }
    }
}

@MainActor
enum PodcastLibraryService {
    private static var operationGates: [String: PodcastFeedOperationGate] = [:]

    // MainActor isolation makes the check-and-reserve operation atomic across
    // automatic queue runs and retry actions. Reservations are scoped per feed,
    // matching the existing per-podcast episode limit.
    private static var automaticDownloadReservations: [String: Set<String>] = [:]

    static func reserveAutomaticDownloadSlot(
        feedURL: String,
        episodeID: String,
        limit: Int,
        activeDownloadCount: Int
    ) -> Bool {
        guard limit > 0 else { return false }
        var reservations = automaticDownloadReservations[feedURL, default: []]
        guard !reservations.contains(episodeID),
              activeDownloadCount + reservations.count < limit else {
            return false
        }
        reservations.insert(episodeID)
        automaticDownloadReservations[feedURL] = reservations
        return true
    }

    static func releaseAutomaticDownloadSlot(feedURL: String, episodeID: String) {
        guard var reservations = automaticDownloadReservations[feedURL] else { return }
        reservations.remove(episodeID)
        if reservations.isEmpty {
            automaticDownloadReservations.removeValue(forKey: feedURL)
        } else {
            automaticDownloadReservations[feedURL] = reservations
        }
    }

    private static func withFeedGate<T>(
        for feedURL: String,
        operation: () async throws -> T
    ) async throws -> T {
        let gate = operationGates[feedURL] ?? PodcastFeedOperationGate()
        operationGates[feedURL] = gate

        do {
            let result = try await gate.withLock(operation)
            if gate.isIdle, operationGates[feedURL] === gate {
                operationGates.removeValue(forKey: feedURL)
            }
            return result
        } catch {
            if gate.isIdle, operationGates[feedURL] === gate {
                operationGates.removeValue(forKey: feedURL)
            }
            throw error
        }
    }

    // Reuse one lightweight session across feed requests so connections can be
    // pooled, while bounding how long a stalled publisher can occupy a refresh.
    private static let feedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    private struct CachedFeed {
        let feed: ParsedPodcastFeed
        let fetchedAt: Date
    }
    private struct InFlightFeedLoad {
        let id: UUID
        let task: Task<ParsedPodcastFeed, Error>
    }
    private static var previewCache: [String: CachedFeed] = [:]
    private static var inFlightLoads: [String: InFlightFeedLoad] = [:]
    private static let previewCacheLifetime: TimeInterval = 5 * 60
    private static let previewCacheLimit = 8

    /// A preview and the subsequent subscribe action often target the same
    /// RSS URL. Reuse the parsed feed briefly instead of downloading and parsing
    /// the complete archive twice. Keep the cache small and avoid retaining
    /// unusually large feeds in memory.
    private static func cachedOrLoadFeed(from feedURL: String) async throws -> ParsedPodcastFeed {
        if let cached = previewCache[feedURL],
           Date().timeIntervalSince(cached.fetchedAt) < previewCacheLifetime {
            return cached.feed
        }
        let load: InFlightFeedLoad
        if let existingLoad = inFlightLoads[feedURL] {
            load = existingLoad
        } else {
            let newLoad = InFlightFeedLoad(
                id: UUID(),
                task: Task { try await loadFeed(from: feedURL) }
            )
            inFlightLoads[feedURL] = newLoad
            load = newLoad
        }

        do {
            let feed = try await load.task.value
            if inFlightLoads[feedURL]?.id == load.id {
                inFlightLoads.removeValue(forKey: feedURL)
            }
            if feed.episodes.count <= 2_000 {
                if previewCache.count >= previewCacheLimit,
                   let oldestKey = previewCache.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key {
                    previewCache.removeValue(forKey: oldestKey)
                }
                previewCache[feedURL] = CachedFeed(feed: feed, fetchedAt: .now)
            }
            return feed
        } catch {
            if inFlightLoads[feedURL]?.id == load.id {
                inFlightLoads.removeValue(forKey: feedURL)
            }
            throw error
        }
    }

    static func preview(from rawValue: String) async throws -> ParsedPodcastFeed {
        let feedURL = try validatedFeedURL(from: rawValue)
        return try await cachedOrLoadFeed(from: feedURL)
    }

    /// Imports a feed archive without triggering refresh side effects such as
    /// notifications or automatic episode downloads. OPML import should only
    /// populate the library; downloads remain an explicit listener action.
    static func importArchive(from rawValue: String, in context: ModelContext, saveChanges: Bool = true) async throws -> String {
        let feedURL = try validatedFeedURL(from: rawValue)
        return try await withFeedGate(for: feedURL) {
            let feed = try await cachedOrLoadFeed(from: feedURL)
            try await saveUnlocked(feed, in: context, saveChanges: saveChanges)
            return feed.id
        }
    }

    static func addOrRefresh(from rawValue: String, in context: ModelContext, performAutomaticDownloads: Bool = true) async throws -> String {
        let feedURL = try validatedFeedURL(from: rawValue)
        let savedFeedURL = try await withFeedGate(for: feedURL) {
            let feed = try await cachedOrLoadFeed(from: feedURL)
            let newReleaseIDs = try await saveUnlocked(feed, in: context)
            let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
            if let subscription = try context.fetch(descriptor).first, !newReleaseIDs.isEmpty {
                let archiveDescriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.podcastFeedURL == feedURL })
                let episodesByID = Dictionary(try context.fetch(archiveDescriptor).map { ($0.stableID, $0) }, uniquingKeysWith: { first, _ in first })
                let newEpisodes = newReleaseIDs.compactMap { episodesByID[$0] }
                let notificationsEnabled = subscription.effectiveNotificationsEnabled(globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultNotificationsEnabled"))
                if notificationsEnabled {
                    await notifyNewEpisodes(podcastTitle: subscription.title, feedURL: subscription.feedURL, episodeTitles: newEpisodes.map(\.title))
                }
            }
            return feed.id
        }
        if performAutomaticDownloads {
            try await runAutomaticDownloads(for: savedFeedURL, in: context)
        }
        return savedFeedURL
    }

    /// Audio transfers intentionally run outside the feed lock so unsubscribe
    /// stays responsive while a large back catalogue is downloading.
    private static func runAutomaticDownloads(for feedURL: String, in context: ModelContext) async throws {
        try await runAutomaticDownloads(for: feedURL, in: context) { audioURL in
            try await EpisodeDownloadService.download(from: audioURL)
        }
    }

    /// Injects the transport so tests can suspend a real automatic-download
    /// operation while exercising the same post-transfer persistence checks.
    static func runAutomaticDownloads(
        for feedURL: String,
        in context: ModelContext,
        download: (URL) async throws -> URL
    ) async throws {
        let subscriptionDescriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        guard let subscription = try context.fetch(subscriptionDescriptor).first else { return }
        guard subscription.effectiveAutomaticDownloadsEnabled(globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultAutomaticDownloadsEnabled")) else { return }
        let automaticInboxDescriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL && $0.isAutomaticInboxEpisode },
            sortBy: [SortDescriptor(\.publishedAt, order: .reverse)]
        )
        let episodes = try context.fetch(automaticInboxDescriptor)

        // The queue is only a snapshot of potential work. Preferences can change
        // while a transfer is suspended, so re-evaluate the cap before every
        // transfer and again before persisting a completed file.
        for episode in episodes {
            try Task.checkCancellation()
            guard let currentSubscription = try context.fetch(subscriptionDescriptor).first,
                  currentSubscription.effectiveAutomaticDownloadsEnabled(
                    globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultAutomaticDownloadsEnabled")
                  ) else { return }
            let currentLimit = currentSubscription.effectiveEpisodeLimit(
                globalDefault: UserDefaults.standard.integer(forKey: "poddy.defaultEpisodeLimit")
            )
            let currentDeleteAfterListening = currentSubscription.effectiveDeleteAfterListening(
                globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultDeleteAfterListening")
            )
            let currentEpisodes = try context.fetch(automaticInboxDescriptor)
            let currentCandidates = automaticDownloadCandidates(
                from: currentEpisodes,
                limit: currentLimit,
                deleteAfterListening: currentDeleteAfterListening
            )
            guard currentCandidates.contains(where: { $0.stableID == episode.stableID }),
                  let audioURL = episode.audioURL.flatMap(URL.init(string:)) else { continue }

            let activeDownloadCount = currentEpisodes.filter {
                isEligibleForAutomaticDownload($0, deleteAfterListening: currentDeleteAfterListening) &&
                $0.downloadedAudioPath.map(EpisodeDownloadService.hasUsableLocalFile(at:)) == true
            }.count
            let episodeID = episode.stableID
            guard reserveAutomaticDownloadSlot(
                feedURL: feedURL,
                episodeID: episodeID,
                limit: currentLimit,
                activeDownloadCount: activeDownloadCount
            ) else { continue }

            do {
                defer { releaseAutomaticDownloadSlot(feedURL: feedURL, episodeID: episodeID) }
                guard EpisodeDownloadService.beginDownload(for: episodeID) else { continue }
                defer { EpisodeDownloadService.finishDownload(for: episodeID) }
                let localURL = try await download(audioURL)
                do { try Task.checkCancellation() } catch {
                    try? FileManager.default.removeItem(at: localURL)
                    throw error
                }

                // Re-read subscription preferences after the network suspension.
                // The listener may have archived/saved the episode, disabled
                // automatic downloads, changed delete-after-listening, or unsubscribed.
                let latestSubscription = try context.fetch(subscriptionDescriptor).first
                let latestDeleteAfterListening = latestSubscription?.effectiveDeleteAfterListening(
                    globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultDeleteAfterListening")
                ) ?? UserDefaults.standard.bool(forKey: "poddy.defaultDeleteAfterListening")
                let latestLimit = latestSubscription?.effectiveEpisodeLimit(
                    globalDefault: UserDefaults.standard.integer(forKey: "poddy.defaultEpisodeLimit")
                ) ?? 0
                let latestEpisodes = try context.fetch(automaticInboxDescriptor)
                let latestCandidates = automaticDownloadCandidates(
                    from: latestEpisodes,
                    limit: latestLimit,
                    deleteAfterListening: latestDeleteAfterListening
                )
                guard let latestSubscription,
                      latestSubscription.effectiveAutomaticDownloadsEnabled(
                        globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultAutomaticDownloadsEnabled")
                      ),
                      latestCandidates.contains(where: { $0.stableID == episode.stableID }),
                      isEligibleForAutomaticDownload(
                        episode,
                        deleteAfterListening: latestDeleteAfterListening
                      ) else {
                    try? FileManager.default.removeItem(at: localURL)
                    continue
                }

                let previousPath = episode.downloadedAudioPath
                let previousDate = episode.downloadedAt
                episode.downloadedAudioPath = localURL.path
                episode.downloadedAt = .now
                do { try context.save() } catch {
                    episode.downloadedAudioPath = previousPath
                    episode.downloadedAt = previousDate
                    try? FileManager.default.removeItem(at: localURL)
                    throw error
                }
                AutomaticDownloadFailureStore.clear(for: episode.stableID)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                AutomaticDownloadFailureStore.record(error, for: episode.stableID)
            }
        }
    }

    /// Only episodes currently in the automatic Inbox are governed by automatic-download settings.
    /// Archived episodes may retain their historical automatic marker, but restoring their files is a manual action.
    static func requiresAutomaticDownloadPolicy(for episode: StoredEpisode) -> Bool {
        episode.isInInbox && episode.isAutomaticInboxEpisode
    }

    /// Returns whether an episode is still eligible for an automatic download.
    /// Keep this check shared by candidate selection and post-transfer validation.
    static func isEligibleForAutomaticDownload(
        _ episode: StoredEpisode,
        deleteAfterListening: Bool
    ) -> Bool {
        episode.isInInbox &&
        episode.isAutomaticInboxEpisode &&
        !episode.isSaved &&
        (!deleteAfterListening || !episode.isPlayed)
    }

    /// Applies the per-podcast cap to the total active automatic-download set.
    /// Existing automatic downloads consume slots; manually saved episodes do not.
    /// Missing files are eligible again even when stale download metadata remains.
    /// When delete-after-listening is enabled, played episodes are neither retained
    /// in the active set nor downloaded again. Otherwise played downloads remain active
    /// and a missing played file can be recovered like any other automatic download.
    static func automaticDownloadCandidates(
        from episodes: [StoredEpisode],
        limit: Int,
        deleteAfterListening: Bool
    ) -> [StoredEpisode] {
        func hasExistingLocalFile(_ episode: StoredEpisode) -> Bool {
            guard let path = episode.downloadedAudioPath else { return false }
            return EpisodeDownloadService.hasUsableLocalFile(at: path)
        }

        let activeEpisodes = episodes.filter {
            isEligibleForAutomaticDownload($0, deleteAfterListening: deleteAfterListening)
        }
        let activeDownloadCount = activeEpisodes.filter(hasExistingLocalFile).count
        let eligible = activeEpisodes.filter { episode in
            !hasExistingLocalFile(episode) &&
                episode.audioURL.flatMap(URL.init(string:)) != nil
        }
        // Zero explicitly disables automatic downloads. It must never mean unlimited,
        // otherwise a podcast with a large RSS archive can download every episode.
        guard limit > 0 else { return [] }
        let remainingSlots = max(0, limit - activeDownloadCount)
        return Array(eligible.prefix(remainingSlots))
    }

    /// Removes a subscription under the same per-feed gate used by refreshes.
    /// This prevents a refresh that started earlier from recreating a subscription
    /// after the listener has explicitly unsubscribed.
    static func unsubscribe(feedURL: String, in context: ModelContext) async throws {
        try await withFeedGate(for: feedURL) {
            let subscriptionDescriptor = FetchDescriptor<PodcastSubscription>(
                predicate: #Predicate { $0.feedURL == feedURL }
            )
            let episodeDescriptor = FetchDescriptor<StoredEpisode>(
                predicate: #Predicate { $0.podcastFeedURL == feedURL }
            )
            let episodes = try context.fetch(episodeDescriptor)
            let episodeIDs = Set(episodes.map(\.stableID))

            // Unsubscribing removes offline copies except the item still owned by
            // the player. AVPlayer may continue reading that file while paused or
            // playing, so keep its durable path/date metadata until playback moves on.
            let downloadsToRemove = episodes.compactMap { episode -> (episode: StoredEpisode, path: String, date: Date?)? in
                guard let path = episode.downloadedAudioPath,
                      !EpisodeDownloadService.isActivePlaybackEpisode(episode.stableID) else { return nil }
                return (episode, path, episode.downloadedAt)
            }

            for episode in episodes {
                episode.isInInbox = false
                episode.isInCurrent = false
                episode.isAutomaticInboxEpisode = false
                guard !EpisodeDownloadService.isActivePlaybackEpisode(episode.stableID) else {
                    continue
                }
                episode.downloadedAudioPath = nil
                episode.downloadedAt = nil
            }

            let queued = try context.fetch(FetchDescriptor<QueuedEpisode>())
            for item in queued where episodeIDs.contains(item.episodeID) {
                context.delete(item)
            }

            if let subscription = try context.fetch(subscriptionDescriptor).first {
                context.delete(subscription)
            }

            let remainingQueue = try context.fetch(
                FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
            )
            for (index, item) in remainingQueue.enumerated() {
                item.position = index
            }
            // Persist the unsubscribe and cleared download metadata before
            // deleting audio. If SwiftData rejects the save, all local files
            // remain available and the transaction can be retried safely.
            try context.save()

            // Failed-download diagnostics are only actionable while the feed is
            // subscribed. Clear them after the unsubscribe is durably committed.
            for stableID in episodeIDs {
                AutomaticDownloadFailureStore.clear(for: stableID)
            }

            var failedRemovals: [(episode: StoredEpisode, path: String, date: Date?)] = []
            for item in downloadsToRemove {
                do {
                    if FileManager.default.fileExists(atPath: item.path) {
                        try FileManager.default.removeItem(at: URL(fileURLWithPath: item.path))
                    }
                } catch {
                    failedRemovals.append(item)
                }
            }

            if !failedRemovals.isEmpty {
                for item in failedRemovals {
                    item.episode.downloadedAudioPath = item.path
                    item.episode.downloadedAt = item.date
                }
                try context.save()
            }
        }
    }

    /// Imports the complete feed archive. The first import establishes a quiet
    /// back-catalogue baseline; subsequent unseen items enter Inbox and Active.
    @discardableResult
    static func save(_ feed: ParsedPodcastFeed, in context: ModelContext) async throws -> [String] {
        try await withFeedGate(for: feed.id) {
            try await saveUnlocked(feed, in: context)
        }
    }

    /// Saves a prepared OPML batch with one durable SwiftData commit.
    /// If any feed fails, the caller can roll back the entire uncommitted batch.
    static func saveBatch(_ feeds: [ParsedPodcastFeed], in context: ModelContext) async throws {
        do {
            for feed in feeds {
                try await withFeedGate(for: feed.id) {
                    _ = try await saveUnlocked(feed, in: context, saveChanges: false)
                }
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    @discardableResult
    private static func saveUnlocked(_ feed: ParsedPodcastFeed, in context: ModelContext, saveChanges: Bool = true) async throws -> [String] {
        let feedURL = feed.id
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        let existingSubscription = try context.fetch(descriptor).first
        let previousRefreshAt = existingSubscription?.lastRefreshedAt

        // Fetch this feed's archive once. Fetching one SwiftData record per
        // episode makes large OPML imports increasingly expensive (N database
        // round-trips per feed) and can make the UI feel unresponsive.
        let archiveDescriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL }
        )
        let existingFeedEpisodes = try context.fetch(archiveDescriptor)
        let episodesByStableID = Dictionary(
            existingFeedEpisodes.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // Most RSS feeds publish newest-first. Locate the first item already
        // present in our archive so undated or stale-dated releases inserted at
        // the head can still be distinguished from older archive additions.
        // Scan the incoming feed once to find its known boundaries and the
        // dated boundary items used to infer publication order. Avoid three
        // separate traversals of potentially very large RSS archives.
        var firstKnownFeedIndex: Int?
        var lastKnownFeedIndex: Int?
        var firstKnownDatedItem: (index: Int, date: Date)?
        var lastKnownDatedItem: (index: Int, date: Date)?
        for (index, episode) in feed.episodes.enumerated() {
            guard episodesByStableID["\(feed.id)#\(episode.id)"] != nil else { continue }
            if firstKnownFeedIndex == nil { firstKnownFeedIndex = index }
            lastKnownFeedIndex = index
            if let date = episode.publishedAt {
                if firstKnownDatedItem == nil {
                    firstKnownDatedItem = (index, date)
                }
                lastKnownDatedItem = (index, date)
            }
        }

        // Feeds are not universally newest-first. Infer their direction from
        // dated items already in our archive so undated/stale-dated additions at
        // either edge can be recognized without treating appended back-catalogue
        // episodes as new releases.
        let isNewestFirst: Bool? = {
            guard let first = firstKnownDatedItem, let last = lastKnownDatedItem,
                  first.index != last.index else { return nil }
            return first.date >= last.date
        }()

        // Build an immutable update plan before touching SwiftData models.
        // Cancellation can happen while a large feed is being examined; keeping
        // this phase read-only prevents half-applied model changes from leaking
        // into the shared view context and being saved by an unrelated action.
        var episodePlan: [(episode: ParsedPodcastEpisode, stableID: String, isNewRelease: Bool, shouldEnterInbox: Bool, existing: StoredEpisode?)] = []
        episodePlan.reserveCapacity(feed.episodes.count)
        var newReleaseIDs: [String] = []
        newReleaseIDs.reserveCapacity(min(feed.episodes.count, 16))
        var plannedStableIDs = Set<String>()
        plannedStableIDs.reserveCapacity(feed.episodes.count)
        for (index, episode) in feed.episodes.enumerated() {
            try Task.checkCancellation()
            if index > 0 && index.isMultiple(of: 32) {
                await Task.yield()
                try Task.checkCancellation()
            }
            let stableID = "\(feed.id)#\(episode.id)"
            // Some publishers accidentally repeat an item in the same RSS
            // document. Keep the first occurrence and never create duplicate
            // SwiftData rows or duplicate inbox notifications for that ID.
            guard plannedStableIDs.insert(stableID).inserted else { continue }
            let existingEpisode = episodesByStableID[stableID]
            let isBeyondKnownBoundary: Bool = {
                guard existingEpisode == nil else { return false }
                switch isNewestFirst {
                case .some(true):
                    return firstKnownFeedIndex.map { index < $0 } ?? false
                case .some(false):
                    return lastKnownFeedIndex.map { index > $0 } ?? false
                case .none:
                    // With no usable date ordering, retain the conservative
                    // newest-first fallback used by most RSS publishers.
                    return firstKnownFeedIndex.map { index < $0 } ?? false
                }
            }()
            let hasNewPublicationDate = previousRefreshAt.map { lastRefresh in
                episode.publishedAt.map { $0 > lastRefresh } == true
            } ?? false
            let isNewRelease = (existingSubscription?.followsNewEpisodes ?? true)
                && existingEpisode == nil
                && previousRefreshAt != nil
                && (hasNewPublicationDate || isBeyondKnownBoundary
                    || (episode.publishedAt == nil && existingFeedEpisodes.isEmpty))
            if isNewRelease { newReleaseIDs.append(stableID) }
            // On the first subscription, seed the Inbox with the entire
            // unplayed back catalogue, not only releases published since a
            // previous refresh. Later refreshes continue to add only genuine
            // new releases, preserving manually archived episodes.
            let shouldEnterInbox = isNewRelease || (existingSubscription == nil && existingEpisode == nil)
            episodePlan.append((
                episode: episode,
                stableID: stableID,
                isNewRelease: isNewRelease,
                shouldEnterInbox: shouldEnterInbox,
                existing: existingEpisode
            ))
        }

        // Apply the complete plan without suspension points. The context is
        // mutated only after cancellation-sensitive planning has succeeded.
        try Task.checkCancellation()
        let subscription = existingSubscription ?? PodcastSubscription(feedURL: feedURL, title: feed.title)
        if existingSubscription == nil {
            subscription.usesGlobalNotifications = true
            subscription.usesGlobalAutomaticDownloads = true
            subscription.usesGlobalIntroSkip = true
            subscription.usesGlobalOutroSkip = true
            subscription.usesGlobalDeleteAfterListening = true
            subscription.usesGlobalEpisodeLimit = true
        }
        subscription.title = feed.title
        // Incomplete publisher responses are common during feed migrations.
        // Missing optional metadata must not erase richer data already stored.
        if !feed.summary.isEmpty { subscription.summary = feed.summary }
        if let artworkURL = feed.artworkURL?.absoluteString {
            subscription.artworkURL = artworkURL
        }
        if existingSubscription == nil { context.insert(subscription) }

        for item in episodePlan {
            let episode = item.episode
            let stored = item.existing ?? StoredEpisode(
                stableID: item.stableID,
                podcastFeedURL: feed.id,
                podcastTitle: feed.title,
                artworkURL: feed.artworkURL?.absoluteString,
                title: episode.title,
                isInInbox: item.shouldEnterInbox,
                isInCurrent: item.shouldEnterInbox,
                isAutomaticInboxEpisode: item.shouldEnterInbox
            )
            stored.podcastFeedURL = feed.id
            stored.podcastTitle = feed.title
            if let artworkURL = feed.artworkURL?.absoluteString {
                stored.artworkURL = artworkURL
            }
            if !episode.title.isEmpty { stored.title = episode.title }
            if !episode.summary.isEmpty { stored.summary = episode.summary }
            if let audioURL = episode.audioURL?.absoluteString { stored.audioURL = audioURL }
            if let chapterURL = episode.chapterURL?.absoluteString { stored.chapterURL = chapterURL }
            if let publishedAt = episode.publishedAt { stored.publishedAt = publishedAt }
            if let duration = episode.duration, duration > 0 { stored.duration = duration }
            if item.existing == nil { context.insert(stored) }
        }

        // Keep unread inbox items visible under Active as well. This also
        // promotes automatic releases already discovered by an earlier app version,
        // so the fix applies to existing libraries after their next refresh.
        for stored in existingFeedEpisodes where stored.isInInbox && !stored.isPlayed {
            stored.isInCurrent = true
        }

        subscription.lastRefreshedAt = .now
        if saveChanges { try context.save() }
        return newReleaseIDs
    }

    /// Explicit plus action: activates an archived episode in Current/Inbox.
    static func addToCurrent(_ episode: StoredEpisode, in context: ModelContext) throws {
        episode.isInInbox = true
        episode.isInCurrent = true
        episode.isAutomaticInboxEpisode = false
        try context.save()
    }


    private static func notifyNewEpisodes(
        podcastTitle: String,
        feedURL: String,
        episodeTitles: [String]
    ) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        // Permission is requested only from the explicit podcast-settings toggle.
        // Background and manual refreshes must remain silent and non-interactive.
        guard settings.authorizationStatus == .authorized ||
              settings.authorizationStatus == .provisional ||
              settings.authorizationStatus == .ephemeral else { return }
        let content = UNMutableNotificationContent()
        content.title = podcastTitle
        let titles = episodeTitles.prefix(3)
        if episodeTitles.count == 1, let title = episodeTitles.first {
            content.body = "Nytt avsnitt: \(title)"
        } else if !titles.isEmpty {
            content.body = "Nya avsnitt: " + titles.joined(separator: " • ") + (episodeTitles.count > 3 ? " med flera" : "")
        } else {
            content.body = "Nya avsnitt finns i din inkorg."
        }
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "poddy.new.\(feedURL.hashValue).\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }

    private static func validatedFeedURL(from rawValue: String) throws -> String {
        guard let url = URL(string: rawValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw RSSFeedError.invalidURL
        }
        return url.absoluteString
    }

    private static func loadFeed(from rawValue: String) async throws -> ParsedPodcastFeed {
        guard let url = URL(string: rawValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw RSSFeedError.invalidURL
        }
        // Podcast feeds change frequently; bypass stale local HTTP cache entries
        // so a manual refresh actually asks the publisher for the latest XML.
        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 45
        )
        request.setValue(
            "application/rss+xml, application/atom+xml, application/xml, text/xml, */*;q=0.8",
            forHTTPHeaderField: "Accept"
        )
        // Identify the client consistently; some podcast hosts throttle or
        // reject requests that arrive with a generic/empty user agent.
        request.setValue("Poddy/1.3 (iOS; podcast app)", forHTTPHeaderField: "User-Agent")
        // Read the response as one asynchronous transfer. URLSession.AsyncBytes
        // yields one byte at a time; iterating that sequence from this
        // MainActor-isolated service made large feeds monopolize the UI executor.
        // That delayed both OPML progress and the directory preview spinner.
        let (data, response) = try await feedSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw RSSFeedError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            // Server-side failures are transient candidates for a bounded retry
            // during OPML import; client errors and malformed responses are not.
            if (500..<600).contains(httpResponse.statusCode) {
                throw URLError(.badServerResponse)
            }
            throw RSSFeedError.invalidResponse
        }

        let maximumFeedSize = 20 * 1_024 * 1_024
        let mimeType = response.mimeType?.lowercased()
        guard mimeType != "text/html",
              data.count <= maximumFeedSize else {
            throw RSSFeedError.invalidResponse
        }
        guard !data.isEmpty else {
            throw RSSFeedError.invalidResponse
        }

        // XML parsing and HTML cleanup can be CPU-heavy for large archives.
        // Run that work away from the main actor so importing a large feed does
        // not freeze navigation, scrolling, or playback controls.
        return try await Task.detached(priority: .userInitiated) {
            try RSSFeedParser(feedURL: url).parse(data: data)
        }.value
    }
}
