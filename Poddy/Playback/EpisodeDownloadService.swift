import Foundation
import Network

enum EpisodeDownloadService {
    private enum DownloadPolicyError: LocalizedError {
        case wifiRequired

        var errorDescription: String? {
            "Nedladdning via mobildata är avstängd. Anslut till Wi-Fi eller ändra inställningen i Poddy."
        }
    }

    static func download(from remoteURL: URL) async throws -> URL {
        let allowsCellular = UserDefaults.standard.bool(forKey: "poddy.downloadsOverCellular")
        if !allowsCellular {
            let path = await currentNetworkPath()
            guard path.status == .satisfied, path.usesInterfaceType(.wifi) else {
                throw DownloadPolicyError.wifiRequired
            }
        }

        guard let scheme = remoteURL.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw URLError(.unsupportedURL)
        }

        let configuration = URLSessionConfiguration.ephemeral
        // Enforce the preference for the whole transfer, not only at its start.
        // If Wi-Fi drops mid-download, URLSession must not silently fall back to cellular.
        configuration.allowsCellularAccess = allowsCellular
        // A slow podcast host should not time out a large episode after one minute,
        // but a stalled request should still be bounded.
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 7 * 24 * 60 * 60
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let (temporaryURL, response) = try await session.download(from: remoteURL)
        defer {
            // URLSession's temporary download is only valid for a short time.
            // Remove it on every exit path unless it has already been moved.
            try? FileManager.default.removeItem(at: temporaryURL)
        }

        guard let finalURL = response.url,
              isSafeDownloadRedirect(from: remoteURL, to: finalURL) else {
            throw URLError(.badURL)
        }
        if let http = response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        if let mimeType = response.mimeType?.lowercased(),
           isClearlyNotAudio(mimeType) {
            throw URLError(.cannotDecodeContentData)
        }

        let fileManager = FileManager.default
        let attributes = try fileManager.attributesOfItem(atPath: temporaryURL.path)
        let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        // Prevent a broken or hostile media URL from filling the device storage.
        let maximumEpisodeBytes: Int64 = 2 * 1_024 * 1_024 * 1_024
        guard fileSize > 0, fileSize <= maximumEpisodeBytes else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        if response.expectedContentLength >= 0,
           response.expectedContentLength != fileSize {
            throw URLError(.cannotDecodeContentData)
        }

        let supportDirectory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let downloadsDirectory = supportDirectory.appendingPathComponent("PoddyDownloads", isDirectory: true)
        try fileManager.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        // Offline audio can be large and is reproducible from the podcast feed.
        // Keep it out of device backups to avoid inflating iCloud/iTunes backups.
        var directoryValues = URLResourceValues()
        directoryValues.isExcludedFromBackup = true
        var mutableDirectoryURL = downloadsDirectory
        try mutableDirectoryURL.setResourceValues(directoryValues)

        let fileExtension = preferredExtension(for: remoteURL, response: response)
        let destination = downloadsDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension)

        try fileManager.moveItem(at: temporaryURL, to: destination)
        return destination
    }


    private static func currentNetworkPath() async -> NWPath {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                monitor.pathUpdateHandler = nil
                monitor.cancel()
                continuation.resume(returning: path)
            }
            monitor.start(queue: DispatchQueue.global(qos: .utility))
        }
    }

    private static func isSafeDownloadRedirect(from sourceURL: URL, to destinationURL: URL) -> Bool {
        guard let components = URLComponents(url: destinationURL, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else {
            return false
        }
        // Do not allow secure media URLs to downgrade to an unencrypted connection.
        if sourceURL.scheme?.lowercased() == "https", scheme != "https" {
            return false
        }
        return true
    }

    private static func isClearlyNotAudio(_ mimeType: String) -> Bool {
        // Podcast hosts sometimes use application/octet-stream or omit the MIME
        // type entirely, so reject only types that unambiguously aren't audio.
        mimeType.hasPrefix("text/") ||
        mimeType.hasPrefix("image/") ||
        mimeType.hasPrefix("video/") ||
        mimeType == "application/json" ||
        mimeType == "application/xml" ||
        mimeType == "application/pdf"
    }

    private static func preferredExtension(for url: URL, response: URLResponse) -> String {
        let pathExtension = url.pathExtension.lowercased()
        let knownAudioExtensions: Set<String> = [
            "mp3", "m4a", "m4b", "aac", "ogg", "opus", "wav", "flac", "aiff"
        ]
        if knownAudioExtensions.contains(pathExtension) {
            return pathExtension
        }

        switch response.mimeType?.lowercased() {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "audio/x-m4a", "audio/m4a": return "m4a"
        case "audio/aac": return "aac"
        case "audio/ogg", "application/ogg": return "ogg"
        case "audio/opus": return "opus"
        case "audio/wav", "audio/x-wav": return "wav"
        case "audio/flac": return "flac"
        default: return "audio"
        }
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
                    // Preserve metadata if cleanup failed so the caller can retry.
                    return
                }
            }
        }
        episode.downloadedAudioPath = nil
        episode.downloadedAt = nil
    }
}
