import Foundation
import UniformTypeIdentifiers

struct OPMLSubscription: Equatable {
    let title: String
    let feedURL: URL
}

enum OPMLTransferError: LocalizedError, Equatable {
    case invalidDocument
    case noFeeds
    case documentTooLarge
    case tooManySubscriptions
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .invalidDocument: return "Filen är inte en giltig OPML-fil."
        case .noFeeds: return "Filen innehåller inga podcastflöden."
        case .documentTooLarge: return "OPML-filen är för stor. Maximal storlek är 10 MB."
        case .tooManySubscriptions: return "OPML-filen innehåller fler än 5 000 poddar. Dela upp importen i mindre filer."
        case .exportFailed: return "Kunde inte skapa OPML-filen."
        }
    }
}

final class OPMLParser: NSObject, XMLParserDelegate {
    static let maximumDocumentSize = 10 * 1_024 * 1_024
    static let maximumSubscriptionCount = 5_000

    private var subscriptions: [OPMLSubscription] = []
    private var parseError: Error?
    private var exceededSubscriptionLimit = false

    static func parse(data: Data) throws -> [OPMLSubscription] {
        guard !data.isEmpty else { throw OPMLTransferError.invalidDocument }
        guard data.count <= maximumDocumentSize else { throw OPMLTransferError.documentTooLarge }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        let delegate = OPMLParser()
        parser.delegate = delegate
        guard parser.parse(), delegate.parseError == nil else {
            if delegate.exceededSubscriptionLimit {
                throw OPMLTransferError.tooManySubscriptions
            }
            throw delegate.parseError ?? OPMLTransferError.invalidDocument
        }
        let unique = Dictionary(
            delegate.subscriptions.map { ($0.feedURL.absoluteString.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let result = unique.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        guard !result.isEmpty else { throw OPMLTransferError.noFeeds }
        return result
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String : String] = [:]) {
        guard elementName.lowercased() == "outline" else { return }
        guard subscriptions.count < Self.maximumSubscriptionCount else {
            // Stop instead of silently importing a truncated subscription list.
            exceededSubscriptionLimit = true
            parser.abortParsing()
            return
        }
        guard let rawURL = attributeDict["xmlUrl"] ?? attributeDict["xmlurl"] ?? attributeDict["feedUrl"] ?? attributeDict["feedurl"],
              let url = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else { return }
        let rawTitle = attributeDict["title"] ?? attributeDict["text"] ?? url.host ?? "Podcast"
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        subscriptions.append(OPMLSubscription(
            title: title.isEmpty ? (url.host ?? "Podcast") : title,
            feedURL: url
        ))
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }

    func parser(_ parser: XMLParser, validationErrorOccurred validationError: Error) {
        self.parseError = validationError
    }
}

enum OPMLExporter {
    static func data(from subscriptions: [PodcastSubscription]) throws -> Data {
        guard !subscriptions.isEmpty else { throw OPMLTransferError.noFeeds }
        let outlines = subscriptions.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            .map { subscription in
                "    <outline type=\"rss\" text=\"\(escape(subscription.title))\" title=\"\(escape(subscription.title))\" xmlUrl=\"\(escape(subscription.feedURL))\" />"
            }
            .joined(separator: "\n")
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>Poddy podcast subscriptions</title></head>
          <body>
        \(outlines)
          </body>
        </opml>
        """
        guard let data = xml.data(using: .utf8) else { throw OPMLTransferError.exportFailed }
        return data
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
