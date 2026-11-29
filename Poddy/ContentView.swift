import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var selectedEpisode: Episode?
    @State private var selectedTab = 0
    @State private var showingPlayer = false
    @State private var lastSavedPosition: TimeInterval = 0
    @StateObject private var playback = AudioPlaybackController()

    var body: some View {
        TabView(selection: $selectedTab) {
            InboxView(onPlay: play)
                .tabItem { Label("Inkorg", systemImage: "tray") }
                .tag(0)

            QueueView(onPlay: play)
                .tabItem { Label("Spelkö", systemImage: "text.line.first.and.arrowtriangle.forward") }
                .tag(1)

            SavedEpisodesView(onPlay: play)
                .tabItem { Label("Sparat", systemImage: "bookmark") }
                .tag(2)

            PlayedEpisodesView(onPlay: play)
                .tabItem { Label("Historik", systemImage: "clock.arrow.circlepath") }
                .tag(3)

            LibraryView()
                .tabItem { Label("Podcasts", systemImage: "square.grid.2x2") }
                .tag(4)

            DiscoverView()
                .tabItem { Label("Upptäck", systemImage: "safari") }
                .tag(5)

            SettingsView()
                .tabItem { Label("Inställningar", systemImage: "slider.horizontal.3") }
                .tag(6)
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
        .onChange(of: playback.currentTime) { _, time in
            persistPlaybackPosition(time, force: false)
        }
        .onChange(of: playback.isPlaying) { _, isPlaying in
            if !isPlaying { persistPlaybackPosition(playback.currentTime, force: true) }
        }
        .onChange(of: playback.playbackFinishedCount) { _, _ in
            persistPlaybackPosition(playback.currentTime, force: true)
            markCurrentEpisodePlayed()
            playNextQueuedEpisode()
        }
    }

    private func play(_ episode: Episode) {
        guard let url = episode.audioURL else { return }
        selectedEpisode = episode
        removeFromQueue(episode)
        let startAt = storedEpisode(for: episode)?.playbackPosition ?? 0
        lastSavedPosition = startAt
        playback.load(url: url, title: episode.title, artist: episode.podcast, startAt: startAt)
    }

    private func removeFromQueue(_ episode: Episode) {
        guard let persistentID = episode.persistentID else { return }
        let descriptor = FetchDescriptor<QueuedEpisode>(predicate: #Predicate { $0.episodeID == persistentID })
        if let queued = try? modelContext.fetch(descriptor).first {
            modelContext.delete(queued)
            try? modelContext.save()
        }
    }

    private func markCurrentEpisodePlayed() {
        guard let episode = selectedEpisode, let stored = storedEpisode(for: episode) else { return }
        stored.isPlayed = true
        stored.isInInbox = false
        stored.playbackPosition = 0
        try? modelContext.save()
    }

    private func playNextQueuedEpisode() {
        let descriptor = FetchDescriptor<QueuedEpisode>(
            sortBy: [SortDescriptor(\QueuedEpisode.position, order: .forward)]
        )
        while let next = (try? modelContext.fetch(descriptor))?.first {
            let episodeID = next.episodeID
            modelContext.delete(next)
            try? modelContext.save()

            let episodeDescriptor = FetchDescriptor<StoredEpisode>(
                predicate: #Predicate { $0.stableID == episodeID }
            )
            guard let stored = try? modelContext.fetch(episodeDescriptor).first else { continue }
            let episode = makeEpisode(stored)
            guard episode.audioURL != nil else { continue }
            play(episode)
            return
        }
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        Episode(
            persistentID: stored.stableID,
            podcast: stored.podcastTitle,
            title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0,
            artworkSymbol: "waveform",
            artworkTint: "orange",
            audioURL: localAudioURL(for: stored) ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed,
            isSaved: stored.isSaved,
            isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }

    private func storedEpisode(for episode: Episode) -> StoredEpisode? {
        guard let persistentID = episode.persistentID else { return nil }
        let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == persistentID })
        return try? modelContext.fetch(descriptor).first
    }

    private func persistPlaybackPosition(_ time: TimeInterval, force: Bool) {
        guard force || abs(time - lastSavedPosition) >= 5 else { return }
        guard let episode = selectedEpisode, let stored = storedEpisode(for: episode) else { return }
        stored.playbackPosition = max(0, time)
        lastSavedPosition = time
        try? modelContext.save()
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
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        Label("Nedladdningar", systemImage: "arrow.down.circle")
                    }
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
