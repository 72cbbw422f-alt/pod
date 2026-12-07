import Foundation
import SwiftData
import UserNotifications

@MainActor
enum PodcastLibraryService {
    // Shared ephemeral session: no feed response is persisted in URLCache, and
    // resource timeout bounds the total lifetime of slow or stalled responses.
    private static let feedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()
    static func preview(from rawValue: String) async throws -> ParsedPodcastFeed {
        try await loadFeed(from: rawValue)
    }

    /// Imports a feed archive without triggering refresh side effects such as
    /// notifications or automatic episode downloads. OPML import should only
    /// populate the library; downloads remain an explicit listener action.
    static func importArchive(from rawValue: String, in context: ModelContext, saveChanges: Bool = true) async throws -> String {
        let feed = try await loadFeed(from: rawValue)
        try await save(feed, in: context, saveChanges: saveChanges)
        return feed.id
    }

    static func addOrRefresh(from rawValue: String, in context: ModelContext) async throws -> String {
        let feed = try await loadFeed(from: rawValue)
        let newReleaseIDs = try await save(feed, in: context)
        let feedURL = feed.id
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        if let subscription = try context.fetch(descriptor).first {
            // Resolve every newly discovered episode with one feed-scoped fetch.
            // Fetching once per ID caused an N+1 SwiftData query pattern on busy feeds.
            let newEpisodesByID: [String: StoredEpisode]
            if newReleaseIDs.isEmpty {
                newEpisodesByID = [:]
            } else {
                let episodeDescriptor = FetchDescriptor<StoredEpisode>(
                    predicate: #Predicate { $0.podcastFeedURL == feedURL }
                )
                let feedEpisodes = try context.fetch(episodeDescriptor)
                let newReleaseIDSet = Set(newReleaseIDs)
                newEpisodesByID = Dictionary(
                    feedEpisodes.lazy
                        .filter { newReleaseIDSet.contains($0.stableID) }
                        .map { ($0.stableID, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
            }

            if subscription.effectiveNotificationsEnabled && !newReleaseIDs.isEmpty {
                let titles = newReleaseIDs.compactMap { newEpisodesByID[$0]?.title }
                await notifyNewEpisodes(for: subscription, episodeTitles: titles)
            }
            if subscription.effectiveAutomaticDownloadsEnabled {
                // Retry every pending automatic inbox download, not only IDs first
                // discovered in this refresh. This recovers from Wi-Fi loss, host
                // errors, and a previous failed transfer without requiring a new RSS release.
                let pendingDescriptor = FetchDescriptor<StoredEpisode>(
                    predicate: #Predicate {
                        $0.podcastFeedURL == feedURL && $0.isAutomaticInboxEpisode
                    }
                )
                let pendingEpisodes = (try? context.fetch(pendingDescriptor)) ?? []
                let eligibleEpisodes = pendingEpisodes
                    .filter {
                        !$0.isSaved &&
                        $0.downloadedAudioPath == nil &&
                        $0.audioURL != nil
                    }
                    .sorted {
                        ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast)
                    }
                let limit = subscription.effectiveEpisodeLimit > 0
                    ? subscription.effectiveEpisodeLimit
                    : eligibleEpisodes.count
                for episode in eligibleEpisodes.prefix(limit) {
                    guard let audioURL = episode.audioURL.flatMap(URL.init(string:)) else { continue }
                    var completedDownloadURL: URL?
                    do {
                        let localURL = try await EpisodeDownloadService.download(from: audioURL)
                        completedDownloadURL = localURL
                        episode.downloadedAudioPath = localURL.path
                        episode.downloadedAt = .now
                        // Save after each completed download so a later failure cannot
                        // discard earlier successful download metadata.
                        try context.save()
                        completedDownloadURL = nil
                    } catch {
                        // If persistence fails after the file was moved, remove the
                        // orphaned audio file and restore the model's prior metadata.
                        if let completedDownloadURL {
                            try? FileManager.default.removeItem(at: completedDownloadURL)
                            episode.downloadedAudioPath = nil
                            episode.downloadedAt = nil
                            // Do not roll back the entire ModelContext here: it may
                            // contain unrelated library changes from the same refresh.
                        }
                        // A single unavailable enclosure must not abort the remaining feed refresh.
                        continue
                    }
                }
            }
        }
        return feed.id
    }

    /// Imports the complete feed archive. Feed discovery never activates or downloads
    /// episodes: the listener must explicitly add an episode to Current.
    @discardableResult
    static func save(_ feed: ParsedPodcastFeed, in context: ModelContext, saveChanges: Bool = true) async throws -> [String] {
        let feedURL = feed.id
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        // Complete every throwing read before mutating the ModelContext.
        // During a multi-feed OPML import, a failed fetch must not leave a
        // half-updated subscription behind for the caller's eventual batch save.
        let existingSubscription = try context.fetch(descriptor).first
        let archiveDescriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL }
        )
        let existingFeedEpisodes = try context.fetch(archiveDescriptor)

