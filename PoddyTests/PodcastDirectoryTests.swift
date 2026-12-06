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

    func testUsableFeedURLAcceptsOnlyHTTPAndHTTPSURLsWithoutCredentials() throws {
        let valid = PodcastDirectoryResult(id: 1, title: "Valid", artist: "Test", feedURL: "HTTPS://Example.com/feed.xml", artworkURL: nil, genre: nil)
        XCTAssertEqual(valid.usableFeedURL, "HTTPS://Example.com/feed.xml")

        let insecure = PodcastDirectoryResult(id: 2, title: "Insecure", artist: "Test", feedURL: "ftp://example.com/feed.xml", artworkURL: nil, genre: nil)
        XCTAssertNil(insecure.usableFeedURL)

        let missingHost = PodcastDirectoryResult(id: 3, title: "Invalid", artist: "Test", feedURL: "https:///feed.xml", artworkURL: nil, genre: nil)
        XCTAssertNil(missingHost.usableFeedURL)

        let credentials = PodcastDirectoryResult(id: 4, title: "Credentials", artist: "Test", feedURL: "https://user:pass@example.com/feed.xml", artworkURL: nil, genre: nil)
        XCTAssertNil(credentials.usableFeedURL)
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
