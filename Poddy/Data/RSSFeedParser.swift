import Foundation

struct ParsedPodcastEpisode: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let summary: String
    let audioURL: URL?
    let chapterURL: URL?
    let publishedAt: Date?
    let duration: TimeInterval?
}

struct ParsedPodcastFeed: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let summary: String
    let artworkURL: URL?
    let language: String?
    let episodes: [ParsedPodcastEpisode]

    // Keep existing call sites source-compatible; feeds without declared
    // language remain unknown rather than being assigned a guessed locale.
    init(
        id: String,
        title: String,
        summary: String,
        artworkURL: URL?,
        language: String? = nil,
        episodes: [ParsedPodcastEpisode]
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.artworkURL = artworkURL
        self.language = language
        self.episodes = episodes
    }
}

enum RSSFeedError: LocalizedError {
    case invalidURL
    case invalidResponse
    case emptyFeed
    case parsingFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Ange en giltig webbadress till ett podcastflöde."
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
        var identifier = ""
        var audioURL: URL?
        var chapterURL: URL?
        var publishedAt: Date?
        var duration: TimeInterval?
    }

    private let feedURL: URL
    // Compile text-cleanup expressions once instead of once per description.
    private static let scriptStyleRegex = try? NSRegularExpression(
        pattern: "(?is)<(script|style)[^>]*>.*?</\\1>"
    )
    private static let htmlTagRegex = try? NSRegularExpression(pattern: "(?s)<[^>]+>")
    private static let whitespaceRegex = try? NSRegularExpression(pattern: "\\s+")
    private static let namedEntityRegex = try? NSRegularExpression(
        pattern: "&(?:nbsp|amp|quot|apos|#39|lt|gt|ndash|mdash|hellip);",
        options: [.caseInsensitive]
    )
    private static let numericEntityRegex = try? NSRegularExpression(
        pattern: "&#(?:([0-9]+)|[xX]([0-9a-fA-F]+));"
    )

    // Reuse date parsers for every item in this feed. Creating DateFormatter
    // instances for each of thousands of episodes is needlessly expensive.
    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
    private let isoDateFormatter = ISO8601DateFormatter()
    private var feedTitle = ""
    private var feedSummary = ""
    private var artworkURL: URL?
    private var feedLanguage: String?
    private var episodes: [ParsedPodcastEpisode] = []
    private var seenEpisodeIDs: Set<String> = []
    private var currentEpisode: DraftEpisode?
    private var textBuffer = ""

    init(feedURL: URL) {
        self.feedURL = feedURL
    }

    func parse(data: Data) throws -> ParsedPodcastFeed {
        feedTitle = ""
        feedSummary = ""
        artworkURL = nil
        feedLanguage = nil
        episodes = []
        seenEpisodeIDs = []
        currentEpisode = nil
        textBuffer = ""
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            throw parser.parserError ?? RSSFeedError.parsingFailed
        }
        guard !feedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RSSFeedError.emptyFeed
        }
        return ParsedPodcastFeed(
            id: feedURL.absoluteString,
            title: feedTitle,
            summary: Self.cleanHTML(feedSummary),
            artworkURL: artworkURL,
            language: feedLanguage,
            episodes: episodes
        )
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
        let name = localName(elementName)
        textBuffer = ""

        if name == "item" || name == "entry" {
            currentEpisode = DraftEpisode()
        }

        // Atom commonly declares its language on the root <feed> element
        // rather than as an RSS <language> child.
        if currentEpisode == nil, feedLanguage == nil,
           let declaredLanguage = attributes["xml:lang"] ?? attributes["lang"],
           !declaredLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            feedLanguage = declaredLanguage.lowercased()
        }

        if currentEpisode != nil {
            if name == "chapters", let rawURL = attributes["url"] {
                currentEpisode?.chapterURL = resolvedURL(rawURL)
            } else if name == "enclosure", let rawURL = attributes["url"] {
                currentEpisode?.audioURL = resolvedURL(rawURL)
            } else if name == "link" {
                let relation = attributes["rel"]?.lowercased() ?? "alternate"
                let type = attributes["type"]?.lowercased() ?? ""
                if relation == "enclosure" || type.hasPrefix("audio/") {
                    if let href = attributes["href"] {
                        currentEpisode?.audioURL = resolvedURL(href)
                    }
                }
            } else if name == "content",
                      let rawURL = attributes["url"],
                      (attributes["type"]?.lowercased().hasPrefix("audio/") ?? false) {
                currentEpisode?.audioURL = resolvedURL(rawURL)
            }
        } else {
            if name == "image", let href = attributes["href"] {
                artworkURL = resolvedURL(href)
            }
            if name == "logo", let href = attributes["href"] {
                artworkURL = resolvedURL(href)
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let value = String(data: CDATABlock, encoding: .utf8) {
            textBuffer += value
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = localName(elementName)
        let value = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if currentEpisode != nil {
            switch name {
            case "title":
                if currentEpisode?.title.isEmpty == true { currentEpisode?.title = value }
            case "description", "encoded", "summary", "content":
                if !value.isEmpty { currentEpisode?.summary = value }
            case "guid", "id":
                currentEpisode?.identifier = value
            case "pubdate", "published", "updated", "date":
                currentEpisode?.publishedAt = parseDate(value)
            case "duration":
                currentEpisode?.duration = Self.parseDuration(value)
            case "item", "entry":
                if let draft = currentEpisode { appendEpisode(draft) }
                currentEpisode = nil
            default:
                break
            }
        } else {
            switch name {
            case "title":
                if feedTitle.isEmpty { feedTitle = value }
            case "description", "subtitle":
                if feedSummary.isEmpty { feedSummary = value }
            case "language":
                if feedLanguage == nil, !value.isEmpty { feedLanguage = value.lowercased() }
            case "url", "logo":
                if artworkURL == nil, !value.isEmpty { artworkURL = resolvedURL(value) }
            case "icon":
                if artworkURL == nil, !value.isEmpty { artworkURL = resolvedURL(value) }
            default:
                break
            }
        }

        textBuffer = ""
    }

    private func appendEpisode(_ draft: DraftEpisode) {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let identifier = draft.identifier.isEmpty
            ? (draft.audioURL?.absoluteString ?? title)
            : draft.identifier
        guard seenEpisodeIDs.insert(identifier).inserted else { return }
        episodes.append(
            ParsedPodcastEpisode(
                id: identifier,
                title: title,
                summary: Self.cleanHTML(draft.summary),
                audioURL: draft.audioURL,
                chapterURL: draft.chapterURL,
                publishedAt: draft.publishedAt,
                duration: draft.duration
            )
        )
    }

    private func localName(_ element: String) -> String {
        element.split(separator: ":").last.map(String.init)?.lowercased() ?? element.lowercased()
    }

    private func resolvedURL(_ value: String) -> URL? {
        URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: feedURL)?.absoluteURL
    }

    static func cleanHTML(_ raw: String) -> String {
        var value = raw
        // Preserve readable text while removing markup from RSS descriptions/show notes.
        value = replacingMatches(using: scriptStyleRegex, in: value, with: " ")
        value = replacingMatches(using: htmlTagRegex, in: value, with: " ")
        value = decodeNamedHTMLEntities(in: value)
        value = decodeNumericHTMLEntities(in: value)
        value = replacingMatches(using: whitespaceRegex, in: value, with: " ")
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replacingMatches(
        using regex: NSRegularExpression?,
        in input: String,
        with replacement: String
    ) -> String {
        guard let regex else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(
            in: input,
            range: range,
            withTemplate: replacement
        )
    }

    private static func decodeNamedHTMLEntities(in input: String) -> String {
        guard let regex = namedEntityRegex else { return input }
        var output = input
        let fullRange = NSRange(input.startIndex..<input.endIndex, in: input)
        let matches = regex.matches(in: input, range: fullRange)

        // Replace from the end and decode each original token only once. This
        // avoids order-dependent results such as "&amp;lt;" becoming "<".
        for match in matches.reversed() {
            guard let range = Range(match.range, in: output) else { continue }
            let entity = output[range].lowercased()
            let decoded: String
            switch entity {
            case "&nbsp;": decoded = " "
            case "&amp;": decoded = "&"
            case "&quot;": decoded = "\""
            case "&apos;", "&#39;": decoded = "'"
            case "&lt;": decoded = "<"
            case "&gt;": decoded = ">"
            case "&ndash;": decoded = "–"
            case "&mdash;": decoded = "—"
            case "&hellip;": decoded = "…"
            default: continue
            }
            output.replaceSubrange(range, with: decoded)
        }
        return output
    }

    private static func decodeNumericHTMLEntities(in input: String) -> String {
        guard let regex = numericEntityRegex else { return input }
        var output = input
        let fullRange = NSRange(input.startIndex..<input.endIndex, in: input)
        let matches = regex.matches(in: input, range: fullRange)

        // Replace from the end so earlier UTF-16 ranges remain valid.
        for match in matches.reversed() {
            let numberRange = match.range(at: 1)
            let hexRange = match.range(at: 2)
            let radix = numberRange.location != NSNotFound ? 10 : 16
            let range = radix == 10 ? numberRange : hexRange
            guard let swiftRange = Range(range, in: output),
                  let fullSwiftRange = Range(match.range, in: output) else { continue }
            let digits = String(output[swiftRange])
            guard let value = UInt32(digits, radix: radix),
                  let scalar = UnicodeScalar(value) else { continue }
            output.replaceSubrange(fullSwiftRange, with: String(scalar))
        }
        return output
    }

    private static func parseDuration(_ value: String) -> TimeInterval? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let parts = cleaned.split(separator: ":", omittingEmptySubsequences: false)
        let seconds: Double
        if parts.count == 1 {
            guard let numeric = Double(cleaned), numeric.isFinite, numeric >= 0 else { return nil }
            seconds = numeric
        } else {
            // Podcast durations are conventionally MM:SS or HH:MM:SS.
            guard (2...3).contains(parts.count) else { return nil }
            let values = parts.compactMap { Double($0) }
            guard values.count == parts.count,
                  values.allSatisfy({ $0.isFinite && $0 >= 0 }),
                  let last = values.last, last < 60,
                  (values.count == 2 || values[1] < 60) else { return nil }
            seconds = values.reversed().enumerated().reduce(0) { total, part in
                total + part.element * pow(60, Double(part.offset))
            }
        }
        return seconds.isFinite ? seconds : nil
    }

    private func parseDate(_ value: String) -> Date? {
        for format in [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, dd MMM yyyy HH:mm zzz",
            "yyyy-MM-dd'T'HH:mm:ssZ"
        ] {
            dateFormatter.dateFormat = format
            if let date = dateFormatter.date(from: value) { return date }
        }
        if let date = isoDateFormatter.date(from: value) { return date }
        isoDateFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return isoDateFormatter.date(from: value)
    }
}