        let subscription = existingSubscription ?? PodcastSubscription(feedURL: feedURL, title: feed.title)
        let previousRefreshAt = existingSubscription?.lastRefreshedAt
        subscription.title = feed.title
        subscription.summary = feed.summary
        subscription.artworkURL = feed.artworkURL?.absoluteString
        if subscription.modelContext == nil { context.insert(subscription) }
        var episodesByStableID = Dictionary(
            existingFeedEpisodes.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // Determine the feed's ordering from both current publication dates and
        // dates already stored for known episodes. This also supports feeds that
        // stop sending dates for older entries after an initial successful import.
        let orderedPublicationDates = feed.episodes.enumerated().compactMap { index, episode -> (index: Int, date: Date)? in
            let stableID = "\(feed.id)#\(episode.id)"
            // Only trust an incoming timestamp as publication time when the
            // feed supplied an explicit publication field. Otherwise use a
            // previously stored date solely as historical ordering evidence.
            let date = episode.hasExplicitPublicationDate
                ? episode.publishedAt
                : episodesByStableID[stableID]?.publishedAt
            guard let date else { return nil }
            return (index, date)
        }
        let newestFirst: Bool? = {
            guard orderedPublicationDates.count >= 2 else { return nil }
            let pairs = zip(orderedPublicationDates, orderedPublicationDates.dropFirst())
            let descending = pairs.allSatisfy { $0.date >= $1.date }
            let ascending = pairs.allSatisfy { $0.date <= $1.date }
            if descending && !ascending { return true }
            if ascending && !descending { return false }
            return nil
        }()
        let knownEpisodeIndexes = feed.episodes.indices.filter { index in
            let stableID = "\(feed.id)#\(feed.episodes[index].id)"
            return episodesByStableID[stableID] != nil
        }
        let firstKnownEpisodeIndex = knownEpisodeIndexes.first
        let lastKnownEpisodeIndex = knownEpisodeIndexes.last

        // First subscription imports the full back catalogue without inbox noise.
        // Later, dated releases use the last successful refresh; undated releases
        // are inferred only when a consistently ordered feed places them beyond
        // the known-episode boundary. Unknown archive entries never flood the inbox.
        var newReleaseIDs: [String] = []
        for (index, episode) in feed.episodes.enumerated() {
            // Large podcast archives can contain hundreds or thousands of episodes.
            // Yield periodically so SwiftUI can process input and render while the
            // main-actor ModelContext remains safely isolated.
            if index > 0 && index.isMultiple(of: 32) {
                await Task.yield()
            }
            let stableID = "\(feed.id)#\(episode.id)"
            let existingEpisode = episodesByStableID[stableID]
            // Do not use a fixed look-back window: listeners may go offline for
            // several days and must still receive every release published meanwhile.
            let isNewByDate = episode.hasExplicitPublicationDate
                && (previousRefreshAt.map { lastRefresh in
                    episode.publishedAt.map { $0 > lastRefresh } == true
                } ?? false)
            let isNewByFeedOrder: Bool = {
                guard !episode.hasExplicitPublicationDate,
                      let newestFirst,
                      let firstKnownEpisodeIndex,
                      let lastKnownEpisodeIndex else { return false }
                return newestFirst
                    ? index < firstKnownEpisodeIndex
                    : index > lastKnownEpisodeIndex
            }()
            let isNewRelease = subscription.followsNewEpisodes
                && existingEpisode == nil
                && (isNewByDate || isNewByFeedOrder)
            if isNewRelease { newReleaseIDs.append(stableID) }
            let stored = existingEpisode ?? StoredEpisode(
                stableID: stableID,
                podcastFeedURL: feed.id,
                podcastTitle: feed.title,
                artworkURL: feed.artworkURL?.absoluteString,
                title: episode.title,
                isInInbox: isNewRelease,
                isAutomaticInboxEpisode: isNewRelease
            )

            stored.podcastFeedURL = feed.id
            stored.podcastTitle = feed.title
            stored.artworkURL = feed.artworkURL?.absoluteString
            stored.title = episode.title
            stored.summary = episode.summary
            stored.audioURL = episode.audioURL?.absoluteString
            stored.chapterURL = episode.chapterURL?.absoluteString
            // Some feeds omit dates intermittently; keep the last known timestamp
            // so later refreshes can still infer the feed's chronological ordering.
            stored.publishedAt = episode.publishedAt ?? stored.publishedAt
            stored.duration = episode.duration

            if existingEpisode == nil {
                context.insert(stored)
                episodesByStableID[stableID] = stored
            }
        }

        // Preserve existing inbox and Current choices across refreshes.
        // Manual inbox selections are also active; automatic discoveries remain
        // inbox-only until the listener explicitly adds them to Current.
        for stored in existingFeedEpisodes where stored.isInInbox && !stored.isAutomaticInboxEpisode {
            stored.isInCurrent = true
        }

        subscription.lastRefreshedAt = .now
        if saveChanges { try context.save() }
        return newReleaseIDs
    }

