import XCTest
@testable import Poddy

final class PodcastChaptersTests: XCTestCase {
    func testDecodesNumericAndStringStartValuesAndSortsChapters() throws {
        let json = """
        {"chapters":[
          {"startTime":30.5,"title":"Slut"},
          {"startTime":"5","title":"Början"},
          {"start":"12.25","title":"Mitten"}
        ]}
        """
        let chapters = try PodcastChapter.decode(data: Data(json.utf8))
        XCTAssertEqual(chapters.map(\.title), ["Början", "Mitten", "Slut"])
        XCTAssertEqual(chapters.map(\.start), [5, 12.25, 30.5])
    }

    func testFiltersInvalidTimesAndBlankTitles() throws {
        let json = """
        {"chapters":[
          {"startTime":-1,"title":"Negativ"},
          {"startTime":"NaN","title":"Ogiltig"},
          {"startTime":4,"title":"   "},
          {"startTime":8,"title":"Giltig"}
        ]}
        """
        let chapters = try PodcastChapter.decode(data: Data(json.utf8))
        XCTAssertEqual(chapters.map(\.title), ["Giltig"])
    }

    func testMalformedChapterDocumentThrows() {
        let json = #"{"items":[]}"#
        XCTAssertThrowsError(try PodcastChapter.decode(data: Data(json.utf8)))
    }
}
