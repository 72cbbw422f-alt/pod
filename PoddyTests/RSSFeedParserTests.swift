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

    func testParsesRSSITunesChannelArtworkURL() throws {
        let feedURL = URL(string: "https://example.com/podcast/feed.xml")!
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel>
            <title>Omslagspodden</title>
            <itunes:image href="../images/show-cover.jpg" />
            <item><title>Avsnitt 1</title><guid>cover-test-1</guid></item>
          </channel>
        </rss>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))
        XCTAssertEqual(feed.artworkURL?.absoluteString, "https://example.com/images/show-cover.jpg")
    }

    func testParsesAtomLogoAsPodcastArtworkURL() throws {
        let feedURL = URL(string: "https://example.com/atom/feed.xml")!
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Atomomslag</title>
          <logo>../images/atom-cover.png</logo>
          <entry><title>Avsnitt 1</title><id>atom-cover-1</id></entry>
        </feed>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))
        XCTAssertEqual(feed.artworkURL?.absoluteString, "https://example.com/images/atom-cover.png")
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

    func testCleansMarkupAndNormalizesWhitespaceInDescriptions() {
        let cleaned = RSSFeedParser.cleanHTML(
            "<p>  Ett <strong>nytt</strong> avsnitt </p><script>alert('x')</script><style>.x{}</style> med   extra\n radbrytningar."
        )

        XCTAssertEqual(cleaned, "Ett nytt avsnitt med extra radbrytningar.")
    }

    func testNamedEntityDecodingIsSinglePassAndCaseInsensitive() {
        let cleaned = RSSFeedParser.cleanHTML("&AMP; &Lt; &amp;lt; &hellip;")

        XCTAssertEqual(cleaned, "& < &lt; …")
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
    func testParsesRSSChannelLanguageMetadata() throws {
        let feedURL = URL(string: "https://example.com/swedish.xml")!
        let xml = """
        <rss version="2.0"><channel>
          <title>Svenska podden</title>
          <language>sv-SE</language>
          <item><title>Avsnitt</title><guid>language-1</guid></item>
        </channel></rss>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))
        XCTAssertEqual(feed.language, "sv-se")
    }

    func testParsesAtomRootLanguageAttribute() throws {
        let feedURL = URL(string: "https://example.com/atom-language.xml")!
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom" xml:lang="sv-SE">
          <title>Atom på svenska</title>
          <entry><title>Avsnitt</title><id>atom-language-1</id></entry>
        </feed>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))
        XCTAssertEqual(feed.language, "sv-se")
    }

    func testMissingRSSChannelLanguageRemainsUnknown() throws {
        let feedURL = URL(string: "https://example.com/unknown.xml")!
        let xml = """
        <rss version="2.0"><channel>
          <title>Okänd podd</title>
          <item><title>Avsnitt</title><guid>language-2</guid></item>
        </channel></rss>
        """
        let feed = try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8))
        XCTAssertNil(feed.language)
    }

}
