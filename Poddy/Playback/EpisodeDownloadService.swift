import Foundation

enum EpisodeDownloadService {
    static func download(from remoteURL: URL) async throws -> URL {
        let (temporaryURL, response) = try await URLSession.shared.download(from: remoteURL)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        let fileManager = FileManager.default
        let supportDirectory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let downloadsDirectory = supportDirectory.appendingPathComponent("PoddyDownloads", isDirectory: true)
        try fileManager.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)

        let ext = remoteURL.pathExtension.isEmpty ? "audio" : remoteURL.pathExtension
        let destination = downloadsDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: temporaryURL, to: destination)
        return destination
    }

    /// Removes the local audio file and clears its persisted download metadata.
    /// The episode itself remains in the library and listening history.
    static func removeDownload(for episode: StoredEpisode) {
        if let path = episode.downloadedAudioPath {
            let fileURL = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: path) {
                do {
                    try FileManager.default.removeItem(at: fileURL)
                } catch {
                    // Keep the path so the UI can still report the file as downloaded
                    // and the user can retry cleanup later.
                    return
                }
            }
        }
        episode.downloadedAudioPath = nil
        episode.downloadedAt = nil
    }
}
