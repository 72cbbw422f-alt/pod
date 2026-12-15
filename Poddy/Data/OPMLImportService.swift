import Foundation
import SwiftData

/// Fetches OPML feeds with bounded concurrency, reports progress, then commits
/// all successfully prepared feeds together. No SwiftData models are mutated
/// until the fetch phase has finished.
@MainActor
enum OPMLImportService {
    struct Progress {
        let completed: Int
        let total: Int
        let successful: Int
    }

    struct ResultSummary {
        let imported: Int
        let failedTitles: [String]
        let failureDetails: [String]
    }

    /// Progress is reported on the main actor after each feed finishes.
    static func importSubscriptions(
        _ entries: [OPMLSubscription],
        into context: ModelContext,
        concurrencyLimit: Int = 3,
        onProgress: ((Progress) -> Void)? = nil,
        onWillSave: ((Int) -> Void)? = nil
    ) async throws -> ResultSummary {
        guard !entries.isEmpty else { throw OPMLTransferError.noFeeds }

        let workerCount = max(1, min(concurrencyLimit, 4))
        var completedCount = 0
        var successfulCount = 0
        let results = await withTaskGroup(of: (Int, String, ParsedPodcastFeed?, String?).self) { group in
            var nextIndex = 0
            let initialCount = min(workerCount, entries.count)

            for _ in 0..<initialCount {
                let index = nextIndex
                nextIndex += 1
                let entry = entries[index]
                group.addTask {
                    let result = await preview(entry)
                    return (index, entry.title, result.feed, result.error)
                }
            }

            var completed: [(Int, String, ParsedPodcastFeed?, String?)] = []
            while let result = await group.next() {
                completed.append(result)
                completedCount += 1
                if result.2 != nil { successfulCount += 1 }
                onProgress?(Progress(
                    completed: completedCount,
                    total: entries.count,
                    successful: successfulCount
                ))
                if nextIndex < entries.count {
                    let index = nextIndex
                    nextIndex += 1
                    let entry = entries[index]
                    group.addTask {
                        let result = await preview(entry)
                        return (index, entry.title, result.feed, result.error)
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
        var failureDetails: [String] = []
        for (_, title, feed, message) in results {
            if let feed {
                parsedFeeds.append(feed)
            } else {
                failures.append(title)
                failureDetails.append("\(title): \(message ?? "Okänt fel")")
            }
        }

        try Task.checkCancellation()
        guard !parsedFeeds.isEmpty else {
            return ResultSummary(imported: 0, failedTitles: failures, failureDetails: failureDetails)
        }

        onWillSave?(parsedFeeds.count)
        try Task.checkCancellation()
        // saveBatch performs one durable save and rolls back on persistence failure.
        try await PodcastLibraryService.saveBatch(parsedFeeds, in: context)
        return ResultSummary(
            imported: parsedFeeds.count,
            failedTitles: failures,
            failureDetails: failureDetails
        )
    }

    /// Retry only transient network/server failures once. Cancellation is never retried.
    private static func preview(_ entry: OPMLSubscription) async -> (feed: ParsedPodcastFeed?, error: String?) {
        for attempt in 0..<2 {
            do {
                try Task.checkCancellation()
                let feed = try await PodcastLibraryService.preview(
                    from: entry.feedURL.absoluteString
                )
                try Task.checkCancellation()
                return (feed, nil)
            } catch is CancellationError {
                return (nil, "Importen avbröts")
            } catch {
                guard attempt == 0, isRetryableImportError(error) else {
                    return (nil, error.localizedDescription)
                }
                do {
                    try await Task.sleep(nanoseconds: 600_000_000)
                } catch {
                    return (nil, "Importen avbröts")
                }
            }
        }
        return (nil, "Okänt fel")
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
