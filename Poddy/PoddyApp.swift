import SwiftUI
import SwiftData
import BackgroundTasks

@main
struct PoddyApp: App {
    private let modelContainer: ModelContainer

    init() {
        let schema = Schema([
            PodcastSubscription.self,
            StoredEpisode.self,
            QueuedEpisode.self,
            PodcastPlaylist.self,
            PlaylistEpisode.self
        ])

        do {
            // Pin Poddy's store to this app's private sandbox. Do not use
            // SwiftData's automatic group-container selection: signing may
            // add an App Group entitlement shared with another app.
            let fileManager = FileManager.default
            let applicationSupport = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let poddyDirectory = applicationSupport.appendingPathComponent("Poddy", isDirectory: true)
            try fileManager.createDirectory(
                at: poddyDirectory,
                withIntermediateDirectories: true
            )

            // Run staging cleanup once at launch, before any new downloads can
            // start. This prevents cleanup from racing an active transfer.
            EpisodeDownloadService.cleanStaleTemporaryDownloads()
            let storeURL = poddyDirectory.appendingPathComponent("PoddyStore.store")

            // Apply a user-requested restore before SwiftData opens the store.
            // If validation or replacement fails, keep launching with the intact
            // existing store and expose the failure through backup diagnostics.
            _ = PodcastStoreBackup.performPendingRestore(storeURL: storeURL)

            let configuration = ModelConfiguration(
                "PoddyPrivateStore",
                schema: schema,
                url: storeURL,
                allowsSave: true,
                cloudKitDatabase: .none
            )
            modelContainer = try ModelContainer(
                for: schema,
                configurations: [configuration]
            )
        } catch {
            fatalError("Could not create Poddy's private data store: \(error)")
        }

        BackgroundFeedRefresh.register(modelContainer: modelContainer)

        // Keep a rolling, integrity-checked snapshot of the exact private store.
        // Never select or clean up shared App Group databases.
        if let storeURL = modelContainer.configurations.first?.url {
            Task.detached(priority: .utility) {
                _ = try? PodcastStoreBackup.createSnapshot(storeURL: storeURL)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PoddyTheme.canvas.ignoresSafeArea())
                .preferredColorScheme(.light)
        }
        .modelContainer(modelContainer)
    }
}


/// Schedules opportunistic RSS refreshes while Poddy is not in the foreground.
/// iOS decides the actual execution time; this is not a guaranteed timer.
enum BackgroundFeedRefresh {
    static let taskIdentifier = "se.poddy.app.refresh"
    private static let minimumNextRefresh: TimeInterval = 60 * 60

    static func register(modelContainer: ModelContainer) {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refreshTask, modelContainer: modelContainer)
        }
        scheduleNextRefresh()
    }

    static func scheduleNextRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: minimumNextRefresh)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // iOS may reject a request temporarily; the next app launch retries.
        }
    }

    private static func handle(_ task: BGAppRefreshTask, modelContainer: ModelContainer) {
        scheduleNextRefresh()
        let refreshOperation = Task { @MainActor in
            let context = ModelContext(modelContainer)
            let subscriptions = ((try? context.fetch(FetchDescriptor<PodcastSubscription>())) ?? [])
                .sorted { $0.addedAt < $1.addedAt }
            guard !subscriptions.isEmpty else { return false }

            // A background refresh has a limited execution window. Trying to
            // refresh every subscription in one wake can run until iOS expires
            // the task, especially when one RSS host is slow. Process a bounded
            // rotating batch so every subscription gets a turn across launches.
            let batchSize = min(8, subscriptions.count)
            let cursorKey = "poddy.backgroundRefresh.nextSubscriptionIndex"
            let savedCursor = UserDefaults.standard.integer(forKey: cursorKey)
            let startIndex = ((savedCursor % subscriptions.count) + subscriptions.count) % subscriptions.count
            let feedURLs = (0..<batchSize).map { offset in
                subscriptions[(startIndex + offset) % subscriptions.count].feedURL
            }

            var hadSuccessfulRefresh = false
            let maximumConcurrentRefreshes = 3

            await withTaskGroup(of: Bool.self) { group in
                var nextIndex = 0
                for _ in 0..<min(maximumConcurrentRefreshes, feedURLs.count) {
                    let feedURL = feedURLs[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        guard !Task.isCancelled else { return false }
                        do {
                            try await PodcastLibraryService.addOrRefresh(from: feedURL, in: context)
                            return true
                        } catch {
                            // One unavailable feed must not block the rest.
                            return false
                        }
                    }
                }

                for await succeeded in group {
                    hadSuccessfulRefresh = hadSuccessfulRefresh || succeeded
                    guard !Task.isCancelled, nextIndex < feedURLs.count else { continue }
                    let feedURL = feedURLs[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        guard !Task.isCancelled else { return false }
                        do {
                            try await PodcastLibraryService.addOrRefresh(from: feedURL, in: context)
                            return true
                        } catch {
                            return false
                        }
                    }
                }
            }

            // Advance only after the entire batch has had a chance to finish.
            // If iOS expires the task mid-batch, keep the old cursor so the
            // unfinished feeds are retried on the next background execution.
            if !Task.isCancelled {
                UserDefaults.standard.set(
                    (startIndex + batchSize) % subscriptions.count,
                    forKey: cursorKey
                )
            }
            return hadSuccessfulRefresh
        }

        task.expirationHandler = {
            refreshOperation.cancel()
        }

        Task {
            let success = await refreshOperation.value
            task.setTaskCompleted(success: success)
        }
    }
}
