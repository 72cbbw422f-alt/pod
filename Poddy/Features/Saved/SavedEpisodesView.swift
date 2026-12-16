import SwiftUI
import SwiftData

struct SavedEpisodesView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var expandedEpisodeID: String?
    @State private var playlistEpisodeID: String?
    @State private var saveError: String?
    @Query(sort: \PodcastPlaylist.sortOrder) private var playlists: [PodcastPlaylist]

    @Query(
        filter: #Predicate<StoredEpisode> { $0.isSaved },
        sort: \StoredEpisode.firstSeenAt,
        order: .reverse
    )
    private var episodes: [StoredEpisode]

    let onPlay: (Episode) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if episodes.isEmpty {
                    PoddyEmptyState(
                        symbol: "bookmark",
                        title: "Inget sparat ännu",
                        message: "Spara avsnitt från inkorgen så hittar du dem enkelt här."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center, spacing: 12) {
                        PoddyMascotView(pose: .saved, size: 72)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("DINA BOKMÄRKEN")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.2)
                                .foregroundStyle(PoddyTheme.accent)
                            Text("Sparat för senare")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                            Text("\(episodes.count) sparade avsnitt")
                                .font(PoddyTheme.titleFont(27))
                                .tracking(-0.65)
                                .foregroundStyle(PoddyTheme.ink)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                        }
                        List {
                            ForEach(episodes) { stored in
                            EpisodeRow(
                                episode: makeEpisode(stored),
                                isExpanded: expandedEpisodeID == stored.stableID,
                                isSaved: stored.isSaved,
                                isDownloaded: stored.downloadedAudioPath.map { EpisodeDownloadService.hasUsableLocalFile(at: $0) } ?? false,
                                isDownloading: false,
                                onToggle: { expandedEpisodeID = expandedEpisodeID == stored.stableID ? nil : stored.stableID },
                                onPlay: { onPlay(makeEpisode(stored)) },
                                onQueue: { addToQueue(stored) },
                                onDownload: {},
                                onMarkPlayed: { markPlayed(stored) },
                                onSave: {
                                    stored.isSaved.toggle()
                                    saveChanges()
                                },
                                onAddToPlaylist: { playlistEpisodeID = stored.stableID },
                                canQueue: stored.isInCurrent && !stored.isPlayed,
                                canDownload: false,
                                onRemove: {
                                    stored.isSaved = false
                                    saveChanges()
                                }
                            )
                            .listRowSeparator(.hidden)
                            .listRowBackground(PoddyTheme.canvas)
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button {
                                    addToQueue(stored)
                                } label: {
                                    Label("Lägg i kön", systemImage: "text.line.first.and.arrowtriangle.forward")
                                }
                                .tint(PoddyTheme.accent)
                                .disabled(!stored.isInCurrent || stored.isPlayed)

                                Button {
                                    markPlayed(stored)
                                } label: {
                                    Label("Lyssnat", systemImage: "checkmark")
                                }
                                .tint(.green)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    stored.isSaved = false
                                    saveChanges()
                                } label: {
                                    Label("Ta bort från sparat", systemImage: "bookmark.slash")
                                }
                            }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .alert("Ändringen kunde inte sparas", isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "Försök igen.")
            }
            .navigationTitle("Sparat")
            .toolbar {
                if episodes.isEmpty {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 8) {
                            PoddyMascotView(pose: .saved, size: 58)
                            Text("Sparat").font(.headline)
                        }
                    }
                }
            }
            .confirmationDialog("Lägg avsnitt i lista", isPresented: Binding(
                get: { playlistEpisodeID != nil },
                set: { if !$0 { playlistEpisodeID = nil } }
            ), titleVisibility: .visible) {
                ForEach(playlists) { playlist in
                    Button(playlist.name) { addToPlaylist(playlist) }
                }
                Button("Avbryt", role: .cancel) { playlistEpisodeID = nil }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        PlayedEpisodesView(onPlay: onPlay)
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .accessibilityLabel("Lyssningshistorik")
                }
            }
        }
    }

    private func saveChanges() {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            saveError = error.localizedDescription
        }
    }

    private func markPlayed(_ stored: StoredEpisode) {
        stored.isPlayed = true
        stored.isInInbox = false
        stored.playbackPosition = 0
        // Saved episodes are protected from automatic download removal.
        // Marking one as played must not delete its offline copy.
        do {
            let episodeID = stored.stableID
            let descriptor = FetchDescriptor<QueuedEpisode>(predicate: #Predicate { $0.episodeID == episodeID })
            let queued = try modelContext.fetch(descriptor)
            queued.forEach { modelContext.delete($0) }
            try normalizeQueuePositions()
            try modelContext.save()
        } catch {
            modelContext.rollback()
            saveError = "Avsnittet kunde inte markeras som lyssnat: \(error.localizedDescription)"
        }
    }

    private func normalizeQueuePositions() throws {
        let queued = try modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )
        for (index, item) in queued.enumerated() {
            item.position = index
        }
    }

    private func addToPlaylist(_ playlist: PodcastPlaylist) {
        guard let episodeID = playlistEpisodeID else { return }
        let playlistID = playlist.id
        let descriptor = FetchDescriptor<PlaylistEpisode>(predicate: #Predicate {
            $0.playlistID == playlistID && $0.episodeID == episodeID
        })
        do {
            if try modelContext.fetch(descriptor).isEmpty {
                modelContext.insert(PlaylistEpisode(playlistID: playlistID, episodeID: episodeID))
                saveChanges()
            }
        } catch {
            saveError = "Spellistan kunde inte uppdateras: \(error.localizedDescription)"
        }
        playlistEpisodeID = nil
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath,
              EpisodeDownloadService.hasUsableLocalFile(at: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        Episode(
            persistentID: stored.stableID,
            podcast: stored.podcastTitle,
            title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Sparat avsnitt",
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

    private func addToQueue(_ stored: StoredEpisode) {
        guard stored.isInCurrent && !stored.isPlayed else { return }
        let episodeID = stored.stableID
        let descriptor = FetchDescriptor<QueuedEpisode>(predicate: #Predicate { $0.episodeID == episodeID })
        do {
            guard try modelContext.fetch(descriptor).isEmpty else { return }
            let allItems = try modelContext.fetch(FetchDescriptor<QueuedEpisode>())
            let nextPosition = (allItems.map(\.position).max() ?? -1) + 1
            modelContext.insert(QueuedEpisode(episodeID: episodeID, position: nextPosition))
            saveChanges()
        } catch {
            saveError = "Avsnittet kunde inte läggas i kön: \(error.localizedDescription)"
        }
    }
}
