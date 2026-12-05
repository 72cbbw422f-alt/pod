import Foundation
import UniformTypeIdentifiers

struct OPMLSubscription: Equatable {
    let title: String
    let feedURL: URL
}

enum OPMLTransferError: LocalizedError {
    case invalidDocument
    case fileTooLarge
    case noFeeds
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .invalidDocument: return "Filen är inte en giltig OPML-fil."
        case .fileTooLarge: return "OPML-filen är för stor. Maximal storlek är 20 MB."
        case .noFeeds: return "Filen innehåller inga podcastflöden."
        case .exportFailed: return "Kunde inte skapa OPML-filen."
        }
    }
}

final class OPMLParser: NSObject, XMLParserDelegate {
    private var subscriptions: [OPMLSubscription] = []
    private var parseError: Error?

    static func parse(data: Data) throws -> [OPMLSubscription] {
        let parser = XMLParser(data: data)
        let delegate = OPMLParser()
        // OPML is user-supplied input. Never resolve external entities while
        // parsing it; subscriptions should come only from the document itself.
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.parseError == nil else {
            throw delegate.parseError ?? OPMLTransferError.invalidDocument
        }
        let unique = Dictionary(
            delegate.subscriptions.map { (normalizedFeedKey($0.feedURL), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let result = unique.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        guard !result.isEmpty else { throw OPMLTransferError.noFeeds }
        return result
    }

    /// URL schemes and host names are case-insensitive, but feed paths and
    /// query strings may be case-sensitive. Normalize only the authority.
    private static func normalizedFeedKey(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        return components.string ?? url.absoluteString
    }


    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String : String] = [:]) {
        guard elementName.lowercased() == "outline" else { return }
        guard let rawURL = attributeDict["xmlUrl"] ?? attributeDict["xmlurl"] ?? attributeDict["feedUrl"] ?? attributeDict["feedurl"],
              let url = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else { return }
        let title = attributeDict["title"] ?? attributeDict["text"] ?? url.host ?? "Podcast"
        subscriptions.append(OPMLSubscription(title: title, feedURL: url))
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
