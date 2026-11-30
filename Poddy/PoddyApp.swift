import SwiftUI
import SwiftData

@main
struct PoddyApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.light)
        }
        .modelContainer(for: [PodcastSubscription.self, StoredEpisode.self, QueuedEpisode.self, PodcastPlaylist.self, PlaylistEpisode.self])
    }
}
