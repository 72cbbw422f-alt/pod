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

        let defaults = UserDefaults.standard
        let startedAtKey = "poddy.backgroundRefresh.lastStartedAt"
        let finishedAtKey = "poddy.backgroundRefresh.lastFinishedAt"
        let attemptedKey = "poddy.backgroundRefresh.lastAttemptedCount"
        let succeededKey = "poddy.backgroundRefresh.lastSucceededCount"
        let failedFeedsKey = "poddy.backgroundRefresh.lastFailedFeeds"
        let expiredKey = "poddy.backgroundRefresh.lastExpired"

        defaults.set(Date(), forKey: startedAtKey)
        defaults.set(false, forKey: expiredKey)

        let refreshOperation = Task { @MainActor in
            let context = ModelContext(modelContainer)
            let subscriptions: [PodcastSubscription]
            do {
                subscriptions = try context.fetch(FetchDescriptor<PodcastSubscription>())
                    .sorted { $0.addedAt < $1.addedAt }
            } catch {
                defaults.set(["Kunde inte läsa biblioteket: \(error.localizedDescription)"], forKey: failedFeedsKey)
                defaults.set(Date(), forKey: finishedAtKey)
                return false
            }

            guard !subscriptions.isEmpty else {
                defaults.set(0, forKey: attemptedKey)
                defaults.set(0, forKey: succeededKey)
                defaults.set([String](), forKey: failedFeedsKey)
                defaults.set(Date(), forKey: finishedAtKey)
                return true
            }

            // ModelContext must not be shared by concurrent task-group children.
            // Refresh sequentially to prevent SwiftData reads, mutations and saves
            // from racing each other while iOS grants a limited background window.
            let batchSize = min(8, subscriptions.count)
            let cursorKey = "poddy.backgroundRefresh.nextSubscriptionIndex"
            let savedCursor = defaults.integer(forKey: cursorKey)
            let startIndex = ((savedCursor % subscriptions.count) + subscriptions.count) % subscriptions.count
            let selected = (0..<batchSize).map { offset in
                subscriptions[(startIndex + offset) % subscriptions.count]
            }

            var succeededCount = 0
            var failedFeeds: [String] = []
            var attemptedCount = 0

            for subscription in selected {
                guard !Task.isCancelled else { break }
                attemptedCount += 1
                do {
                    try await PodcastLibraryService.addOrRefresh(from: subscription.feedURL, in: context)
                    succeededCount += 1
                } catch {
                    failedFeeds.append("\(subscription.title): \(error.localizedDescription)")
                }
            }

            defaults.set(attemptedCount, forKey: attemptedKey)
            defaults.set(succeededCount, forKey: succeededKey)
            defaults.set(failedFeeds, forKey: failedFeedsKey)

            // Advance only past feeds that were actually attempted. If iOS
            // expires the task, the next run resumes at the first unattempted feed.
            if !Task.isCancelled, attemptedCount > 0 {
                defaults.set(
                    (startIndex + attemptedCount) % subscriptions.count,
                    forKey: cursorKey
                )
            }
            defaults.set(Date(), forKey: finishedAtKey)
            return succeededCount > 0
        }

        task.expirationHandler = {
            defaults.set(true, forKey: expiredKey)
            refreshOperation.cancel()
        }

        Task {
            let success = await refreshOperation.value
            task.setTaskCompleted(success: success)
        }
    }
}
