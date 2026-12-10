import Foundation

/// Stores lightweight automatic-download diagnostics outside the SwiftData schema.
/// This avoids changing the user's persistent episode model just to expose retryable failures.
enum AutomaticDownloadFailureStore {
    private static let key = "poddy.automaticDownloadFailures"

    static func failures() -> [String: String] {
        guard let rawValue = UserDefaults.standard.string(forKey: key),
              let data = rawValue.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    static func record(_ error: Error, for stableID: String) {
        var current = failures()
        current[stableID] = error.localizedDescription
        persist(current)
    }

    static func clear(for stableID: String) {
        var current = failures()
        guard current.removeValue(forKey: stableID) != nil else { return }
        persist(current)
    }

    private static func persist(_ failures: [String: String]) {
        guard let data = try? JSONEncoder().encode(failures),
              let rawValue = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(rawValue, forKey: key)
    }
}
