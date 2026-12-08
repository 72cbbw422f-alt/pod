import Foundation
import SwiftData
import UserNotifications
import CryptoKit

private struct PendingEpisodeNotification: Codable, Equatable {
    var stableID: String
    var feedURL: String
    var podcastTitle: String
    var episodeTitle: String
}

struct PodcastFeedRefreshFailure: Codable, Identifiable {
    var feedURL: String
    var podcastTitle: String
    var message: String
    var occurredAt: Date
    var id: String { feedURL }
}

@MainActor
enum PodcastLibraryService {
    private static let refreshFailuresKey = "poddy.feed.refresh.failures.v1"
    private static let pendingNotificationsKey = "poddy.notifications.outbox.v1"
    private static let notificationLastQueuedKey = "poddy.notifications.lastQueuedAt"
    private static let notificationLastScheduledKey = "poddy.notifications.lastScheduledAt"
    private static let notificationLastFailureKey = "poddy.notifications.lastFailure"
    private static let notificationFailureCountKey = "poddy.notifications.failureCount"

    static func notificationDiagnostics() -> String {
        let defaults = UserDefaults.standard
        let pendingCount = pendingEpisodeNotifications().count
        let queuedAt = (defaults.object(forKey: notificationLastQueuedKey) as? Date)?
            .formatted(date: .abbreviated, time: .shortened) ?? "aldrig"
        let scheduledAt = (defaults.object(forKey: notificationLastScheduledKey) as? Date)?
            .formatted(date: .abbreviated, time: .shortened) ?? "aldrig"
        let failureCount = defaults.integer(forKey: notificationFailureCountKey)
        let lastFailure = defaults.string(forKey: notificationLastFailureKey) ?? "inga"
        return [
            "Väntande notiser: \\(pendingCount)",
            "Senast köad: \\(queuedAt)",
            "Senast schemalagd hos iOS: \\(scheduledAt)",
            "Schemaläggningsfel totalt: \\(failureCount)",
            "Senaste schemaläggningsfel: \\(lastFailure)"
        ].joined(separator: "\\n")
    }

    /// Persist only diagnostic metadata; this never touches the SwiftData library.
    static func recordRefreshFailure(_ error: Error, feedURL: String, podcastTitle: String) {
        var failures = refreshFailures()
        failures.removeAll { $0.feedURL == feedURL }
        failures.insert(
            PodcastFeedRefreshFailure(
                feedURL: feedURL,
                podcastTitle: podcastTitle,
                message: error.localizedDescription,
                occurredAt: .now
            ),
            at: 0
        )
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(Array(failures.prefix(30))) {
            UserDefaults.standard.set(data, forKey: refreshFailuresKey)
        }
    }

    static func clearRefreshFailure(feedURL: String) {
        let failures = refreshFailures().filter { $0.feedURL != feedURL }
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(failures) {
            UserDefaults.standard.set(data, forKey: refreshFailuresKey)
        }
    }

