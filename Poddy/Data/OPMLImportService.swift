import Foundation
import SwiftData

/// Fetches OPML feeds with bounded concurrency, reports progress, then commits
/// all successfully prepared feeds together. No SwiftData models are mutated
/// until the fetch phase has finished.
@MainActor
enum OPMLImportService {
    struct ResultSummary {
        let imported: Int
        let failedTitles: [String]
    }

    /// Progress is reported on the main actor after each feed finishes.
    /// The callback receives completed feeds, total feeds, and successful previews.
    static func importSubscriptions(
        _ entries: [OPMLSubscription],
        into context: ModelContext,
        concurrencyLimit: Int = 3,
        onProgress: ((completed: Int, total: Int, successful: Int) -> Void)? = nil
    ) async throws -> ResultSummary {
        guard !entries.isEmpty else { throw OPMLTransferError.noFeeds }

        let workerCount = max(1, min(concurrencyLimit, 4))
        var completedCount = 0
        var successfulCount = 0
        var results = await withTaskGroup(of: (Int, String, ParsedPodcastFeed?).self) { group in
            var nextIndex = 0
            let initialCount = min(workerCount, entries.count)

            for _ in 0..<initialCount {
                let index = nextIndex
                nextIndex += 1
                let entry = entries[index]
                group.addTask {
                    let feed = await preview(entry)
                    return (index, entry.title, feed)
                }
            }

            var completed: [(Int, String, ParsedPodcastFeed?)] = []
            while let result = await group.next() {
                completed.append(result)
                completedCount += 1
                if result.2 != nil { successfulCount += 1 }
                onProgress?((completed: completedCount, total: entries.count, successful: successfulCount))
                if nextIndex < entries.count {
                    let index = nextIndex
                    nextIndex += 1
                    let entry = entries[index]
                    group.addTask {
                        let feed = await preview(entry)
                        return (index, entry.title, feed)
                    }
                }
            }
            return completed.sorted { $0.0 < $1.0 }
        }

        // Cancellation must be checked before any durable changes are made.
        try Task.checkCancellation()

        var parsedFeeds: [ParsedPodcastFeed] = []
        parsedFeeds.reserveCapacity(results.count)
        var failures: [String] = []
        for (_, title, feed) in results {
            if let feed {
                parsedFeeds.append(feed)
            } else {
                failures.append(title)
            }
        }

        try Task.checkCancellation()
        guard !parsedFeeds.isEmpty else {
            return ResultSummary(imported: 0, failedTitles: failures)
        }

        // saveBatch performs one durable save and rolls back on persistence failure.
        try await PodcastLibraryService.saveBatch(parsedFeeds, in: context)
        return ResultSummary(imported: parsedFeeds.count, failedTitles: failures)
    }

    /// Retry only transient network/server failures once. Cancellation is never retried.
    private static func preview(_ entry: OPMLSubscription) async -> ParsedPodcastFeed? {
        for attempt in 0..<2 {
            do {
                try Task.checkCancellation()
                let feed = try await PodcastLibraryService.preview(
                    from: entry.feedURL.absoluteString
                )
                try Task.checkCancellation()
                return feed
            } catch is CancellationError {
                return nil
            } catch {
                guard attempt == 0, isRetryableImportError(error) else { return nil }
                do {
                    try await Task.sleep(nanoseconds: 600_000_000)
                } catch {
                    return nil
                }
            }
        }
        return nil
    }

    private static func isRetryableImportError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .badServerResponse, .cannotFindHost,
             .cannotConnectToHost, .networkConnectionLost,
             .notConnectedToInternet, .dnsLookupFailed, .dataNotAllowed,
             .internationalRoamingOff, .resourceUnavailable:
            return true
        default:
            return false
        }
    }
}
