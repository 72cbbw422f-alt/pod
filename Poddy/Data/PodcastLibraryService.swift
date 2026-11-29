import Foundation
import SwiftData

@MainActor
enum PodcastLibraryService {
    static func addOrRefresh(from rawValue: String, in context: ModelContext) async throws {
        let feed = try await loadFeed(from: rawValue)
        try save(feed, in: context)
    }

    static func save(_ feed: ParsedPodcastFeed, in context: ModelContext) throws {
        let feedURL = feed.id
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        let subscription = try context.fetch(descriptor).first ?? PodcastSubscription(feedURL: feedURL, title: feed.title)
        subscription.title = feed.title
        subscription.summary = feed.summary
        subscription.artworkURL = feed.artworkURL?.absoluteString
        subscription.lastRefreshedAt = .now
        if subscription.modelContext == nil { context.insert(subscription) }

        for episode in feed.episodes {
            let stableID = "\(feed.id)#\(episode.id)"
            let episodeDescriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == stableID })
            let stored = try context.fetch(episodeDescriptor).first ?? StoredEpisode(
                stableID: stableID, podcastFeedURL: feed.id, podcastTitle: feed.title,
                artworkURL: feed.artworkURL?.absoluteString, title: episode.title
            )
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
            if stored.modelContext == nil { context.insert(stored) }
        }
        try context.save()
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
