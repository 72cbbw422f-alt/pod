import Foundation
import SwiftData

/// Fetches OPML feeds with bounded concurrency, then commits the prepared
/// library updates together. Network failures are isolated per feed; no
/// SwiftData models are mutated until the fetch phase has finished.
@MainActor
enum OPMLImportService {
    struct ResultSummary {
        let imported: Int
        let failedTitles: [String]
    }

    static func importSubscriptions(
        _ entries: [OPMLSubscription],
        into context: ModelContext,
        concurrencyLimit: Int = 4
    ) async throws -> ResultSummary {
        guard !entries.isEmpty else { throw OPMLTransferError.noFeeds }

        var parsedFeeds: [ParsedPodcastFeed] = []
        parsedFeeds.reserveCapacity(entries.count)
        var failures: [String] = []
        let batchSize = max(1, min(concurrencyLimit, 4))

        for start in stride(from: 0, to: entries.count, by: batchSize) {
            try Task.checkCancellation()
            let end = min(start + batchSize, entries.count)
            let batch = Array(entries[start..<end])

            let results = try await withThrowingTaskGroup(of: (String, ParsedPodcastFeed?).self) { group in
                for entry in batch {
                    group.addTask {
                        try Task.checkCancellation()
                        do {
                            let feed = try await PodcastLibraryService.preview(
                                from: entry.feedURL.absoluteString
                            )
                            try Task.checkCancellation()
                            return (entry.title, feed)
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            return (entry.title, nil)
                        }
                    }
                }

                var completed: [(String, ParsedPodcastFeed?)] = []
                for try await result in group {
                    completed.append(result)
                }
                return completed
            }

            for (title, feed) in results {
                if let feed {
                    parsedFeeds.append(feed)
                } else {
                    failures.append(title)
                }
            }
        }

        try Task.checkCancellation()
        guard !parsedFeeds.isEmpty else {
            return ResultSummary(imported: 0, failedTitles: failures)
        }

        // saveBatch applies the prepared feeds and performs one durable save.
        // If persistence fails, it rolls back the import rather than leaving
        // a half-imported set of subscriptions.
        try await PodcastLibraryService.saveBatch(parsedFeeds, in: context)
        return ResultSummary(imported: parsedFeeds.count, failedTitles: failures)
    }
}
