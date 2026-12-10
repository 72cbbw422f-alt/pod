import XCTest
@testable import Poddy

final class AutomaticDownloadFailureStoreTests: XCTestCase {
    func testRecordAndClearFailure() {
        let stableID = "test-automatic-download-\(UUID().uuidString)"
        defer { AutomaticDownloadFailureStore.clear(for: stableID) }

        let error = NSError(
            domain: "AutomaticDownloadFailureStoreTests",
            code: 7,
            userInfo: [NSLocalizedDescriptionKey: "Testfel vid nedladdning"]
        )

        AutomaticDownloadFailureStore.record(error, for: stableID)
        XCTAssertEqual(
            AutomaticDownloadFailureStore.failures()[stableID],
            "Testfel vid nedladdning"
        )

        AutomaticDownloadFailureStore.clear(for: stableID)
        XCTAssertNil(AutomaticDownloadFailureStore.failures()[stableID])
    }

    func testClearingUnknownFailureIsSafe() {
        let stableID = "test-missing-automatic-download-\(UUID().uuidString)"
        XCTAssertNoThrow(AutomaticDownloadFailureStore.clear(for: stableID))
        XCTAssertNil(AutomaticDownloadFailureStore.failures()[stableID])
    }
}
