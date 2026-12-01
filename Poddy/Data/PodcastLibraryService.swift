import Foundation
import SwiftData

@MainActor
enum PodcastLibraryService {
    static func addOrRefresh(from rawValue: String, in context: ModelContext) async throws -> String {
        let feed = try await loadFeed(from: rawValue)
        try save(feed, in: context)
        return feed.id
    }

    static func save(_ feed: ParsedPodcastFeed, in context: ModelContext) throws {
        let feedURL = feed.id
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        let existingSubscription = try context.fetch(descriptor).first
        let isInitialImport = existingSubscription == nil
        let previousRefresh = existingSubscription?.lastRefreshedAt
        let subscription = existingSubscription ?? PodcastSubscription(feedURL: feedURL, title: feed.title)
        subscription.title = feed.title
        subscription.summary = feed.summary
        subscription.artworkURL = feed.artworkURL?.absoluteString
        if subscription.modelContext == nil { context.insert(subscription) }

        for episode in feed.episodes {
            let stableID = "\(feed.id)#\(episode.id)"
            let episodeDescriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == stableID })
            let existingEpisode = try context.fetch(episodeDescriptor).first
            let isNewEpisode = existingEpisode == nil
            let stored = existingEpisode ?? StoredEpisode(
                stableID: stableID, podcastFeedURL: feed.id, podcastTitle: feed.title,
                artworkURL: feed.artworkURL?.absoluteString, title: episode.title,
                isInInbox: !isInitialImport && isRecentRelease(episode.publishedAt, since: previousRefresh)
            )
            // First subscription establishes a baseline: historical back-catalogue is not "new".
            // Later refreshes put only genuinely recent additions into the inbox.
            // Preserve playback position, download, inbox, saved and played state on refresh.
            stored.podcastFeedURL = feed.id
            stored.podcastTitle = feed.title
            stored.artworkURL = feed.artworkURL?.absoluteString
            stored.title = episode.title
            stored.summary = episode.summary
            stored.audioURL = episode.audioURL?.absoluteString
            stored.chapterURL = episode.chapterURL?.absoluteString
            stored.publishedAt = episode.publishedAt
            stored.duration = episode.duration
            if isNewEpisode && !isInitialImport {
                stored.isInInbox = isRecentRelease(episode.publishedAt, since: previousRefresh)
            }
            if stored.modelContext == nil { context.insert(stored) }
        }
        // Clear legacy back-catalogue entries that older builds incorrectly put in the inbox.
        let feedEpisodes = try context.fetch(FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL }
        ))
        let historicalCutoff = subscription.addedAt.addingTimeInterval(-7 * 24 * 60 * 60)
        for stored in feedEpisodes where stored.isInInbox {
            if let publishedAt = stored.publishedAt, publishedAt < historicalCutoff {
                stored.isInInbox = false
            }
        }

        subscription.lastRefreshedAt = .now
        try context.save()
    }

    private static func isRecentRelease(_ publishedAt: Date?, since previousRefresh: Date?) -> Bool {
        guard let publishedAt else { return true }
        guard let previousRefresh else { return false }
        // Feeds can be refreshed late or publish in batches; ignore back-catalogue entries.
        return publishedAt >= previousRefresh.addingTimeInterval(-7 * 24 * 60 * 60)
    }

    private static func loadFeed(from rawValue: String) async throws -> ParsedPodcastFeed {
        guard let url = URL(string: rawValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw RSSFeedError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw RSSFeedError.invalidResponse
        }
        return try RSSFeedParser(feedURL: url).parse(data: data)
    }
}
