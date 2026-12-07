import Foundation

struct ParsedPodcastEpisode: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let summary: String
    let audioURL: URL?
    let chapterURL: URL?
    let publishedAt: Date?
    let duration: TimeInterval?
    /// False when the timestamp came only from Atom <updated> or could not be
    /// confirmed as an actual publication date.
    let hasExplicitPublicationDate: Bool

    init(
        id: String,
        title: String,
        summary: String,
        audioURL: URL?,
        chapterURL: URL?,
        publishedAt: Date?,
        duration: TimeInterval?,
        hasExplicitPublicationDate: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.audioURL = audioURL
        self.chapterURL = chapterURL
        self.publishedAt = publishedAt
        self.duration = duration
        self.hasExplicitPublicationDate = hasExplicitPublicationDate ?? (publishedAt != nil)
    }
}

struct ParsedPodcastFeed: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let summary: String
    let artworkURL: URL?
    let episodes: [ParsedPodcastEpisode]
}

enum RSSFeedError: LocalizedError, Equatable {
    case invalidURL
    case invalidResponse
    case missingHTTPResponse
    case unsafeRedirect
    case httpStatus(Int)
    case feedTooLarge(limitMB: Int)
    case invalidContentType(String)
    case incompletePayload(expected: Int64, actual: Int)
    case emptyPayload
    case emptyFeed
    case tooManyEpisodes
    case parsingFailed
    case notModified

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Ange en giltig webbadress till ett podcastflöde."
        case .invalidResponse:
            return "Podcastservern skickade ett svar som Poddy inte kunde använda."
        case .missingHTTPResponse:
            return "Podcastservern svarade inte med ett giltigt HTTP-svar."
        case .unsafeRedirect:
            return "Podcastflödet skickade vidare till en osäker webbadress."
        case .httpStatus(let code):
            return "Podcastservern svarade med HTTP-fel \(code)."
        case .feedTooLarge(let limitMB):
            return "Podcastflödet är större än Poddy tillåter (max \(limitMB) MB)."
        case .invalidContentType(let type):
            return "Podcastservern skickade ett oväntat innehåll (\(type))."
        case .incompletePayload(let expected, let actual):
            return "Podcastflödet laddades inte ned helt (\(actual) av \(expected) byte)."
        case .emptyPayload:
            return "Podcastservern skickade ett tomt flöde."
        case .emptyFeed:
            return "Flödet verkar sakna podcastinformation."
        case .tooManyEpisodes:
            return "Podcastflödet innehåller fler än 10 000 avsnitt och kan inte importeras säkert."
        case .parsingFailed:
            return "Podcastflödet kunde inte läsas. XML-innehållet verkar vara felaktigt."
        case .notModified:
            return "Podcastflödet har inte ändrats."
        }
    }
}

final class RSSFeedParser: NSObject, XMLParserDelegate {
    private struct TextFrame {
        let elementName: String
        var chunks: [String] = []
    }

    private struct DraftEpisode {
        var title = ""
        var summary = ""
        var identifier = ""
        var audioURL: URL?
        var chapterURL: URL?
        var publishedAt: Date?
        var updatedAt: Date?
        var duration: TimeInterval?
    }

    /// Bound parsed model growth even when a feed contains thousands of tiny or malformed items.
    static let maximumEpisodeCount = 10_000

    private let feedURL: URL
    private var feedTitle = ""
    private var feedSummary = ""
    private var artworkURL: URL?
    private var episodes: [ParsedPodcastEpisode] = []
    private var seenEpisodeIDs: Set<String> = []
    private var exceededEpisodeLimit = false
    private var currentEpisode: DraftEpisode?
    private var textFrames: [TextFrame] = []

    init(feedURL: URL) {
        self.feedURL = feedURL
    }

    func parse(data: Data) throws -> ParsedPodcastFeed {
        feedTitle = ""
        feedSummary = ""
        artworkURL = nil
        episodes = []
        seenEpisodeIDs = []
        exceededEpisodeLimit = false
        currentEpisode = nil
        textFrames = []
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            if exceededEpisodeLimit { throw RSSFeedError.tooManyEpisodes }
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
            episodes: episodes
        )
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
        let name = localName(elementName)
        textFrames.append(TextFrame(elementName: name))

