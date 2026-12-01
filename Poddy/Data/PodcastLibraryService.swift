import Foundation
import SwiftData

@MainActor
enum PodcastLibraryService {
    static func addOrRefresh(from rawValue: String, in context: ModelContext) async throws -> String {
        let feed = try await loadFeed(from: rawValue)
        let automaticDownloadIDs = try save(feed, in: context)
        try await downloadAutomaticInboxEpisodes(ids: automaticDownloadIDs, in: context)
        return feed.id
    }

    @discardableResult
    static func save(_ feed: ParsedPodcastFeed, in context: ModelContext) throws -> [String] {
        var newlyEligibleEpisodeIDs: [String] = []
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
                isInInbox: !isInitialImport && subscription.followsNewEpisodes && subscription.includeInInbox && isRecentRelease(episode.publishedAt, since: previousRefresh)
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
                stored.isInInbox = subscription.followsNewEpisodes && subscription.includeInInbox && isRecentRelease(episode.publishedAt, since: previousRefresh)
                if stored.isInInbox {
                    stored.isAutomaticInboxEpisode = true
                    newlyEligibleEpisodeIDs.append(stableID)
                }
            }
            if stored.modelContext == nil { context.insert(stored) }
            if isNewEpisode && stored.isInInbox && subscription.includeInQueue {
                let episodeID = stableID
                let queueDescriptor = FetchDescriptor<QueuedEpisode>(predicate: #Predicate { $0.episodeID == episodeID })
                if try context.fetch(queueDescriptor).isEmpty {
                    let queueItems = try context.fetch(FetchDescriptor<QueuedEpisode>())
                    let nextPosition = (queueItems.map(\\.position).max() ?? -1) + 1
                    context.insert(QueuedEpisode(episodeID: episodeID, position: nextPosition))
                }
            }
        }
        // Clear legacy back-catalogue entries that older builds incorrectly put in the inbox.
        let feedEpisodes = try context.fetch(FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL }
        ))
        let historicalCutoff = subscription.addedAt.addingTimeInterval(-7 * 24 * 60 * 60)
        for stored in feedEpisodes where stored.isInInbox && stored.isAutomaticInboxEpisode {
            if let publishedAt = stored.publishedAt, publishedAt < historicalCutoff {
                stored.isInInbox = false
            }
        }

        // Apply the podcast-specific active episode limit; zero means unlimited.
        let automaticInboxEpisodes = feedEpisodes
            .filter { $0.isInInbox && $0.isAutomaticInboxEpisode && !$0.isPlayed }
            .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        let retainedAutomaticEpisodes = subscription.episodeLimit > 0
            ? Array(automaticInboxEpisodes.prefix(subscription.episodeLimit))
            : automaticInboxEpisodes
        let retainedIDs = Set(retainedAutomaticEpisodes.map(\.stableID))
        for episode in automaticInboxEpisodes where !retainedIDs.contains(episode.stableID) {
            episode.isInInbox = false
            EpisodeDownloadService.removeDownload(for: episode)
        }
        let selectedIDs = retainedIDs
        subscription.lastRefreshedAt = .now
        try context.save()
        return newlyEligibleEpisodeIDs.filter { selectedIDs.contains($0) }
    }

    private static func downloadAutomaticInboxEpisodes(ids: [String], in context: ModelContext) async throws {
        for id in ids {
            let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == id })
            guard let episode = try context.fetch(descriptor).first,
                  episode.downloadedAudioPath == nil,
                  let rawURL = episode.audioURL,
                  let remoteURL = URL(string: rawURL) else { continue }
            let feedURL = episode.podcastFeedURL
            let subscriptionDescriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
            guard let subscription = try context.fetch(subscriptionDescriptor).first,
                  subscription.automaticDownloadsEnabled else { continue }
            do {
                let localURL = try await EpisodeDownloadService.download(from: remoteURL)
                episode.downloadedAudioPath = localURL.path
                episode.downloadedAt = .now
                try context.save()
            } catch {
                // Keep the episode visible in the inbox; the user can retry its download manually.
            }
        }
    }

    private static func isRecentRelease(_ publishedAt: Date?, since previousRefresh: Date?) -> Bool {
        guard let publishedAt else { return false }
        guard let previousRefresh else { return false }
        // Only episodes published since the last successful refresh count as new.
        // Older items discovered later remain available in the show archive for manual selection.
        return publishedAt >= previousRefresh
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
