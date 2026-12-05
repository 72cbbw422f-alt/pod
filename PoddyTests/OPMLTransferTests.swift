import XCTest
@testable import Poddy

final class OPMLTransferTests: XCTestCase {
    func testParsesNestedOvercastStyleOPMLAndDeduplicatesFeeds() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>Overcast</title></head>
          <body>
            <outline text="Nyheter">
              <outline text="P1" title="P1" type="rss" xmlUrl="https://example.com/p1.xml" />
            </outline>
            <outline text="P1 duplicate" type="rss" xmlUrl="https://example.com/p1.xml" />
            <outline text="P1 host case duplicate" type="rss" xmlUrl="HTTPS://EXAMPLE.COM/p1.xml" />
            <outline text="Teknik" type="rss" xmlUrl="https://example.com/tech.xml" />
            <outline text="Case-sensitive feed" type="rss" xmlUrl="https://example.com/Feed.xml" />
            <outline text="Different case-sensitive feed" type="rss" xmlUrl="https://example.com/feed.xml" />
          </body>
        </opml>
        """

        let subscriptions = try OPMLParser.parse(data: Data(xml.utf8))
        XCTAssertEqual(subscriptions.count, 4)
        XCTAssertEqual(Set(subscriptions.map(\.feedURL.absoluteString)), [
            "https://example.com/p1.xml",
            "https://example.com/tech.xml",
            "https://example.com/Feed.xml",
            "https://example.com/feed.xml"
        ])
    }

    func testRejectsOPMLWithoutPodcastFeeds() {
        let xml = """
        <opml version="2.0"><head/><body><outline text="Folder"/></body></opml>
        """
        XCTAssertThrowsError(try OPMLParser.parse(data: Data(xml.utf8)))
    }

    func testRejectsInvalidFeedSchemes() {
        let xml = """
        <opml version="2.0"><head/><body>
          <outline text="Unsafe" type="rss" xmlUrl="file:///private/feed.xml"/>
        </body></opml>
        """
        XCTAssertThrowsError(try OPMLParser.parse(data: Data(xml.utf8)))
    }

    func testDoesNotResolveExternalEntitiesFromOPML() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE opml [
          <!ENTITY externalFeed SYSTEM "file:///etc/passwd">
        ]>
        <opml version="2.0">
          <head/>
          <body>
            <outline text="External" type="rss" xmlUrl="&externalFeed;"/>
          </body>
        </opml>
        """

        // If the parser attempts to resolve the external entity, its contents
        // could be interpreted as a feed URL. The document must yield no feeds.
        XCTAssertThrowsError(try OPMLParser.parse(data: Data(xml.utf8)))
    }

    func testExporterEscapesTitlesAndFeedURLsForRoundTrip() throws {
        let title = #"Podd & "Kultur" <special>"#
        let feedURL = "https://example.com/feed.xml?category=arts&region=se"
        let subscription = PodcastSubscription(feedURL: feedURL, title: title)

        let data = try OPMLExporter.data(from: [subscription])
        let imported = try OPMLParser.parse(data: data)

        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(imported.first?.title, title)
        XCTAssertEqual(imported.first?.feedURL.absoluteString, feedURL)
    }

    func testExporterRejectsEmptySubscriptionList() {
        XCTAssertThrowsError(try OPMLExporter.data(from: []))
    }
}
