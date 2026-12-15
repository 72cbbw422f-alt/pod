import XCTest
@testable import Poddy

final class PodcastDirectoryTests: XCTestCase {
    func testDecodesApplePodcastsSearchResult() throws {
        let json = """
        {
          "resultCount": 1,
          "results": [
            {
              "collectionId": 123456,
              "collectionName": "Teknikpodden",
              "artistName": "Exempelredaktionen",
              "feedUrl": "https://example.com/feed.xml",
              "artworkUrl600": "https://example.com/artwork.jpg",
              "primaryGenreName": "Technology"
            }
          ]
        }
        """

        let response = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: Data(json.utf8))
        let result = try XCTUnwrap(response.results.first)

        XCTAssertEqual(response.results.count, 1)
        XCTAssertEqual(result.id, 123456)
        XCTAssertEqual(result.title, "Teknikpodden")
        XCTAssertEqual(result.artist, "Exempelredaktionen")
        XCTAssertEqual(result.feedURL, "https://example.com/feed.xml")
        XCTAssertEqual(result.artworkURL?.absoluteString, "https://example.com/artwork.jpg")
        XCTAssertEqual(result.genre, "Technology")
    }

    func testOptionalDirectoryFieldsMayBeMissing() throws {
        let json = """
        {
          "results": [
            {
              "collectionId": 7,
              "collectionName": "En podd",
              "artistName": "En skapare"
            }
          ]
        }
        """

        let response = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: Data(json.utf8))
        let result = try XCTUnwrap(response.results.first)

        XCTAssertNil(result.feedURL)
        XCTAssertNil(result.artworkURL)
        XCTAssertNil(result.genre)
    }

    func testMalformedRequiredFieldsFailDecoding() {
        let json = """
        {
          "results": [
            {
              "collectionId": "not-an-integer",
              "collectionName": "Felaktig podd",
              "artistName": "Test"
            }
          ]
        }
        """

        XCTAssertThrowsError(
            try JSONDecoder().decode(PodcastDirectoryResponse.self, from: Data(json.utf8))
        )
    }

    func testEmptySearchResponseDecodesToEmptyResults() throws {
        let json = """
        {
          "resultCount": 0,
          "results": []
        }
        """

        let response = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: Data(json.utf8))
        XCTAssertTrue(response.results.isEmpty)
    }
}


final class ApplePodcastChartCacheTests: XCTestCase {
    func testChartCacheRoundTripsItems() throws {
        let suiteName = "ApplePodcastChartCacheTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let item = ApplePodcastChartItem(
            id: "podcast-1",
            name: "Teknikpodden",
            artistName: "Exempelredaktionen",
            artworkUrl100: URL(string: "https://example.com/artwork.jpg"),
            url: URL(string: "https://example.com/podcast/1"),
            feedURL: URL(string: "https://example.com/feed.xml"),
            language: "sv-se"
        )

        ApplePodcastChartCache.save([item], for: "top", to: defaults)
        let restored = ApplePodcastChartCache.load("top", from: defaults)

        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.id, item.id)
        XCTAssertEqual(restored.first?.name, item.name)
        XCTAssertEqual(restored.first?.artworkUrl100, item.artworkUrl100)
        XCTAssertEqual(restored.first?.feedURL, item.feedURL)
        XCTAssertEqual(restored.first?.language, item.language)
    }

    func testEmptyRefreshDoesNotOverwriteCachedChart() throws {
        let suiteName = "ApplePodcastChartCacheEmptyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let item = ApplePodcastChartItem(
            id: "podcast-2",
            name: "Historiepodden",
            artistName: "Historikerna",
            artworkUrl100: nil,
            url: nil
        )
        ApplePodcastChartCache.save([item], for: "new-releases", to: defaults)
        ApplePodcastChartCache.save([], for: "new-releases", to: defaults)

        XCTAssertEqual(ApplePodcastChartCache.load("new-releases", from: defaults).first?.id, item.id)
    }
    func testFreshChartCacheRemainsFreshUntilMaximumAgeExpires() throws {
        let suiteName = "ApplePodcastChartCacheFreshnessTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let savedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let item = ApplePodcastChartItem(
            id: "podcast-fresh",
            name: "Dagens podd",
            artistName: "Redaktionen",
            artworkUrl100: nil,
            url: nil
        )
        ApplePodcastChartCache.save([item], for: "top", at: savedAt, to: defaults)

        XCTAssertTrue(ApplePodcastChartCache.isFresh(
            "top",
            now: savedAt.addingTimeInterval(5 * 60 * 60),
            from: defaults
        ))
        XCTAssertFalse(ApplePodcastChartCache.isFresh(
            "top",
            now: savedAt.addingTimeInterval(6 * 60 * 60),
            from: defaults
        ))
    }

    func testChartWithoutTimestampIsNotConsideredFresh() throws {
        let suiteName = "ApplePodcastChartCacheMissingTimestampTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertFalse(ApplePodcastChartCache.isFresh("top", from: defaults))
    }

}
