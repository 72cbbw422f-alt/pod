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

enum PodcastGenre: Int, CaseIterable {
    case arts = 1301
    case business = 1321
    case comedy = 1303
    case health = 1512
    case history = 1487
    case kidsAndFamily = 1305
    case news = 1489
    case science = 1533
    case societyAndCulture = 1324
    case sports = 1545
    case technology = 1318
    case trueCrime = 1488

    var searchTerm: String {
        switch self {
        case .arts: return "arts culture podcast"
        case .business: return "business entrepreneurship podcast"
        case .comedy: return "comedy humor podcast"
        case .health: return "health fitness podcast"
        case .history: return "history podcast"
        case .kidsAndFamily: return "kids family podcast"
        case .news: return "news current affairs podcast"
        case .science: return "science podcast"
        case .societyAndCulture: return "society culture podcast"
        case .sports: return "sports podcast"
        case .technology: return "technology podcast"
        case .trueCrime: return "true crime podcast"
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

struct ApplePodcastChartItem: Decodable, Identifiable {
    let id: String
    let name: String
    let artistName: String
    let artworkUrl100: URL?
    let url: URL?
    var artworkURL: URL? { artworkUrl100 }
}
