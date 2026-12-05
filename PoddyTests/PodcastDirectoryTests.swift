import XCTest
@testable import Poddy

final class PodcastDirectoryTests: XCTestCase {
    func testApplePodcastGenreIDsAndSearchTermsStayMapped() {
        let expected: [(PodcastGenre, Int, String)] = [
            (.arts, 1301, "arts culture podcast"),
            (.business, 1321, "business entrepreneurship podcast"),
            (.comedy, 1303, "comedy humor podcast"),
            (.health, 1512, "health fitness podcast"),
            (.history, 1487, "history podcast"),
            (.kidsAndFamily, 1305, "kids family podcast"),
            (.news, 1489, "news current affairs podcast"),
            (.science, 1533, "science podcast"),
            (.societyAndCulture, 1324, "society culture podcast"),
            (.sports, 1545, "sports podcast"),
            (.technology, 1318, "technology podcast"),
            (.trueCrime, 1488, "true crime podcast")
        ]

        XCTAssertEqual(PodcastGenre.allCases.count, expected.count)
        for (genre, expectedID, expectedTerm) in expected {
            XCTAssertEqual(genre.rawValue, expectedID)
            XCTAssertEqual(PodcastGenre(rawValue: expectedID), genre)
            XCTAssertEqual(genre.searchTerm, expectedTerm)
        }
    }

    func testUnknownApplePodcastGenreIDDoesNotResolveToAnotherCategory() {
        XCTAssertNil(PodcastGenre(rawValue: 9999))
    }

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
