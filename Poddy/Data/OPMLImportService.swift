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
        let workerCount = max(1, min(concurrencyLimit, 4))

        // Keep all feeds in one bounded work queue. Four concurrent requests are
        // deliberate: larger bursts caused publisher timeouts during real OPML
        // imports, while the queue still keeps slow feeds from blocking others.
        let results = await withTaskGroup(of: (Int, String, ParsedPodcastFeed?).self) { group in
            var nextIndex = 0
            let initialCount = min(workerCount, entries.count)

            for _ in 0..<initialCount {
                let index = nextIndex
                nextIndex += 1
                let entry = entries[index]
                group.addTask {
                    for attempt in 0..<2 {
                        do {
                            try Task.checkCancellation()
                            let feed = try await PodcastLibraryService.preview(
                                from: entry.feedURL.absoluteString
                            )
                            try Task.checkCancellation()
                            return (index, entry.title, feed)
                        } catch is CancellationError {
                            return (index, entry.title, nil)
                        } catch {
                            guard attempt == 0 else {
                                return (index, entry.title, nil)
                            }
                            // One short retry helps transient publisher/network
                            // failures without allowing a single feed to stall
                            // the rest of the import queue.
                            try? await Task.sleep(nanoseconds: 700_000_000)
                        }
                    }
                    return (index, entry.title, nil)
                }
            }

            var completed: [(Int, String, ParsedPodcastFeed?)] = []
            for await result in group {
                completed.append(result)
                if nextIndex < entries.count {
                    let index = nextIndex
                    nextIndex += 1
                    let entry = entries[index]
                    group.addTask {
                        for attempt in 0..<2 {
                            do {
                                try Task.checkCancellation()
                                let feed = try await PodcastLibraryService.preview(
                                    from: entry.feedURL.absoluteString
                                )
                                try Task.checkCancellation()
                                return (index, entry.title, feed)
                            } catch is CancellationError {
                                return (index, entry.title, nil)
                            } catch {
                                guard attempt == 0 else {
                                    return (index, entry.title, nil)
                                }
                                try? await Task.sleep(nanoseconds: 350_000_000)
                            }
                        }
                        return (index, entry.title, nil)
                    }
                }
            }
            return completed.sorted { $0.0 < $1.0 }
        }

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

        // saveBatch applies the prepared feeds and performs one durable save.
        // If persistence fails, it rolls back the import rather than leaving
        // a half-imported set of subscriptions.
        try await PodcastLibraryService.saveBatch(parsedFeeds, in: context)
        return ResultSummary(imported: parsedFeeds.count, failedTitles: failures)
    }
}
