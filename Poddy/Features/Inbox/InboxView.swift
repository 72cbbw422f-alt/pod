import SwiftUI
import SwiftData

struct InboxView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var downloadingEpisodeIDs: Set<String> = []
    @State private var downloadError: String?
    @State private var expandedEpisodeID: String?
    @State private var playlistEpisodeID: String?
    @Query(sort: \PodcastPlaylist.sortOrder) private var playlists: [PodcastPlaylist]

    @Query(
        filter: #Predicate<StoredEpisode> { $0.isInInbox && !$0.isPlayed },
        sort: \StoredEpisode.firstSeenAt,
        order: .reverse
    )
    private var episodes: [StoredEpisode]

    let onPlay: (Episode) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("DIN LYSSNINGSINKORG")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.35)
                            .foregroundStyle(PoddyTheme.accent)
                        HStack(alignment: .center) {
                            Text("Inkorg")
                                .font(PoddyTheme.titleFont(34))
                                .tracking(-1.1)
                                .foregroundStyle(PoddyTheme.ink)
                            Spacer()
                            Text("\(episodes.count)")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(PoddyTheme.accent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(PoddyTheme.accentSoft, in: Capsule())
                        }
                        Text(episodes.isEmpty
                             ? "Dina nya avsnitt samlas här innan du bestämmer vad du vill lyssna på."
                             : "Nytt från poddarna du följer. Spela direkt eller sortera vidare.")
                            .font(.system(size: 15))
                            .lineSpacing(3)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Label("Spela", systemImage: "play.fill")
                            Text("·")
                            Label("Lägg i kö", systemImage: "text.line.first.and.arrowtriangle.forward")
                            Text("·")
                            Label("Spara i lista", systemImage: "text.badge.plus")
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .padding(.top, 3)
                    }
                    .padding(.top, 14)

                    if episodes.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "tray")
                                .font(.system(size: 27, weight: .regular))
                                .foregroundStyle(PoddyTheme.accent)
                                .frame(width: 64, height: 64)
                                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            Text("Inkorgen är tom")
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .tracking(-0.35)
                                .foregroundStyle(PoddyTheme.ink)
                            Text("Nya avsnitt från dina poddar dyker upp här. Lägg till några favoriter i biblioteket för att komma igång.")
                                .font(.system(size: 14))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                                .multilineTextAlignment(.center)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: 330)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 30)
                        .background(PoddyTheme.surface.opacity(0.72), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .padding(.top, 4)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(episodes) { stored in
                                EpisodeRow(
                                    episode: makeEpisode(stored),
                                    isExpanded: expandedEpisodeID == stored.stableID,
                                    isSaved: stored.isSaved,
                                    isDownloaded: hasDownload(stored),
                                    isDownloading: downloadingEpisodeIDs.contains(stored.stableID),
                                    onToggle: {
                                        withAnimation(.snappy(duration: 0.22)) {
                                            expandedEpisodeID = expandedEpisodeID == stored.stableID ? nil : stored.stableID
                                        }
                                    },
                                    onPlay: { onPlay(makeEpisode(stored)) },
                                    onQueue: { addToQueue(stored) },
                                    onDownload: { download(stored) },
                                    onMarkPlayed: {
                                        stored.isPlayed = true
                                        stored.isInInbox = false
                                        stored.playbackPosition = 0
                                        expandedEpisodeID = nil
                                        try? modelContext.save()
                                    },
                                    onSave: {
                                        stored.isSaved.toggle()
                                        try? modelContext.save()
                                    },
                                    onAddToPlaylist: { playlistEpisodeID = stored.stableID },
                                    onRemove: {
                                        stored.isInInbox = false
                                        expandedEpisodeID = nil
                                        try? modelContext.save()
                                    }
                                )
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button { download(stored) } label: {
                                        Label(hasDownload(stored) ? "Nedladdad" : "Ladda ner", systemImage: "arrow.down.circle")
                                    }
                                    .disabled(downloadingEpisodeIDs.contains(stored.stableID) || hasDownload(stored))
                                    .tint(.blue)

                                    Button {
                                        stored.isPlayed = true
                                        stored.isInInbox = false
                                        stored.playbackPosition = 0
                                        try? modelContext.save()
                                    } label: {
                                        Label("Lyssnat", systemImage: "checkmark")
                                    }
                                    .tint(.green)

                                    Button { addToQueue(stored) } label: {
                                        Label("Lägg i kön", systemImage: "text.line.first.and.arrowtriangle.forward")
                                    }
                                    .tint(PoddyTheme.accent)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button {
                                        stored.isInInbox = false
                                        try? modelContext.save()
                                    } label: {
                                        Label("Ta bort", systemImage: "tray.and.arrow.down")
                                    }
                                    .tint(.red)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog("Lägg avsnitt i lista", isPresented: Binding(
                get: { playlistEpisodeID != nil },
                set: { if !$0 { playlistEpisodeID = nil } }
            ), titleVisibility: .visible) {
                ForEach(playlists) { playlist in
                    Button(playlist.name) { addToPlaylist(playlist) }
                }
                Button("Avbryt", role: .cancel) { playlistEpisodeID = nil }
            }
            .alert("Nedladdningen misslyckades", isPresented: Binding(
                get: { downloadError != nil },
                set: { if !$0 { downloadError = nil } }
            )) {
                Button("OK", role: .cancel) { downloadError = nil }
            } message: {
                Text(downloadError ?? "Ett okänt fel inträffade.")
            }
        }
    }

    private func addToPlaylist(_ playlist: PodcastPlaylist) {
        guard let episodeID = playlistEpisodeID else { return }
        let playlistID = playlist.id
        let descriptor = FetchDescriptor<PlaylistEpisode>(predicate: #Predicate {
            $0.playlistID == playlistID && $0.episodeID == episodeID
        })
        if (try? modelContext.fetch(descriptor).isEmpty) == true {
            modelContext.insert(PlaylistEpisode(playlistID: playlistID, episodeID: episodeID))
            if let stored = episodes.first(where: { $0.stableID == episodeID }) {
                stored.isInInbox = false
            }
            try? modelContext.save()
        }
        playlistEpisodeID = nil
    }

    private func hasDownload(_ stored: StoredEpisode) -> Bool {
        guard let path = stored.downloadedAudioPath else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    private func download(_ stored: StoredEpisode) {
        guard !downloadingEpisodeIDs.contains(stored.stableID),
              !hasDownload(stored),
              let rawURL = stored.audioURL,
              let url = URL(string: rawURL) else { return }
        let episodeID = stored.stableID
        downloadingEpisodeIDs.insert(episodeID)
        Task {
            defer { downloadingEpisodeIDs.remove(episodeID) }
            do {
                let localURL = try await EpisodeDownloadService.download(from: url)
                let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == episodeID })
                if let refreshed = try? modelContext.fetch(descriptor).first {
                    refreshed.downloadedAudioPath = localURL.path
                    refreshed.downloadedAt = .now
                    try? modelContext.save()
                } else {
                    try? FileManager.default.removeItem(at: localURL)
                }
            } catch {
                downloadError = error.localizedDescription
            }
        }
    }

    private func addToQueue(_ stored: StoredEpisode) {
        let episodeID = stored.stableID
        let descriptor = FetchDescriptor<QueuedEpisode>(predicate: #Predicate { $0.episodeID == episodeID })
        guard (try? modelContext.fetch(descriptor).isEmpty) == true else { return }
        let allItems = (try? modelContext.fetch(FetchDescriptor<QueuedEpisode>())) ?? []
        let nextPosition = (allItems.map(\.position).max() ?? -1) + 1
        modelContext.insert(QueuedEpisode(episodeID: episodeID, position: nextPosition))
        stored.isInInbox = false
        try? modelContext.save()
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
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Nytt avsnitt",
            duration: stored.duration ?? 0,
            artworkSymbol: "waveform",
            artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localAudioURL(for: stored) ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed,
            isSaved: stored.isSaved,
            isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }
}
