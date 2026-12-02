import Foundation
import SwiftData

@MainActor
enum PodcastLibraryService {
    static func preview(from rawValue: String) async throws -> ParsedPodcastFeed {
        try await loadFeed(from: rawValue)
    }

    static func addOrRefresh(from rawValue: String, in context: ModelContext) async throws -> String {
        let feed = try await loadFeed(from: rawValue)
        _ = try save(feed, in: context)
        return feed.id
    }

    /// Imports the complete feed archive. Feed discovery never activates or downloads
    /// episodes: the listener must explicitly add an episode to Current.
    @discardableResult
    static func save(_ feed: ParsedPodcastFeed, in context: ModelContext) throws -> [String] {
        let feedURL = feed.id
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        let existingSubscription = try context.fetch(descriptor).first
        let isRefreshOfExistingSubscription = existingSubscription?.lastRefreshedAt != nil
        let subscription = existingSubscription ?? PodcastSubscription(feedURL: feedURL, title: feed.title)
        subscription.title = feed.title
        subscription.summary = feed.summary
        subscription.artworkURL = feed.artworkURL?.absoluteString
        if subscription.modelContext == nil { context.insert(subscription) }

        for episode in feed.episodes {
            let stableID = "\(feed.id)#\(episode.id)"
            let episodeDescriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == stableID })
            let existingEpisode = try context.fetch(episodeDescriptor).first
            let isNewEpisodeOnRefresh = existingEpisode == nil && isRefreshOfExistingSubscription
            let stored = existingEpisode ?? StoredEpisode(
                stableID: stableID,
                podcastFeedURL: feed.id,
                podcastTitle: feed.title,
                artworkURL: feed.artworkURL?.absoluteString,
                title: episode.title,
                isInInbox: isNewEpisodeOnRefresh,
                isAutomaticInboxEpisode: isNewEpisodeOnRefresh
            )

            if isNewEpisodeOnRefresh {
                stored.isInInbox = true
                stored.isAutomaticInboxEpisode = true
            }
            stored.podcastFeedURL = feed.id
            stored.podcastTitle = feed.title
            stored.artworkURL = feed.artworkURL?.absoluteString
            stored.title = episode.title
            stored.summary = episode.summary
            stored.audioURL = episode.audioURL?.absoluteString
            stored.chapterURL = episode.chapterURL?.absoluteString
            stored.publishedAt = episode.publishedAt
            stored.duration = episode.duration

            if stored.modelContext == nil { context.insert(stored) }
        }

        // Migrate every stored episode for this show, including entries no longer
        // present in the latest RSS window.
        let storedFeedEpisodes = try context.fetch(FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL }
        ))
        for stored in storedFeedEpisodes {
            if stored.isInInbox && !stored.isAutomaticInboxEpisode {
                // Manual Current selection is represented separately from automatic notifications.
                stored.isInCurrent = true
            }
        }

        subscription.lastRefreshedAt = .now
        try context.save()
        return []
    }

    /// Explicit plus action: activates an archived episode in Current/Inbox.
    static func addToCurrent(_ episode: StoredEpisode, in context: ModelContext) throws {
        episode.isInInbox = true
        episode.isInCurrent = true
        episode.isAutomaticInboxEpisode = false
        try context.save()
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

        return try RSSFeedParser(feedURL: url).parse(data: data)
    }
}
