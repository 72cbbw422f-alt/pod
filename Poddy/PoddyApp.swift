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
        let configuration = ModelConfiguration(schema: schema)
        do {
            modelContainer = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("Could not create Poddy's data store: \(error)")
        }

        BackgroundFeedRefresh.register(modelContainer: modelContainer)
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
    private static let minimumFeedRefreshInterval: TimeInterval = 60 * 60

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
            let subscriptions = (try? context.fetch(FetchDescriptor<PodcastSubscription>())) ?? []
            let now = Date()
            let dueSubscriptions = subscriptions.filter { subscription in
                guard let lastRefresh = subscription.lastRefreshedAt else { return true }
                return now.timeIntervalSince(lastRefresh) >= minimumFeedRefreshInterval
            }
            guard !dueSubscriptions.isEmpty else { return true }

            var hadSuccessfulRefresh = false
            for subscription in dueSubscriptions {
                if Task.isCancelled { break }
                do {
                    try await PodcastLibraryService.addOrRefresh(
                        from: subscription.feedURL,
                        in: context,
                        allowNotificationAuthorization: false
                    )
                    hadSuccessfulRefresh = true
                } catch {
                    // A broken or offline feed must not block other subscriptions.
                    continue
                }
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
