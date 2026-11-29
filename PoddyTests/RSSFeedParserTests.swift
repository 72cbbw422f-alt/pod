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
    }

    func testRejectsFeedWithoutTitle() {
        let feedURL = URL(string: "https://example.com/empty.xml")!
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"><channel><description>No title</description></channel></rss>
        """

        XCTAssertThrowsError(try RSSFeedParser(feedURL: feedURL).parse(data: Data(xml.utf8)))
    }
}
