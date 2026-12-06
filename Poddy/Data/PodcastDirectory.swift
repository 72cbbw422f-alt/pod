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

struct ApplePodcastChartItem: Decodable, Identifiable {
    let id: String
    let name: String
    let artistName: String
    let artworkUrl100: URL?
    let url: URL?
    var artworkURL: URL? { artworkUrl100 }
}
