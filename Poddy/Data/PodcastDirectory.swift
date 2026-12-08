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

    enum CodingKeys: String, CodingKey {
        case id = "collectionId"
        case title = "collectionName"
        case artist = "artistName"
        case feedURL = "feedUrl"
        case artworkURL = "artworkUrl600"
        case genre = "primaryGenreName"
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


/// Small local cache so Discover can render the last successful charts immediately
/// while a fresh response is fetched in the background.
enum ApplePodcastChartCache {
    static func load(_ chart: String, from defaults: UserDefaults = .standard) -> [ApplePodcastChartItem] {
        guard let data = defaults.data(forKey: cacheKey(for: chart)),
              let items = try? JSONDecoder().decode([ApplePodcastChartItem].self, from: data) else {
            return []
        }
        return items
    }

    static func save(_ items: [ApplePodcastChartItem], for chart: String, to defaults: UserDefaults = .standard) {
        guard !items.isEmpty, let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: cacheKey(for: chart))
    }

    private static func cacheKey(for chart: String) -> String {
        "poddy.discover.apple-chart.se.\(chart)"
    }
}