    /// Downloads already-discovered automatic inbox episodes as soon as the
    /// listener enables automatic downloads, without waiting for another RSS refresh.
    static func downloadPendingAutomaticEpisodes(
        for subscription: PodcastSubscription,
        in context: ModelContext
    ) async {
        guard subscription.effectiveAutomaticDownloadsEnabled else { return }
        let feedURL = subscription.feedURL
        let descriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate {
                $0.podcastFeedURL == feedURL && $0.isAutomaticInboxEpisode
            }
        )
        guard let pendingEpisodes = try? context.fetch(descriptor) else { return }
        let eligibleEpisodes = pendingEpisodes
            .filter {
                !$0.isSaved &&
                $0.downloadedAudioPath == nil &&
                $0.audioURL != nil
            }
            .sorted {
                ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast)
            }
        let limit = subscription.effectiveEpisodeLimit > 0
            ? subscription.effectiveEpisodeLimit
            : eligibleEpisodes.count
        for episode in eligibleEpisodes.prefix(limit) {
            guard let audioURL = episode.audioURL.flatMap(URL.init(string:)) else { continue }
            var completedDownloadURL: URL?
            do {
                let localURL = try await EpisodeDownloadService.download(from: audioURL)
                completedDownloadURL = localURL
                episode.downloadedAudioPath = localURL.path
                episode.downloadedAt = .now
                try context.save()
                completedDownloadURL = nil
            } catch {
                if let completedDownloadURL {
                    try? FileManager.default.removeItem(at: completedDownloadURL)
                    episode.downloadedAudioPath = nil
                    episode.downloadedAt = nil
                }
                continue
            }
        }
    }

    /// Explicit plus action: activates an archived episode in Current/Inbox.
    static func addToCurrent(_ episode: StoredEpisode, in context: ModelContext) throws {
        episode.isInInbox = true
        episode.isInCurrent = true
        episode.isAutomaticInboxEpisode = false
        try context.save()
    }


    private static func notifyNewEpisodes(for subscription: PodcastSubscription, episodeTitles: [String]) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        let updatedSettings = await center.notificationSettings()
        guard updatedSettings.authorizationStatus == .authorized ||
              updatedSettings.authorizationStatus == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = subscription.title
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
            identifier: "poddy.new.\(subscription.feedURL.hashValue).\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }

    static func validatedFeedURL(from rawValue: String) -> URL? {
        let trimmedValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedValue), isSafeFeedURL(url) else {
            return nil
        }
        return url
    }

    private static func isSafeFeedURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else {
            return false
        }
        return true
    }

    static func isSafeFeedRedirect(from sourceURL: URL, to destinationURL: URL) -> Bool {
        guard isSafeFeedURL(destinationURL) else { return false }
        // Never allow a secure feed to be silently downgraded during redirects.
        if sourceURL.scheme?.lowercased() == "https",
           destinationURL.scheme?.lowercased() != "https" {
            return false
        }
        return true
    }

    static func isValidFeedPayloadSize(actual: Int, expected: Int64, maximum: Int) -> Bool {
        guard actual > 0, actual <= maximum else { return false }
        // A missing Content-Length is common for chunked feeds. When supplied,
        // require the streamed body to match it exactly.
        return expected < 0 || expected == Int64(actual)
    }

    private static func loadFeed(from rawValue: String) async throws -> ParsedPodcastFeed {
        guard let url = validatedFeedURL(from: rawValue) else {
            throw RSSFeedError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(
            "application/rss+xml, application/atom+xml, application/xml, text/xml, */*;q=0.8",
            forHTTPHeaderField: "Accept"
        )
        // Stream the feed with a hard byte limit. data(for:) buffers the entire
        // response before returning, so checking data.count afterwards does not
        // protect memory when a server sends a huge or unbounded response.
        let (bytes, response) = try await feedSession.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode),
              let finalURL = httpResponse.url,
              isSafeFeedRedirect(from: url, to: finalURL) else {
            throw RSSFeedError.invalidResponse
        }

        let maximumFeedBytes = 20 * 1_024 * 1_024
        guard httpResponse.expectedContentLength < 0
                || httpResponse.expectedContentLength <= Int64(maximumFeedBytes),
              response.mimeType?.lowercased() != "text/html" else {
            throw RSSFeedError.invalidResponse
        }

        var data = Data()
        let expectedSize = httpResponse.expectedContentLength > 0
            ? Int(httpResponse.expectedContentLength)
            : 256 * 1_024
        data.reserveCapacity(min(expectedSize, maximumFeedBytes))
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < maximumFeedBytes else {
                throw RSSFeedError.invalidResponse
            }
            data.append(byte)
        }
        guard isValidFeedPayloadSize(
            actual: data.count,
            expected: httpResponse.expectedContentLength,
            maximum: maximumFeedBytes
        ) else {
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
