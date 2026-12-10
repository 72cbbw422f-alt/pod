import SwiftUI
import SwiftData
import BackgroundTasks
import UserNotifications

@main
struct PoddyApp: App {
    private let modelContainer: ModelContainer
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // iOS suppresses normal notification banners while the app is in the
        // foreground unless the app explicitly opts in to presentation.
        UNUserNotificationCenter.current().delegate = PoddyNotificationDelegate.shared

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
            let storeURL = poddyDirectory.appendingPathComponent("PoddyStore.store")

            // A queued restore must run before SwiftData opens the private store.
            // Failure leaves the existing database in place and is recorded for diagnostics.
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
        BackgroundEpisodeDownloads.register(modelContainer: modelContainer)

        // Keep a rolling, integrity-checked snapshot of Poddy's private store.
        // This never selects an App Group or another app's database.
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
        .onChange(of: scenePhase) { _, phase in
            // Refresh scheduling is opportunistic; submit again when the
            // app actually enters the background to give iOS a fresh request.
            if phase == .background {
                BackgroundFeedRefresh.scheduleNextRefresh()
            }
        }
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
            let subscriptions: [PodcastSubscription]
            do {
                subscriptions = try context.fetch(FetchDescriptor<PodcastSubscription>())
            } catch {
                // A failed library read is not an empty library. Report failure
                // so iOS can retry the background refresh on a later opportunity.
                return false
            }
            let now = Date()
            let refreshInterval: TimeInterval = 30 * 60
            // Foreground refresh already runs when the app opens. Avoid fetching
            // the same feeds again immediately in the background, and process the
            // stalest subscriptions first so a short iOS execution window is fair.
            // Snapshot scalar feed URLs before the first suspension point.
            // SwiftData model instances should not be carried through the
            // asynchronous network loop; each refresh re-fetches its own model
            // state from the context using the stable feed URL.
            let feedURLsToRefresh = subscriptions
                .filter { subscription in
                    guard let lastRefresh = subscription.lastRefreshedAt else { return true }
                    return now.timeIntervalSince(lastRefresh) >= refreshInterval
                }
                .sorted {
                    ($0.lastRefreshedAt ?? .distantPast) < ($1.lastRefreshedAt ?? .distantPast)
                }
                .map(\.feedURL)
            var hadSuccessfulRefresh = feedURLsToRefresh.isEmpty

            for feedURL in feedURLsToRefresh {
                if Task.isCancelled { break }
                do {
                    _ = try await PodcastLibraryService.addOrRefresh(
                        from: feedURL,
                        in: context,
                        performAutomaticDownloads: true
                    )
                    hadSuccessfulRefresh = true
                } catch {
                    // Expiration/cancellation should stop the batch immediately;
                    // ordinary feed failures must not block other subscriptions.
                    if Task.isCancelled { break }
                    continue
                }
            }
            return !Task.isCancelled && hadSuccessfulRefresh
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


/// Presents episode alerts even while Poddy is open. Without willPresent,
/// iOS delivers the notification to the app but shows no banner or sound.
final class PoddyNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PoddyNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }
}


/// Gives pending offline-audio downloads a processing task separate from the
/// short RSS refresh window. iOS still chooses when this task runs.
enum BackgroundEpisodeDownloads {
    static let taskIdentifier = "se.poddy.app.downloads"

    static func register(modelContainer: ModelContainer) {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier,
            using: nil
        ) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(processingTask, modelContainer: modelContainer)
        }
        scheduleNextProcessing()
    }

    static func scheduleNextProcessing() {
        let request = BGProcessingTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Retry on next launch/background transition if iOS rejects it.
        }
    }

    private static func handle(_ task: BGProcessingTask, modelContainer: ModelContainer) {
        scheduleNextProcessing()
        let operation = Task { @MainActor in
            let context = ModelContext(modelContainer)
            let subscriptions: [PodcastSubscription]
            do {
                subscriptions = try context.fetch(FetchDescriptor<PodcastSubscription>())
            } catch {
                return false
            }

            let now = Date()
            let refreshInterval: TimeInterval = 30 * 60
            // BGAppRefreshTask and BGProcessingTask can both be granted around
            // the same time. Do not fetch every feed twice: process only feeds
            // that have actually become stale, oldest first. The longer
            // processing window can then finish automatic audio downloads.
            let feedURLsToProcess = subscriptions
                .filter { subscription in
                    guard let lastRefresh = subscription.lastRefreshedAt else { return true }
                    return now.timeIntervalSince(lastRefresh) >= refreshInterval
                }
                .sorted {
                    ($0.lastRefreshedAt ?? .distantPast) < ($1.lastRefreshedAt ?? .distantPast)
                }
                .map(\.feedURL)

            var hadSuccessfulWork = feedURLsToProcess.isEmpty
            for feedURL in feedURLsToProcess {
                guard !Task.isCancelled else { break }
                do {
                    _ = try await PodcastLibraryService.addOrRefresh(
                        from: feedURL,
                        in: context,
                        performAutomaticDownloads: true
                    )
                    hadSuccessfulWork = true
                } catch {
                    if Task.isCancelled { break }
                    continue
                }
            }
            return !Task.isCancelled && hadSuccessfulWork
        }

        task.expirationHandler = { operation.cancel() }
        Task {
            let success = await operation.value
            task.setTaskCompleted(success: success)
        }
    }
}