        if name == "item" || name == "entry" {
            currentEpisode = DraftEpisode()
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
        textFrames[textFrames.count - 1].chunks.append(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let value = String(data: CDATABlock, encoding: .utf8) {
            textFrames[textFrames.count - 1].chunks.append(value)
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = localName(elementName)
        let frame = textFrames.popLast()
        let value = (frame?.chunks.joined() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if currentEpisode != nil {
            switch name {
            case "title":
                if currentEpisode?.title.isEmpty == true { currentEpisode?.title = value }
            case "description", "encoded", "summary", "content":
                if !value.isEmpty { currentEpisode?.summary = value }
            case "guid", "id":
                currentEpisode?.identifier = value
            case "pubdate", "published", "issued", "date":
                // Publication timestamps are authoritative. Do not let a later
                // Atom <updated> timestamp make an old episode look newly released.
                if currentEpisode?.publishedAt == nil {
                    currentEpisode?.publishedAt = Self.parseDate(value)
                }
            case "updated":
                if currentEpisode?.updatedAt == nil {
                    currentEpisode?.updatedAt = Self.parseDate(value)
                }
            case "duration":
                currentEpisode?.duration = Self.parseDuration(value)
            case "item", "entry":
                if let draft = currentEpisode { appendEpisode(draft) }
                currentEpisode = nil
                if exceededEpisodeLimit { parser.abortParsing() }
            default:
                break
            }
        } else {
            switch name {
            case "title":
                if feedTitle.isEmpty { feedTitle = value }
            case "description", "subtitle":
                if feedSummary.isEmpty { feedSummary = value }
            case "url", "logo":
                if artworkURL == nil, !value.isEmpty { artworkURL = resolvedURL(value) }
            case "icon":
                if artworkURL == nil, !value.isEmpty { artworkURL = resolvedURL(value) }
            default:
                break
            }
        }

        // Preserve descendant text for enclosing elements such as Acast's
        // content:encoded/description fields, which often contain nested HTML.
        if !textFrames.isEmpty, let frame {
            textFrames[textFrames.count - 1].chunks.append(contentsOf: frame.chunks)
        }
    }

    private func appendEpisode(_ draft: DraftEpisode) {
        guard episodes.count < Self.maximumEpisodeCount else {
            exceededEpisodeLimit = true
            return
        }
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
                publishedAt: draft.publishedAt ?? draft.updatedAt,
                duration: draft.duration,
                hasExplicitPublicationDate: draft.publishedAt != nil
            )
        )
    }

    private func localName(_ element: String) -> String {
        element.split(separator: ":").last.map(String.init)?.lowercased() ?? element.lowercased()
    }

    private func resolvedURL(_ value: String) -> URL? {
        URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: feedURL)?.absoluteURL
    }

    // Compile the expensive patterns once. A large podcast archive can call
    // cleanHTML thousands of times during a single refresh.
    private static let scriptStyleRegex = try! NSRegularExpression(
        pattern: "(?is)<(script|style)[^>]*>.*?</\\1>"
    )
    private static let markupRegex = try! NSRegularExpression(pattern: "(?s)<[^>]+>")
    private static let whitespaceRegex = try! NSRegularExpression(pattern: "\\s+")
    private static let numericEntityRegex = try! NSRegularExpression(
        pattern: "&#(?:([0-9]+)|[xX]([0-9a-fA-F]+));"
    )

    static func cleanHTML(_ raw: String) -> String {
        var value = raw
        // Preserve readable text while removing markup from RSS descriptions/show notes.
        value = scriptStyleRegex.stringByReplacingMatches(
            in: value, range: NSRange(value.startIndex..<value.endIndex, in: value), withTemplate: " "
        )
        value = markupRegex.stringByReplacingMatches(
            in: value, range: NSRange(value.startIndex..<value.endIndex, in: value), withTemplate: " "
        )
        let entities = [
            "&nbsp;": " ", "&amp;": "&", "&quot;": "\"", "&apos;": "'",
            "&#39;": "'", "&lt;": "<", "&gt;": ">", "&ndash;": "–",
            "&mdash;": "—", "&hellip;": "…"
        ]
        for (entity, replacement) in entities {
            value = value.replacingOccurrences(of: entity, with: replacement, options: .caseInsensitive)
        }
        value = decodeNumericHTMLEntities(in: value)
        value = whitespaceRegex.stringByReplacingMatches(
            in: value, range: NSRange(value.startIndex..<value.endIndex, in: value), withTemplate: " "
        )
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeNumericHTMLEntities(in input: String) -> String {
        var output = input
        let fullRange = NSRange(input.startIndex..<input.endIndex, in: input)
        let matches = numericEntityRegex.matches(in: input, range: fullRange)

        // Replace from the end so earlier UTF-16 ranges remain valid.
        for match in matches.reversed() {
            let numberRange = match.range(at: 1)
            let hexRange = match.range(at: 2)
            let radix = numberRange.location != NSNotFound ? 10 : 16
            let range = radix == 10 ? numberRange : hexRange
            guard let swiftRange = Range(range, in: output),
                  let replacementRange = Range(match.range, in: output) else { continue }
            let digits = String(output[swiftRange])
            guard let scalarValue = UInt32(digits, radix: radix),
                  let scalar = UnicodeScalar(scalarValue) else { continue }
            output.replaceSubrange(replacementRange, with: String(scalar))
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

    static func parseDate(_ value: String) -> Date? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        // ISO 8601 is common in Atom feeds. Try fractional seconds first because
        // the default formatter does not accept them on every OS release.
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        for options: ISO8601DateFormatter.Options in [
            [.withInternetDateTime, .withFractionalSeconds],
            [.withInternetDateTime],
            [.withFullDate]
        ] {
            isoFormatter.formatOptions = options
            if let date = isoFormatter.date(from: cleaned) { return date }
        }

        // RSS 2.0 uses RFC 822/1123 dates, but real feeds vary in weekday,
        // zero-padding, seconds, and timezone spelling.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.isLenient = false
        for format in [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, dd MMM yyyy HH:mm zzz",
            "EEE, d MMM yyyy HH:mm:ss zzz",
            "dd MMM yyyy HH:mm:ss zzz",
            "d MMM yyyy HH:mm:ss zzz",
            "dd MMM yyyy HH:mm zzz",
            "EEE, dd MMM yy HH:mm:ss zzz",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
            "yyyy-MM-dd"
        ] {
            formatter.dateFormat = format
            if let date = formatter.date(from: cleaned) { return date }
        }
        return nil
    }
}
