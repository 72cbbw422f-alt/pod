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
        cleanStaleTemporaryDownloads()
        let allowsCellular = UserDefaults.standard.bool(forKey: "poddy.downloadsOverCellular")
        if !allowsCellular {
            let path = await currentNetworkPath()
            guard path.status == .satisfied, path.usesInterfaceType(.wifi) else {
                throw DownloadPolicyError.wifiRequired
            }
        }

        guard let components = URLComponents(url: remoteURL, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else {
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

        // Stream directly to a temporary file and enforce the byte cap while
        // receiving data. URLSession.download(from:) writes the entire response
        // before returning, which is too late to protect device storage.
        let maximumEpisodeBytes: Int64 = 2 * 1_024 * 1_024 * 1_024
        let (bytes, response) = try await session.bytes(for: remoteURL)
        guard let finalURL = response.url,
              isSafeDownloadRedirect(from: remoteURL, to: finalURL) else {
            throw URLError(.badURL)
        }
        if let http = response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        if let mimeType = response.mimeType?.lowercased(), isClearlyNotAudio(mimeType) {
            throw URLError(.cannotDecodeContentData)
        }
        if response.expectedContentLength > maximumEpisodeBytes {
            throw URLError(.dataLengthExceedsMaximum)
        }

        let fileManager = FileManager.default
        let temporaryURL = fileManager.temporaryDirectory
            .appendingPathComponent("poddy-download-\\(UUID().uuidString).tmp")
        guard fileManager.createFile(atPath: temporaryURL.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? fileManager.removeItem(at: temporaryURL) }

        let output = try FileHandle(forWritingTo: temporaryURL)
        var outputIsOpen = true
        defer {
            if outputIsOpen { try? output.close() }
        }
        var buffer = Data()
        buffer.reserveCapacity(64 * 1_024)
        var receivedBytes: Int64 = 0
        for try await byte in bytes {
            try Task.checkCancellation()
            receivedBytes += 1
            guard receivedBytes <= maximumEpisodeBytes else {
                throw URLError(.dataLengthExceedsMaximum)
            }
            buffer.append(byte)
            if buffer.count >= 64 * 1_024 {
                try output.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        if !buffer.isEmpty { try output.write(contentsOf: buffer) }
        guard isValidDownloadPayloadSize(
            actual: receivedBytes,
            expected: response.expectedContentLength,
            maximum: maximumEpisodeBytes
        ) else {
            if receivedBytes == 0 { throw URLError(.zeroByteResource) }
            if receivedBytes > maximumEpisodeBytes { throw URLError(.dataLengthExceedsMaximum) }
            throw URLError(.cannotDecodeContentData)
        }
        // Close before moving the file into the persistent offline directory.
        try output.close()
        outputIsOpen = false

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


    /// Removes only abandoned Poddy download staging files. The age threshold
    /// avoids touching another download that may still be in progress.
    static func cleanStaleTemporaryDownloads(
        in directory: URL = FileManager.default.temporaryDirectory,
        olderThan cutoff: Date = Date().addingTimeInterval(-24 * 60 * 60)
    ) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for file in files where file.lastPathComponent.hasPrefix("poddy-download-") && file.pathExtension == "tmp" {
            guard let modifiedAt = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modifiedAt < cutoff else { continue }
            try? FileManager.default.removeItem(at: file)
        }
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

    static func isSafeDownloadRedirect(from sourceURL: URL, to destinationURL: URL) -> Bool {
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

    static func isValidDownloadPayloadSize(actual: Int64, expected: Int64, maximum: Int64) -> Bool {
        guard actual > 0, actual <= maximum else { return false }
        return expected < 0 || expected == actual
    }

    static func isClearlyNotAudio(_ mimeType: String) -> Bool {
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
