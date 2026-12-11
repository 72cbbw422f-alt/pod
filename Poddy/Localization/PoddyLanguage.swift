import Foundation

/// Central locale policy for Poddy's in-app localization.
/// The preference is intentionally stored separately from playback and library settings.
enum PoddyLanguage {
    static let preferenceKey = "poddy.language"
    static let system = "system"
    static let swedish = "sv"
    static let english = "en"

    static func locale(for preference: String) -> Locale {
        switch preference {
        case swedish:
            return Locale(identifier: "sv-SE")
        case english:
            return Locale(identifier: "en-US")
        default:
            return .autoupdatingCurrent
        }
    }
}