    static func refreshFailures() -> [PodcastFeedRefreshFailure] {
        guard let data = UserDefaults.standard.data(forKey: refreshFailuresKey),
              let failures = try? JSONDecoder().decode([PodcastFeedRefreshFailure].self, from: data) else {
            return []
        }
        return failures.sorted { $0.occurredAt > $1.occurredAt }
    }
    // Shared ephemeral session: no feed response is persisted in URLCache, and
    // resource timeout bounds the total lifetime of slow or stalled responses.
    private static let feedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 120
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    // Automatic audio transfers must never hold the RSS refresh UI open.
    // Keep one downloader per feed and request one follow-up pass if another
    // refresh discovers episodes while that downloader is already running.
    private static var automaticDownloadTasks: [String: Task<Void, Never>] = [:]
    private static var pendingAutomaticDownloadRefreshes: Set<String> = []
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
        let feed: ParsedPodcastFeed
        do {
            feed = try await loadFeed(from: rawValue, useConditionalRequest: true)
        } catch RSSFeedError.notModified {
            let canonicalURL = validatedFeedURL(from: rawValue)?.absoluteString ?? rawValue
            let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == canonicalURL })
            if let subscription = try context.fetch(descriptor).first {
                subscription.lastRefreshedAt = .now
                try context.save()
            }
            return canonicalURL
        }
        return try await addOrRefresh(feed, in: context)
    }

    /// Saves an already downloaded preview feed without making a second RSS request.
    /// Used by the directory detail sheet so preview and subscription share one payload.
    @discardableResult
    static func addOrRefresh(_ feed: ParsedPodcastFeed, in context: ModelContext) async throws -> String {
        // Recover notifications left behind by an interrupted earlier refresh first.
        await drainPendingNotifications(in: context)

        // Check authorization before mutating the shared ModelContext. This await
        // must not suspend a feed refresh halfway through its SwiftData transaction.
        let notificationSettings = await UNUserNotificationCenter.current().notificationSettings()
        let canNotify = notificationSettings.authorizationStatus == .authorized ||
            notificationSettings.authorizationStatus == .provisional ||
            notificationSettings.authorizationStatus == .ephemeral

        // Stage SwiftData changes without committing. The outbox is written before
        // the database commit, so a process kill cannot permanently lose a release alert.
        let newReleaseIDs = try await save(feed, in: context, saveChanges: false)
        let feedURL = feed.id
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        if let subscription = try context.fetch(descriptor).first {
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

            if subscription.effectiveNotificationsEnabled && !newReleaseIDs.isEmpty && canNotify {
                    var queue = pendingEpisodeNotifications()
                    let previousQueueCount = queue.count
                    let queuedIDs = Set(queue.map(\.stableID))
                    for stableID in newReleaseIDs where !queuedIDs.contains(stableID) {
                        guard let episode = newEpisodesByID[stableID],
                              !episode.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                        queue.append(PendingEpisodeNotification(
                            stableID: stableID,
                            feedURL: feedURL,
                            podcastTitle: subscription.title,
                            episodeTitle: episode.title
                        ))
                    }
                    if queue.count > previousQueueCount {
                        UserDefaults.standard.set(Date.now, forKey: notificationLastQueuedKey)
                    }
                    persistPendingEpisodeNotifications(queue)
            }

            // Commit the feed and its new releases only after the outbox is durable.
            try context.save()
            await drainPendingNotifications(in: context)
            schedulePendingAutomaticDownloads(for: subscription, in: context)
        } else {
            try context.save()
        }
        return feed.id
    }

    private static func pendingEpisodeNotifications() -> [PendingEpisodeNotification] {
        guard let data = UserDefaults.standard.data(forKey: pendingNotificationsKey),
              let entries = try? JSONDecoder().decode([PendingEpisodeNotification].self, from: data) else {
            return []
        }
        return entries
    }

    private static func persistPendingEpisodeNotifications(_ entries: [PendingEpisodeNotification]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: pendingNotificationsKey)
    }

    /// Replays durable notification work after a terminated or expired refresh.
    /// Entries are checked against the committed library before they are delivered.
    static func drainPendingNotifications(in context: ModelContext) async {
        var queue = pendingEpisodeNotifications()
        guard !queue.isEmpty else { return }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized ||
              settings.authorizationStatus == .provisional ||
              settings.authorizationStatus == .ephemeral else { return }

        let pendingRequests = await center.pendingNotificationRequests()
        let deliveredNotifications = await center.deliveredNotifications()
        var existingIdentifiers = Set(pendingRequests.map(\.identifier))
        existingIdentifiers.formUnion(deliveredNotifications.map { $0.request.identifier })

        for entry in queue {
            let feedURL = entry.feedURL
            let stableID = entry.stableID
            let subscriptionDescriptor = FetchDescriptor<PodcastSubscription>(
                predicate: #Predicate { $0.feedURL == feedURL }
            )
            let episodeDescriptor = FetchDescriptor<StoredEpisode>(
                predicate: #Predicate { $0.stableID == stableID && $0.podcastFeedURL == feedURL }
            )
            guard let subscription = try? context.fetch(subscriptionDescriptor).first,
                  subscription.effectiveNotificationsEnabled,
                  let episode = try? context.fetch(episodeDescriptor).first else {
                queue.removeAll { $0.stableID == entry.stableID }
                persistPendingEpisodeNotifications(queue)
                continue
            }

            let identifier = notificationIdentifier(for: entry.stableID)
            var didScheduleNotification = false
            if !existingIdentifiers.contains(identifier) {
                let content = UNMutableNotificationContent()
                content.title = subscription.title
                content.body = episode.title
                content.sound = .default
                content.threadIdentifier = "poddy.new.\(subscription.feedURL)"
                let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
                do {
                    try await center.add(request)
                    existingIdentifiers.insert(identifier)
                    didScheduleNotification = true
                } catch {
                    // Keep the entry for the next launch/background refresh and expose
                    // the failure in diagnostics instead of silently losing visibility.
                    let defaults = UserDefaults.standard
                    defaults.set(defaults.integer(forKey: notificationFailureCountKey) + 1,
                                 forKey: notificationFailureCountKey)
                    defaults.set(error.localizedDescription, forKey: notificationLastFailureKey)
                    continue
                }
            }

            queue.removeAll { $0.stableID == entry.stableID }
            persistPendingEpisodeNotifications(queue)
            if didScheduleNotification {
                UserDefaults.standard.set(Date.now, forKey: notificationLastScheduledKey)
            }
        }
    }

    private static func notificationIdentifier(for stableID: String) -> String {
        let digest = SHA256.hash(data: Data(stableID.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "poddy.new.\(hex)"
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
            // Keep each feed's ModelContext mutation atomic on the MainActor.
            // Yielding here lets another concurrent refresh mutate the same context
            // halfway through this feed's archive save.
            let stableID = "\(feed.id)#\(episode.id)"
            let existingEpisode = episodesByStableID[stableID]
            // Do not use a fixed look-back window: listeners may go offline for
            // several days and must still receive every release published meanwhile.
            let isNewByDate = episode.hasExplicitPublicationDate
                && (previousRefreshAt.map { lastRefresh in
                    episode.publishedAt.map { $0 > lastRefresh } == true
                } ?? false)
            let isNewByFeedOrder: Bool = {
                // Feed position is an independent signal, including for episodes
                // with publication dates older than lastRefreshedAt. Some publishers
                // backdate releases or publish them late; unseen items at the newest
                // edge must still enter the inbox.
                guard let newestFirst,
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

            // Avoid writing unchanged values back into SwiftData. Large feeds
            // commonly return hundreds of already-known episodes; assigning every
            // property on every refresh creates needless observation and persistence
            // work even when the publisher has not changed the archive.
            if stored.podcastFeedURL != feed.id { stored.podcastFeedURL = feed.id }
            if stored.podcastTitle != feed.title { stored.podcastTitle = feed.title }
            let artwork = feed.artworkURL?.absoluteString
            if stored.artworkURL != artwork { stored.artworkURL = artwork }
            if stored.title != episode.title { stored.title = episode.title }
            if stored.summary != episode.summary { stored.summary = episode.summary }
            let audioURL = episode.audioURL?.absoluteString
            if stored.audioURL != audioURL { stored.audioURL = audioURL }
            let chapterURL = episode.chapterURL?.absoluteString
            if stored.chapterURL != chapterURL { stored.chapterURL = chapterURL }
            // Some feeds omit dates intermittently; keep the last known timestamp
            // so later refreshes can still infer the feed's chronological ordering.
            if let publishedAt = episode.publishedAt, stored.publishedAt != publishedAt {
                stored.publishedAt = publishedAt
            }
            if stored.duration != episode.duration { stored.duration = episode.duration }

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

    /// Starts automatic audio downloads independently of the feed refresh.
    /// The caller can finish updating the RSS archive immediately.
    static func schedulePendingAutomaticDownloads(
        for subscription: PodcastSubscription,
        in context: ModelContext
    ) {
        guard subscription.effectiveAutomaticDownloadsEnabled else { return }
        let feedURL = subscription.feedURL
        if automaticDownloadTasks[feedURL] != nil {
            pendingAutomaticDownloadRefreshes.insert(feedURL)
            return
        }

        let task = Task { @MainActor in
            repeat {
                pendingAutomaticDownloadRefreshes.remove(feedURL)
                await downloadPendingAutomaticEpisodes(for: subscription, in: context)
            } while pendingAutomaticDownloadRefreshes.remove(feedURL) != nil
            automaticDownloadTasks[feedURL] = nil
        }
        automaticDownloadTasks[feedURL] = task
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
        // Permission must be requested from a foreground settings flow.
        // A background refresh must never try to present the system permission
        // prompt; it can only deliver when the listener has already granted access.
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized ||
              settings.authorizationStatus == .provisional ||
              settings.authorizationStatus == .ephemeral else { return }
        // Deliver one notification per newly discovered episode, like
        // dedicated podcast clients. A shared thread groups alerts by show
        // in Notification Center without merging their individual messages.
        for (index, episodeTitle) in episodeTitles.enumerated() {
            let title = episodeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }

            let content = UNMutableNotificationContent()
            content.title = subscription.title
            content.body = title
            content.sound = .default
            content.threadIdentifier = "poddy.new.\(subscription.feedURL)"

            let request = UNNotificationRequest(
                identifier: "poddy.new.\(subscription.feedURL.hashValue).\(UUID().uuidString).\(index)",
                content: content,
                trigger: nil
            )
            try? await center.add(request)
        }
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

    private static func loadFeed(from rawValue: String, useConditionalRequest: Bool = false) async throws -> ParsedPodcastFeed {
        guard let url = validatedFeedURL(from: rawValue) else {
            throw RSSFeedError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        request.setValue(
            "application/rss+xml, application/atom+xml, application/xml, text/xml, */*;q=0.8",
            forHTTPHeaderField: "Accept"
        )
        // Some podcast hosts delay or reject requests that do not identify
        // themselves as a podcast client. Keep this stable across refreshes.
        request.setValue("Poddy/1.2 (iOS; Podcast RSS reader)", forHTTPHeaderField: "User-Agent")
        let validatorKey = "poddy.feed.validators.\(url.absoluteString)"
        if useConditionalRequest {
            let defaults = UserDefaults.standard
            if let etag = defaults.string(forKey: validatorKey + ".etag") {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            }
            if let lastModified = defaults.string(forKey: validatorKey + ".lastModified") {
                request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
            }
        }
        // Stream the feed with a hard byte limit. data(for:) buffers the entire
        // response before returning, so checking data.count afterwards does not
        // protect memory when a server sends a huge or unbounded response.
        let (bytes, response) = try await feedSession.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw RSSFeedError.missingHTTPResponse
        }
        guard let finalURL = httpResponse.url,
              isSafeFeedRedirect(from: url, to: finalURL) else {
            throw RSSFeedError.unsafeRedirect
        }
        if httpResponse.statusCode == 304 && useConditionalRequest {
            throw RSSFeedError.notModified
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw RSSFeedError.httpStatus(httpResponse.statusCode)
        }

        let maximumFeedBytes = 20 * 1_024 * 1_024
        if httpResponse.expectedContentLength > Int64(maximumFeedBytes) {
            throw RSSFeedError.feedTooLarge(limitMB: maximumFeedBytes / (1_024 * 1_024))
        }
        if let mimeType = response.mimeType?.lowercased(), mimeType == "text/html" {
            throw RSSFeedError.invalidContentType(mimeType)
        }

        var data = Data()
        let expectedSize = httpResponse.expectedContentLength > 0
            ? Int(httpResponse.expectedContentLength)
            : 256 * 1_024
        data.reserveCapacity(min(expectedSize, maximumFeedBytes))
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < maximumFeedBytes else {
                throw RSSFeedError.feedTooLarge(limitMB: maximumFeedBytes / (1_024 * 1_024))
            }
            data.append(byte)
        }
        guard !data.isEmpty else {
            throw RSSFeedError.emptyPayload
        }
        guard isValidFeedPayloadSize(
            actual: data.count,
            expected: httpResponse.expectedContentLength,
            maximum: maximumFeedBytes
        ) else {
            if httpResponse.expectedContentLength > 0 {
                throw RSSFeedError.incompletePayload(
                    expected: httpResponse.expectedContentLength,
                    actual: data.count
                )
            }
            throw RSSFeedError.invalidResponse
        }

        // XML parsing and HTML cleanup can be CPU-heavy for large archives.
        // Run that work away from the main actor so importing a large feed does
        // not freeze navigation, scrolling, or playback controls.
        let parsedFeed = try await Task.detached(priority: .userInitiated) {
            try RSSFeedParser(feedURL: url).parse(data: data)
        }.value

        // Store validators only after the body has been fully downloaded and
        // parsed. A malformed response must never make the next refresh treat
        // an unchanged/invalid response as a successful 304.
        if useConditionalRequest {
            let defaults = UserDefaults.standard
            if let etag = httpResponse.value(forHTTPHeaderField: "ETag") {
                defaults.set(etag, forKey: validatorKey + ".etag")
            }
            if let lastModified = httpResponse.value(forHTTPHeaderField: "Last-Modified") {
                defaults.set(lastModified, forKey: validatorKey + ".lastModified")
            }
        }
        return parsedFeed
    }
}
