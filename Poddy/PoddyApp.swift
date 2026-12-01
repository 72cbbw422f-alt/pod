import SwiftUI
import SwiftData

@main
struct PoddyApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PoddyTheme.canvas.ignoresSafeArea())
                .preferredColorScheme(.light)
        }
        .modelContainer(for: [PodcastSubscription.self, StoredEpisode.self, QueuedEpisode.self, PodcastPlaylist.self, PlaylistEpisode.self])
    }
}
