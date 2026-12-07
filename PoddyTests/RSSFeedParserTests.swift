import XCTest
@testable import Poddy

final class RSSFeedParserTests: XCTestCase {
    func testParsesRSSFeedAndRelativeAudioAndChapterURLs() throws {
        let feedURL = URL(string: "https://example.com/podcast/feed.xml")!
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0">
          <channel>
            <title>Testpodden</title>
            <description>En testbeskrivning</description>
            <item>
              <title>Första avsnittet</title>
              <description>Avsnittsbeskrivning</description>
              <guid>episode-1</guid>
              <enclosure url="../audio/episode-1.mp3" type="audio/mpeg" />
              <podcast:chapters url="../chapters/episode-1.json" type="application/json" />
              <itunes:duration xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">01:02:03</itunes:duration>
            </item>
          </channel>
        </rss>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))

        XCTAssertEqual(feed.title, "Testpodden")
        XCTAssertEqual(feed.summary, "En testbeskrivning")
        XCTAssertEqual(feed.episodes.count, 1)
        XCTAssertEqual(feed.episodes[0].title, "Första avsnittet")
        XCTAssertEqual(feed.episodes[0].summary, "Avsnittsbeskrivning")
        XCTAssertEqual(feed.episodes[0].id, "episode-1")
        XCTAssertEqual(feed.episodes[0].audioURL?.absoluteString, "https://example.com/audio/episode-1.mp3")
        XCTAssertEqual(feed.episodes[0].chapterURL?.absoluteString, "https://example.com/chapters/episode-1.json")
        XCTAssertEqual(feed.episodes[0].duration, 3_723)
    }

    func testParsesAtomAudioEnclosureAndUpdatedDate() throws {
        let feedURL = URL(string: "https://example.com/atom.xml")!
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Atomradio</title>
          <subtitle>Atombeskrivning</subtitle>
          <entry>
            <title>Atomavsnitt</title>
            <id>tag:example.com,2026:episode-2</id>
            <updated>2026-11-29T08:30:00Z</updated>
            <link rel="enclosure" type="audio/mpeg" href="/audio/atom.mp3" />
          </entry>
        </feed>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))

        XCTAssertEqual(feed.title, "Atomradio")
        XCTAssertEqual(feed.summary, "Atombeskrivning")
        XCTAssertEqual(feed.episodes.count, 1)
        XCTAssertEqual(feed.episodes[0].id, "tag:example.com,2026:episode-2")
        XCTAssertEqual(feed.episodes[0].audioURL?.absoluteString, "https://example.com/audio/atom.mp3")
        XCTAssertNotNil(feed.episodes[0].publishedAt)
        XCTAssertFalse(feed.episodes[0].hasExplicitPublicationDate)
    }

    func testParsesISO8601DateWithFractionalSeconds() throws {
        let feedURL = URL(string: "https://example.com/fractional-date.xml")!
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Datumspodden</title>
          <entry>
            <title>Avsnitt med millisekunder</title>
            <id>fractional-date</id>
            <published>2026-11-29T08:30:15.250Z</published>
          </entry>
        </feed>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))

        XCTAssertEqual(
            feed.episodes.first?.publishedAt,
            ISO8601DateFormatter().date(from: "2026-11-29T08:30:15Z")?.addingTimeInterval(0.25)
        )
    }

    func testParsesCommonRSSDateVariantsAndAtomPublicationDatePrecedence() throws {
        let feedURL = URL(string: "https://example.com/date-variants.xml")!
        let xml = """
        <rss><channel><title>Datumspodden</title>
          <item><title>RFC 1123</title><guid>rfc1123</guid><pubDate>Sun, 06 Nov 1994 08:49:37 GMT</pubDate></item>
          <item><title>RFC short day</title><guid>short-day</guid><pubDate>6 Nov 1994 08:49:37 GMT</pubDate></item>
          <item><title>ISO offset</title><guid>iso-offset</guid><pubDate>2026-11-29T09:30:15+01:00</pubDate></item>
        </channel></rss>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))

        let expectedRFCDate = ISO8601DateFormatter().date(from: "1994-11-06T08:49:37Z")
        let expectedOffsetDate = ISO8601DateFormatter().date(from: "2026-11-29T08:30:15Z")
        XCTAssertEqual(feed.episodes.first { $0.id == "rfc1123" }?.publishedAt, expectedRFCDate)
        XCTAssertEqual(feed.episodes.first { $0.id == "short-day" }?.publishedAt, expectedRFCDate)
        XCTAssertEqual(feed.episodes.first { $0.id == "iso-offset" }?.publishedAt, expectedOffsetDate)
    }

    func testAtomPublishedDateTakesPrecedenceOverUpdatedDate() throws {
        let feedURL = URL(string: "https://example.com/atom-date-precedence.xml")!
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Atomdatum</title>
          <entry>
            <title>Äldre avsnitt som uppdaterats</title>
            <id>old-but-updated</id>
            <updated>2026-12-06T10:00:00Z</updated>
            <published>2025-03-04T08:00:00Z</published>
          </entry>
        </feed>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))

        XCTAssertEqual(
            feed.episodes.first?.publishedAt,
            ISO8601DateFormatter().date(from: "2025-03-04T08:00:00Z")
        )
    }

    func testDuplicateEpisodeIdentifiersAreImportedOnlyOnce() throws {
        let feedURL = URL(string: "https://example.com/duplicate.xml")!
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0">
          <channel>
            <title>Dubbelpodden</title>
            <item><title>Första versionen</title><guid>same-id</guid><enclosure url="https://example.com/one.mp3" /></item>
            <item><title>Duplicerad version</title><guid>same-id</guid><enclosure url="https://example.com/two.mp3" /></item>
            <item><title>Annat avsnitt</title><guid>other-id</guid><enclosure url="https://example.com/three.mp3" /></item>
          </channel>
        </rss>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))

        XCTAssertEqual(feed.episodes.count, 2)
        XCTAssertEqual(feed.episodes.map(\.id), ["same-id", "other-id"])
        XCTAssertEqual(feed.episodes.first?.title, "Första versionen")
    }

    func testParserCanBeReusedWithoutKeepingPreviousFeedEpisodes() throws {
        let parser = RSSFeedParser(feedURL: URL(string: "https://example.com/reused.xml")!)
        let first = """
        <rss><channel><title>Första</title><item><title>Avsnitt 1</title><guid>one</guid></item></channel></rss>
        """
        let second = """
        <rss><channel><title>Andra</title><item><title>Avsnitt 2</title><guid>two</guid></item></channel></rss>
        """

        let firstFeed = try parser.parse(data: Data(first.utf8))
        let secondFeed = try parser.parse(data: Data(second.utf8))

        XCTAssertEqual(firstFeed.episodes.map(\.id), ["one"])
        XCTAssertEqual(secondFeed.title, "Andra")
        XCTAssertEqual(secondFeed.episodes.map(\.id), ["two"])
    }


    func testRejectsInvalidAndNegativeDurations() throws {
        let feedURL = URL(string: "https://example.com/duration.xml")!
        let xml = """
        <rss><channel><title>Varaktighetstest</title>
          <item><title>Negativ</title><guid>negative</guid><itunes:duration xmlns:itunes="urn:itunes">-30</itunes:duration></item>
          <item><title>Ogiltig</title><guid>invalid</guid><itunes:duration xmlns:itunes="urn:itunes">abc:30</itunes:duration></item>
          <item><title>Ogiltiga sekunder</title><guid>seconds</guid><itunes:duration xmlns:itunes="urn:itunes">2:75</itunes:duration></item>
          <item><title>Giltig</title><guid>valid</guid><itunes:duration xmlns:itunes="urn:itunes">01:02:03</itunes:duration></item>
        </channel></rss>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))
        XCTAssertNil(feed.episodes.first { $0.id == "negative" }?.duration)
        XCTAssertNil(feed.episodes.first { $0.id == "invalid" }?.duration)
        XCTAssertNil(feed.episodes.first { $0.id == "seconds" }?.duration)
        XCTAssertEqual(feed.episodes.first { $0.id == "valid" }?.duration, 3_723)
    }


    func testDecodesDecimalAndHexadecimalHTMLEntitiesInDescriptions() {
        let cleaned = RSSFeedParser.cleanHTML(
            "Copyright &#169; &#x1F3A7; &amp; &#8211; &#x2014;"
        )

        XCTAssertEqual(cleaned, "Copyright © 🎧 & – —")
    }

    func testLeavesInvalidNumericHTMLEntitiesReadable() {
        let cleaned = RSSFeedParser.cleanHTML("Invalid &#xZZZZ; and &#99999999;")
        XCTAssertEqual(cleaned, "Invalid &#xZZZZ; and &#99999999;")
    }

    func testRejectsFeedWithoutTitle() {
        let feedURL = URL(string: "https://example.com/empty.xml")!
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"><channel><description>No title</description></channel></rss>
        """

        XCTAssertThrowsError(try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8)))
    }
    func testRejectsFeedExceedingMaximumEpisodeCount() {
        let feedURL = URL(string: "https://example.com/large.xml")!
        var itemElements: [String] = []
        itemElements.reserveCapacity(RSSFeedParser.maximumEpisodeCount + 1)
        for index in 0...RSSFeedParser.maximumEpisodeCount {
            let episodeNumber = String(index)
            let item = "<item><title>Avsnitt " + episodeNumber
                + "</title><guid>episode-" + episodeNumber + "</guid></item>"
            itemElements.append(item)
        }
        let xml = "<rss><channel><title>Stor podd</title>"
            + itemElements.joined()
            + "</channel></rss>"

        XCTAssertThrowsError(
            try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))
        ) { error in
            XCTAssertEqual(error as? RSSFeedError, .tooManyEpisodes)
        }
    }
    func testPreservesNestedMarkupTextInRSSDescription() throws {
        let feedURL = URL(string: "https://example.com/acast-style.xml")!
        let xml = """
        <rss version="2.0">
          <channel>
            <title>Testpodden</title>
            <item>
              <title>Avsnitt med formaterad beskrivning</title>
              <guid>nested-description</guid>
              <description><![CDATA[
                <p>Första stycket med <strong>viktig text</strong>.</p>
                <p>Andra stycket med <a href="https://example.com">en länk</a>.</p>
              ]]></description>
            </item>
          </channel>
        </rss>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))

        XCTAssertEqual(feed.episodes.count, 1)
        XCTAssertEqual(
            feed.episodes[0].summary,
            "Första stycket med viktig text . Andra stycket med en länk ."
        )
    }

}
