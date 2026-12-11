import XCTest
@testable import Poddy

final class PoddyLanguageTests: XCTestCase {
    func testSwedishPreferenceUsesSwedishLocale() {
        let locale = PoddyLanguage.locale(for: PoddyLanguage.swedish)
        XCTAssertEqual(locale.identifier, "sv-SE")
    }

    func testEnglishPreferenceUsesEnglishLocale() {
        let locale = PoddyLanguage.locale(for: PoddyLanguage.english)
        XCTAssertEqual(locale.identifier, "en-US")
    }

    func testSystemPreferenceUsesAutoupdatingCurrentLocale() {
        let locale = PoddyLanguage.locale(for: PoddyLanguage.system)
        XCTAssertEqual(locale.identifier, Locale.autoupdatingCurrent.identifier)
    }

    func testUnknownPreferenceFallsBackToSystemLocale() {
        let locale = PoddyLanguage.locale(for: "unknown")
        XCTAssertEqual(locale.identifier, Locale.autoupdatingCurrent.identifier)
    }
}
