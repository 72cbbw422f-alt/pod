import SwiftUI

struct ContentView: View {
    @State private var selectedEpisode: Episode?
    @State private var selectedTab = 0
    @State private var showingPlayer = false
    @StateObject private var playback = AudioPlaybackController()

    var body: some View {
        TabView(selection: $selectedTab) {
            InboxView(onPlay: play)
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
                    playback: playback,
                    onOpen: { showingPlayer = true }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                .background(.regularMaterial)
            }
        }
        .sheet(isPresented: $showingPlayer) {
            if let selectedEpisode {
                NowPlayingView(episode: selectedEpisode, playback: playback)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private func play(_ episode: Episode) {
        selectedEpisode = episode
        guard let url = episode.audioURL else { return }
        playback.load(url: url, title: episode.title, artist: episode.podcast)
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
