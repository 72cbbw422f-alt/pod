import Foundation
import SwiftData
import UserNotifications

@MainActor
enum PodcastLibraryService {
    static func preview(from rawValue: String) async throws -> ParsedPodcastFeed {
        try await loadFeed(from: rawValue)
    }

    /// Imports a feed archive without triggering refresh side effects such as
    /// notifications or automatic episode downloads. OPML import should only
    /// populate the library; downloads remain an explicit listener action.
    static func importArchive(from rawValue: String, in context: ModelContext) async throws -> String {
        let feed = try await loadFeed(from: rawValue)
        try await save(feed, in: context)
        return feed.id
    }

    static func addOrRefresh(from rawValue: String, in context: ModelContext, allowNotificationAuthorization: Bool = true) async throws -> String {
        let feed = try await loadFeed(from: rawValue)
        let newReleaseIDs = try await save(feed, in: context)
        let feedURL = feed.id
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        if let subscription = try context.fetch(descriptor).first {
            if subscription.notificationsEnabled && !newReleaseIDs.isEmpty {
                let titles = newReleaseIDs.compactMap { episodeID -> String? in
                    let episodeDescriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == episodeID })
                    return try? context.fetch(episodeDescriptor).first?.title
                }
                await notifyNewEpisodes(for: subscription, episodeTitles: titles, allowAuthorizationRequest: allowNotificationAuthorization)
            }
            if subscription.automaticDownloadsEnabled {
                let limit = subscription.episodeLimit > 0 ? subscription.episodeLimit : newReleaseIDs.count
                for episodeID in newReleaseIDs.prefix(limit) {
                    let episodeDescriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == episodeID })
                    guard let episode = try context.fetch(episodeDescriptor).first,
                          !episode.isSaved,
                          episode.downloadedAudioPath == nil,
                          let audioURL = episode.audioURL.flatMap(URL.init(string:)) else { continue }
                    do {
                        let localURL = try await EpisodeDownloadService.download(from: audioURL)
                        episode.downloadedAudioPath = localURL.path
                        episode.downloadedAt = .now
                        try context.save()
                    } catch {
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
    static func save(_ feed: ParsedPodcastFeed, in context: ModelContext) async throws -> [String] {
        let feedURL = feed.id
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        let existingSubscription = try context.fetch(descriptor).first
        let subscription = existingSubscription ?? PodcastSubscription(feedURL: feedURL, title: feed.title)
        let previousRefreshAt = existingSubscription?.lastRefreshedAt
        subscription.title = feed.title
        subscription.summary = feed.summary
        subscription.artworkURL = feed.artworkURL?.absoluteString
        if subscription.modelContext == nil { context.insert(subscription) }

        // Fetch this feed's archive once. Fetching one SwiftData record per
        // episode makes large OPML imports increasingly expensive (N database
        // round-trips per feed) and can make the UI feel unresponsive.
        let archiveDescriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL }
        )
        let existingFeedEpisodes = try context.fetch(archiveDescriptor)
        var episodesByStableID = Dictionary(
            existingFeedEpisodes.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // First subscription imports the full back catalogue without inbox noise.
        // Later, only unseen releases newer than the last successful refresh enter the inbox.
        var newReleaseIDs: [String] = []
        for (index, episode) in feed.episodes.enumerated() {
            // Large podcast archives can contain hundreds or thousands of episodes.
            // Yield periodically so SwiftUI can process input and render while the
            // main-actor ModelContext remains safely isolated.
            if index > 0 && index.isMultiple(of: 8) {
                await Task.yield()
            }
            let stableID = "\(feed.id)#\(episode.id)"
            let existingEpisode = episodesByStableID[stableID]
            // Only classify an unseen episode as a new release when its
            // publication date is strictly newer than the last successful refresh.
            // Do not use a fixed look-back window: listeners may go offline for
            // several days and must still receive every release published meanwhile.
            let isNewRelease = subscription.followsNewEpisodes
                && existingEpisode == nil
                && previousRefreshAt.map { lastRefresh in
                    episode.publishedAt.map { $0 > lastRefresh } == true
                } == true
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

            if let existingEpisode {
                // RSS refreshes often return the same large back catalogue.
                // Avoid marking thousands of unchanged SwiftData rows as dirty:
                // that creates needless database writes and UI invalidations.
                let artworkURL = feed.artworkURL?.absoluteString
                let audioURL = episode.audioURL?.absoluteString
                let chapterURL = episode.chapterURL?.absoluteString
                if existingEpisode.podcastFeedURL != feed.id { existingEpisode.podcastFeedURL = feed.id }
                if existingEpisode.podcastTitle != feed.title { existingEpisode.podcastTitle = feed.title }
                if existingEpisode.artworkURL != artworkURL { existingEpisode.artworkURL = artworkURL }
                if existingEpisode.title != episode.title { existingEpisode.title = episode.title }
                if existingEpisode.summary != episode.summary { existingEpisode.summary = episode.summary }
                if existingEpisode.audioURL != audioURL { existingEpisode.audioURL = audioURL }
                if existingEpisode.chapterURL != chapterURL { existingEpisode.chapterURL = chapterURL }
                if existingEpisode.publishedAt != episode.publishedAt { existingEpisode.publishedAt = episode.publishedAt }
                if existingEpisode.duration != episode.duration { existingEpisode.duration = episode.duration }
            } else {
                stored.podcastFeedURL = feed.id
                stored.podcastTitle = feed.title
                stored.artworkURL = feed.artworkURL?.absoluteString
                stored.title = episode.title
                stored.summary = episode.summary
                stored.audioURL = episode.audioURL?.absoluteString
                stored.chapterURL = episode.chapterURL?.absoluteString
                stored.publishedAt = episode.publishedAt
                stored.duration = episode.duration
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
        try context.save()
        return newReleaseIDs
    }

    /// Explicit plus action: activates an archived episode in Current/Inbox.
    static func addToCurrent(_ episode: StoredEpisode, in context: ModelContext) throws {
        episode.isInInbox = true
        episode.isInCurrent = true
        episode.isAutomaticInboxEpisode = false
        try context.save()
    }


    private static func notifyNewEpisodes(for subscription: PodcastSubscription, episodeTitles: [String], allowAuthorizationRequest: Bool) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            guard allowAuthorizationRequest else { return }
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

    private static func loadFeed(from rawValue: String) async throws -> ParsedPodcastFeed {
        guard let url = URL(string: rawValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw RSSFeedError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(
            "application/rss+xml, application/atom+xml, application/xml, text/xml, */*;q=0.8",
            forHTTPHeaderField: "Accept"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw RSSFeedError.invalidResponse
        }

        // A number of hosts return a successful HTML login/error page instead of
        // the requested feed. Surface that as a fetch error rather than a vague
        // XML parsing failure. Keep XML and RSS-specific MIME types fully supported.
        let mimeType = response.mimeType?.lowercased()
        guard mimeType != "text/html",
              !data.isEmpty,
              data.count <= 20 * 1_024 * 1_024 else {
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
