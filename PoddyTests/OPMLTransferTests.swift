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

    func testRejectsOPMLDocumentLargerThanTenMegabytes() {
        let data = Data(repeating: 0x20, count: OPMLParser.maximumDocumentSize + 1)
        XCTAssertThrowsError(try OPMLParser.parse(data: data)) { error in
            XCTAssertEqual(error as? OPMLTransferError, .documentTooLarge)
        }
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
    func testCapsNumberOfImportedSubscriptions() throws {
        let outlines = (0...OPMLParser.maximumSubscriptionCount).map { index in
            #"<outline type="rss" text="Feed \#(index)" xmlUrl="https://example.com/feed-\#(index).xml" />"#
        }.joined(separator: "\n")
        let xml = "<opml version=\"2.0\"><body>\(outlines)</body></opml>"

        XCTAssertThrowsError(try OPMLParser.parse(data: Data(xml.utf8))) { error in
            XCTAssertEqual(error as? OPMLTransferError, .tooManySubscriptions)
        }
    }

    func testFallsBackToHostWhenOPMLTitleIsBlank() throws {
        let xml = """
        <opml version="2.0"><body>
          <outline type="rss" text="   " xmlUrl="https://example.com/feed.xml"/>
        </body></opml>
        """

        let subscriptions = try OPMLParser.parse(data: Data(xml.utf8))

        XCTAssertEqual(subscriptions.first?.title, "example.com")
    }

}
