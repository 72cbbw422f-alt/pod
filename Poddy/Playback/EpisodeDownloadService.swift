import Foundation
import Network

final class ActiveEpisodeRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var activeEpisodeID: String?

    func set(_ episodeID: String?) {
        lock.lock()
        defer { lock.unlock() }
        activeEpisodeID = episodeID
    }

    func contains(_ episodeID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeEpisodeID == episodeID
    }
}

final class EpisodeDownloadGate: @unchecked Sendable {
    private let lock = NSLock()
    private var inFlightEpisodeIDs: Set<String> = []

    func begin(_ episodeID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return inFlightEpisodeIDs.insert(episodeID).inserted
    }

    func finish(_ episodeID: String) {
        lock.lock()
        defer { lock.unlock() }
        inFlightEpisodeIDs.remove(episodeID)
    }
}

enum EpisodeDownloadService {
    private static let downloadGate = EpisodeDownloadGate()
    private static let playbackRegistry = ActiveEpisodeRegistry()

    /// Tracks the selected player item, including while paused. A process-local
    /// registry avoids deleting a file that AVPlayer may still need to read.
    static func setActivePlaybackEpisode(_ episodeID: String?) {
        playbackRegistry.set(episodeID)
    }

    static func isActivePlaybackEpisode(_ episodeID: String) -> Bool {
        playbackRegistry.contains(episodeID)
    }

    /// Acquire a per-episode lock before starting a transfer. Callers hold it
    /// through the SwiftData commit so another entry point cannot start a second
    /// transfer in the gap between the file move and metadata persistence.
    static func beginDownload(for episodeID: String) -> Bool {
        downloadGate.begin(episodeID)
    }

    /// Release the per-episode lock after the file and its metadata are settled.
    static func finishDownload(for episodeID: String) {
        downloadGate.finish(episodeID)
    }

    /// A persisted download path is valid only when it points to a non-empty
    /// regular file. Directories and zero-byte placeholders must be recoverable.
    static func hasUsableLocalFile(at path: String) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let type = attributes[.type] as? FileAttributeType,
              type == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.int64Value else {
            return false
        }
        return size > 0
    }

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

        var request = URLRequest(url: remoteURL)
        request.timeoutInterval = 60
        request.setValue("Poddy/1.3 (iOS; podcast app)", forHTTPHeaderField: "User-Agent")
        request.setValue("audio/*, application/octet-stream;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        let (temporaryURL, response) = try await session.download(for: request)
        defer {
            // URLSession's temporary download is only valid for a short time.
            // Remove it on every exit path unless it has already been moved.
            try? FileManager.default.removeItem(at: temporaryURL)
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
        guard fileSize > 0 else {
            throw URLError(.zeroByteResource)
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
        // Mark each audio file as excluded as well as its parent directory.
        // This keeps offline media out of backups even if a file is later moved
        // or the directory's resource flag is not inherited by the filesystem.
        var fileValues = URLResourceValues()
        fileValues.isExcludedFromBackup = true
        var mutableDestination = destination
        try? mutableDestination.setResourceValues(fileValues)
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
        guard !isActivePlaybackEpisode(episode.stableID) else { return }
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
