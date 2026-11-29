import SwiftUI

struct ContentView: View {
    @State private var episodes = SampleEpisodes.all
    @State private var selectedEpisode: Episode?
    @State private var isPlaying = false
    @State private var selectedTab = 0
    @State private var showingPlayer = false

    private var inboxEpisodes: [Episode] {
        episodes.filter { !$0.isPlayed }
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            InboxView(
                episodes: inboxEpisodes,
                onPlay: play,
                onMarkPlayed: markPlayed,
                onRemove: removeFromInbox,
                onSave: toggleSaved
            )
            .tabItem { Label("Inkorg", systemImage: "tray") }
            .tag(0)

            LibraryView()
                .tabItem { Label("Podcasts", systemImage: "square.grid.2x2") }
                .tag(1)

            DiscoverView()
                .tabItem { Label("Upptäck", systemImage: "safari") }
                .tag(2)

            SettingsView()
                .tabItem { Label("Inställningar", systemImage: "slider.horizontal.3") }
                .tag(3)
        }
        .tint(PoddyTheme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selectedEpisode {
                MiniPlayerView(
                    episode: selectedEpisode,
                    isPlaying: isPlaying,
                    onToggle: { isPlaying.toggle() },
                    onOpen: { showingPlayer = true }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                .background(.regularMaterial)
            }
        }
        .sheet(isPresented: $showingPlayer) {
            if let selectedEpisode {
                NowPlayingView(episode: selectedEpisode, isPlaying: $isPlaying)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private func play(_ episode: Episode) {
        selectedEpisode = episode
        isPlaying = true
    }

    private func markPlayed(_ episode: Episode) {
        update(episode) { $0.isPlayed = true }
        if selectedEpisode?.id == episode.id { isPlaying = false }
    }

    private func removeFromInbox(_ episode: Episode) {
        // Removing from the inbox is intentionally separate from deleting a subscription or download.
        update(episode) { $0.isPlayed = true }
    }

    private func toggleSaved(_ episode: Episode) {
        update(episode) { $0.isSaved.toggle() }
    }

    private func update(_ episode: Episode, change: (inout Episode) -> Void) {
        guard let index = episodes.firstIndex(where: { $0.id == episode.id }) else { return }
        change(&episodes[index])
    }
}

private struct LibraryView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Ditt bibliotek", systemImage: "square.grid.2x2", description: Text("Dina podcastprenumerationer samlas här."))
                .navigationTitle("Podcasts")
        }
    }
}

private struct DiscoverView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Upptäck poddar", systemImage: "safari", description: Text("Här kommer sök och podcastupptäckter."))
                .navigationTitle("Upptäck")
        }
    }
}

private struct SettingsView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("Uppspelning") {
                    Label("Voice Boost", systemImage: "waveform")
                    Label("Smart Speed", systemImage: "forward.end")
                    Label("Uppspelningshastighet", systemImage: "speedometer")
                }
                Section("Bibliotek") {
                    Label("Nedladdningar", systemImage: "arrow.down.circle")
                    Label("Importera OPML", systemImage: "square.and.arrow.down")
                }
            }
            .navigationTitle("Inställningar")
        }
    }
}

#Preview {
    ContentView()
}
