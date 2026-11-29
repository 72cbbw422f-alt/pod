import Foundation

struct ParsedPodcastEpisode: Identifiable, Hashable {
    let id: String
    let title: String
    let summary: String
    let audioURL: URL?
    let publishedAt: Date?
    let duration: TimeInterval?
}

struct ParsedPodcastFeed: Identifiable, Hashable {
    let id: String
    let title: String
    let summary: String
    let artworkURL: URL?
    let episodes: [ParsedPodcastEpisode]
}

enum RSSFeedError: LocalizedError {
    case invalidURL
    case invalidResponse
    case emptyFeed
    case parsingFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Ange en giltig webbadress till ett RSS-flöde."
        case .invalidResponse: return "Podcastflödet kunde inte hämtas."
        case .emptyFeed: return "Flödet verkar sakna podcastinformation."
        case .parsingFailed: return "Podcastflödet kunde inte läsas."
        }
    }
}

final class RSSFeedParser: NSObject, XMLParserDelegate {
    private struct DraftEpisode {
        var title = ""
        var summary = ""
        var guid = ""
        var audioURL: URL?
        var publishedAt: Date?
        var duration: TimeInterval?
    }

    private var feedURL: URL
    private var feedTitle = ""
    private var feedSummary = ""
    private var artworkURL: URL?
    private var episodes: [ParsedPodcastEpisode] = []
    private var currentEpisode: DraftEpisode?
    private var currentElement = ""
    private var textBuffer = ""

    init(feedURL: URL) {
        self.feedURL = feedURL
    }

    func parse(data: Data) throws -> ParsedPodcastFeed {
        let parser = XMLParser(data: data)
        parser.delegate = self
        guard parser.parse() else {
            throw parser.parserError ?? RSSFeedError.parsingFailed
        }
        guard !feedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RSSFeedError.emptyFeed
        }
        return ParsedPodcastFeed(
            id: feedURL.absoluteString,
            title: feedTitle,
            summary: feedSummary,
            artworkURL: artworkURL,
            episodes: episodes
        )
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = localName(elementName)
        currentElement = name
        textBuffer = ""

        if name == "item" {
            currentEpisode = DraftEpisode()
        }

        if name == "enclosure", currentEpisode != nil, let rawURL = attributeDict["url"] {
            currentEpisode?.audioURL = URL(string: rawURL, relativeTo: feedURL)?.absoluteURL
        }

        if name == "image", currentEpisode == nil, let rawURL = attributeDict["href"] {
            artworkURL = URL(string: rawURL, relativeTo: feedURL)?.absoluteURL
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = localName(elementName)
        let value = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if var draft = currentEpisode {
            switch name {
            case "title": draft.title = value
            case "description", "encoded", "summary": draft.summary = value
            case "guid", "id": draft.guid = value
            case "pubdate", "published", "updated": draft.publishedAt = Self.parseDate(value)
            case "duration": draft.duration = Self.parseDuration(value)
            default: break
            }
            currentEpisode = draft

            if name == "item" {
                appendEpisode(draft)
                currentEpisode = nil
            }
        } else {
            switch name {
            case "title":
                if feedTitle.isEmpty { feedTitle = value }
            case "description", "subtitle":
                if feedSummary.isEmpty { feedSummary = value }
            case "url":
                if artworkURL == nil { artworkURL = URL(string: value, relativeTo: feedURL)?.absoluteURL }
            default: break
            }
        }

        currentElement = ""
        textBuffer = ""
    }

    private func appendEpisode(_ draft: DraftEpisode) {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let identifier = draft.guid.isEmpty ? (draft.audioURL?.absoluteString ?? title) : draft.guid
        episodes.append(
            ParsedPodcastEpisode(
                id: identifier,
                title: title,
                summary: draft.summary,
                audioURL: draft.audioURL,
                publishedAt: draft.publishedAt,
                duration: draft.duration
            )
        )
    }

    private func localName(_ element: String) -> String {
        element.split(separator: ":").last.map(String.init)?.lowercased() ?? element.lowercased()
    }

    private static func parseDuration(_ value: String) -> TimeInterval? {
        let parts = value.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return Double(value) }
        return parts.reversed().enumerated().reduce(0) { total, part in
            total + part.element * pow(60, Double(part.offset))
        }
    }

    private static func parseDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm zzz", "yyyy-MM-dd'T'HH:mm:ssZ"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return ISO8601DateFormatter().date(from: value)
    }
}
