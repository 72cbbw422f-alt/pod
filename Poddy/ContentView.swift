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
            LibraryView()
                .tabItem { Label("Podcasts", systemImage: "square.grid.2x2") }
                .tag(3)
            DiscoverView()
                .tabItem { Label("Upptäck", systemImage: "safari") }
                .tag(4)
            SettingsView()
                .tabItem { Label("Inställningar", systemImage: "slider.horizontal.3") }
                .tag(5)
        }
        .tint(PoddyTheme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selectedEpisode {
                MiniPlayerView(episode: selectedEpisode, playback: playback, onOpen: { showingPlayer = true })
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
                    .background(.regularMaterial)
            }
        }
        .fullScreenCover(isPresented: $showingPlayer) {
            if let selectedEpisode {
                NowPlayingView(episode: selectedEpisode, playback: playback)
            }
        }
        .onChange(of: playback.currentTime) { _, time in persistPlaybackPosition(time, force: false) }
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
        let descriptor = FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\\QueuedEpisode.position, order: .forward)])
        while let next = (try? modelContext.fetch(descriptor))?.first {
            let episodeID = next.episodeID
            modelContext.delete(next)
            try? modelContext.save()
            let episodeDescriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == episodeID })
            guard let stored = try? modelContext.fetch(episodeDescriptor).first else { continue }
            let episode = makeEpisode(stored)
            guard episode.audioURL != nil else { continue }
            play(episode)
            return
        }
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        Episode(
            persistentID: stored.stableID, podcast: stored.podcastTitle, title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0, artworkSymbol: "waveform", artworkTint: "orange",
            audioURL: localAudioURL(for: stored) ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed, isSaved: stored.isSaved, isInInbox: stored.isInInbox,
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
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Hitta något\nnytt att lyssna på.")
                            .font(PoddyTheme.titleFont(32))
                            .foregroundStyle(PoddyTheme.ink)
                        Text("Nya röster, nya perspektiv och gamla favoriter.")
                            .font(.subheadline)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(.top, 14)

                    VStack(alignment: .leading, spacing: 16) {
                        ZStack(alignment: .topTrailing) {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(PoddyTheme.accent)
                            Circle()
                                .fill(.white.opacity(0.13))
                                .frame(width: 170, height: 170)
                                .offset(x: 35, y: -48)
                            Image(systemName: "headphones")
                                .font(.system(size: 66, weight: .light))
                                .foregroundStyle(.white)
                                .rotationEffect(.degrees(-12))
                                .padding(24)
                        }
                        .frame(height: 154)
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Ditt nästa favoritavsnitt börjar här")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(PoddyTheme.ink)
                            Text("Poddkatalog och sök är nästa steg. Under tiden kan du lägga till en podd via dess RSS-adress i fliken Podcasts.")
                                .font(.subheadline)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                    .poddyCard()

                    HStack(spacing: 12) {
                        Image(systemName: "sparkles")
                            .font(.title2)
                            .foregroundStyle(PoddyTheme.accent)
                            .frame(width: 44, height: 44)
                            .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 13))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Upptäck är under uppbyggnad")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PoddyTheme.ink)
                            Text("Vi bygger en riktig sökbar poddkatalog – inte en lista med påhittade tips.")
                                .font(.caption)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                    }
                    .padding(14)
                    .poddyCard()
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct SettingsView: View {
    var body: some View {
        NavigationStack {
            List {
                Section {
                    settingsRow("Uppspelningshastighet", detail: "Ändras direkt i spelaren", symbol: "speedometer")
                    settingsRow("Voice Boost", detail: "För tydligare tal", symbol: "waveform")
                    settingsRow("Smart Speed", detail: "Kommer senare", symbol: "forward.end", isComingSoon: true)
                } header: {
                    sectionHeader("UPPSPELNING")
                }

                Section {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        settingsRow("Nedladdningar", detail: "Hantera avsnitt offline", symbol: "arrow.down.circle")
                    }
                    settingsRow("Importera OPML", detail: "Kommer senare", symbol: "square.and.arrow.down", isComingSoon: true)
                } header: {
                    sectionHeader("BIBLIOTEK")
                }

                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "headphones")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(PoddyTheme.accent)
                            .frame(width: 42, height: 42)
                            .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 13))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Poddy").font(.headline).foregroundStyle(PoddyTheme.ink)
                            Text("En bättre plats för dina poddar").font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Spacer()
                        Text("0.1.0").font(.caption.monospaced()).foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(.vertical, 5)
                } header: {
                    sectionHeader("OM PODDY")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .navigationTitle("Inställningar")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title).font(.caption.weight(.bold)).tracking(1.1).foregroundStyle(PoddyTheme.secondaryInk)
    }

    private func settingsRow(_ title: String, detail: String, symbol: String, isComingSoon: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(PoddyTheme.accent)
                .frame(width: 34, height: 34)
                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(PoddyTheme.ink)
                Text(detail).font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
            }
            Spacer()
            if isComingSoon {
                Text("SNART").font(.system(size: 9, weight: .bold)).tracking(0.7)
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .padding(.horizontal, 7).padding(.vertical, 5)
                    .background(PoddyTheme.subtleSurface, in: Capsule())
            }
        }
        .padding(.vertical, 3)
        .opacity(isComingSoon ? 0.72 : 1)
    }
}

#Preview {
    ContentView()
}
