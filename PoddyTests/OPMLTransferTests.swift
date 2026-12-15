import XCTest
import SwiftData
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
            <outline text="Teknik" type="rss" xmlUrl="https://example.com/tech.xml" />
          </body>
        </opml>
        """

        let subscriptions = try OPMLParser.parse(data: Data(xml.utf8))
        XCTAssertEqual(subscriptions.count, 2)
        XCTAssertEqual(Set(subscriptions.map(\.feedURL.absoluteString)), [
            "https://example.com/p1.xml",
            "https://example.com/tech.xml"
        ])
    }

    func testDeduplicationPreservesCaseSensitiveFeedPathsAndNormalizesHostCase() throws {
        let xml = """
        <opml version="2.0"><head/><body>
          <outline text="Upper path" type="rss" xmlUrl="https://EXAMPLE.com/Feed.xml"/>
          <outline text="Duplicate host case" type="rss" xmlUrl="https://example.COM/Feed.xml"/>
          <outline text="Lower path" type="rss" xmlUrl="https://example.com/feed.xml"/>
        </body></opml>
        """

        let subscriptions = try OPMLParser.parse(data: Data(xml.utf8))
        XCTAssertEqual(subscriptions.count, 2)
        XCTAssertEqual(Set(subscriptions.map { $0.feedURL.path }), Set(["/Feed.xml", "/feed.xml"]))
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

    func testExporterRoundTripsEscapedTitlesAndFeedURLs() throws {
        let schema = Schema([PodcastSubscription.self])
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = ModelContext(container)
        let feedURL = "https://example.com/feed.xml?one=1&two=2"
        let title = "Podd & <nyheter> special"
        context.insert(PodcastSubscription(feedURL: feedURL, title: title))

        let exported = try OPMLExporter.data(from: context.fetch(FetchDescriptor<PodcastSubscription>()))
        let imported = try OPMLParser.parse(data: exported)

        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(imported.first?.title, title)
        XCTAssertEqual(imported.first?.feedURL.absoluteString, feedURL)
    }

    @MainActor
    func testOPMLImportRetriesTransientNetworkErrors() {
        XCTAssertTrue(OPMLImportService.isRetryableImportError(URLError(.timedOut)))
        XCTAssertTrue(OPMLImportService.isRetryableImportError(URLError(.networkConnectionLost)))
        XCTAssertTrue(OPMLImportService.isRetryableImportError(URLError(.cannotConnectToHost)))
    }

    @MainActor
    func testOPMLImportDoesNotRetryPermanentOrUnrelatedErrors() {
        XCTAssertFalse(OPMLImportService.isRetryableImportError(URLError(.cancelled)))
        XCTAssertFalse(OPMLImportService.isRetryableImportError(URLError(.badURL)))
        XCTAssertFalse(OPMLImportService.isRetryableImportError(URLError(.unsupportedURL)))
        XCTAssertFalse(OPMLImportService.isRetryableImportError(CocoaError(.fileReadNoSuchFile)))
    }
}
