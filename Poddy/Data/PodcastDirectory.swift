import Foundation

struct PodcastDirectoryResponse: Decodable {
    let results: [PodcastDirectoryResult]
}

struct PodcastDirectoryResult: Decodable, Identifiable {
    let id: Int
    let title: String
    let artist: String
    let feedURL: String?
    let artworkURL: URL?
    let genre: String?
    let releaseDate: String?

    /// Only expose feed URLs that can safely be used by the app's network clients.
    /// Apple directory metadata is external input and may contain malformed or non-web URLs.
    var usableFeedURL: String? {
        guard let feedURL,
              let components = URLComponents(string: feedURL),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url,
              url.host != nil else { return nil }
        return url.absoluteString
    }

    enum CodingKeys: String, CodingKey {
        case id = "collectionId"
        case title = "collectionName"
        case artist = "artistName"
        case feedURL = "feedUrl"
        case artworkURL = "artworkUrl600"
        case genre = "primaryGenreName"
        case releaseDate
    }
}



/// Minimal subscription identity used by discovery matching and its unit tests.
struct PodcastSubscriptionIdentity: Equatable {
    let feedURL: String
    let title: String
}

/// Matches Apple catalogue entries against the user's library. Feed URLs are
/// authoritative when equal; exact normalized titles are a fallback for RSS
/// redirects and alternate catalogue feed URLs.
enum PodcastSubscriptionMatcher {
    static func normalizedFeedIdentity(_ rawURL: String) -> String {
        guard var components = URLComponents(string: rawURL) else { return rawURL }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        components.fragment = nil
        return components.string ?? rawURL
    }

    static func normalizedTitle(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined()
    }

    static func isSubscribed(
        _ result: PodcastDirectoryResult,
        subscriptions: [PodcastSubscriptionIdentity]
    ) -> Bool {
        let candidateTitle = normalizedTitle(result.title)
        let candidateFeed = result.usableFeedURL.map(normalizedFeedIdentity)
        return subscriptions.contains { subscription in
            if let candidateFeed,
               normalizedFeedIdentity(subscription.feedURL) == candidateFeed {
                return true
            }
            return !candidateTitle.isEmpty &&
                normalizedTitle(subscription.title) == candidateTitle
        }
    }
}

enum PodcastDirectoryError: Error {
    case invalidEndpoint
    case requestFailed
}


struct ApplePodcastChartResponse: Decodable {
    let feed: ApplePodcastChartFeed
}

struct ApplePodcastChartFeed: Decodable {
    let results: [ApplePodcastChartItem]
}

struct ApplePodcastChartItem: Codable, Identifiable {
    let id: String
    let name: String
    let artistName: String
    let artworkUrl100: URL?
    let url: URL?
    var artworkURL: URL? { artworkUrl100 }
}
