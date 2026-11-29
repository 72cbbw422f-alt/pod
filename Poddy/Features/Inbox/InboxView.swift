import SwiftUI
import SwiftData

struct InboxView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var downloadingEpisodeIDs: Set<String> = []
    @State private var downloadError: String?
    @State private var expandedEpisodeID: String?

    @Query(
        filter: #Predicate<StoredEpisode> { $0.isInInbox && !$0.isPlayed },
        sort: \StoredEpisode.firstSeenAt,
        order: .reverse
    )
    private var episodes: [StoredEpisode]

    let onPlay: (Episode) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if episodes.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "tray")
                            .font(.system(size: 44, weight: .light))
                            .foregroundStyle(PoddyTheme.accent)
                        Text("Inkorgen är tom")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(PoddyTheme.ink)
                        Text("Nya avsnitt dyker upp här när du följer poddar.")
                            .font(.subheadline)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .multilineTextAlignment(.center)
                    }
                    .padding(32)
                } else {
                    List {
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
                                onRemove: {
                                    stored.isInInbox = false
                                    expandedEpisodeID = nil
                                    try? modelContext.save()
                                }
                            )
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    download(stored)
                                } label: {
                                    Label(
                                        downloadingEpisodeIDs.contains(stored.stableID) ? "Laddar ner…" : (hasDownload(stored) ? "Nedladdad" : "Ladda ner"),
                                        systemImage: downloadingEpisodeIDs.contains(stored.stableID) ? "arrow.down.circle.fill" : "arrow.down.circle"
                                    )
                                }
                                .disabled(downloadingEpisodeIDs.contains(stored.stableID) || hasDownload(stored))
                                .tint(.blue)

                                Button {
                                    addToQueue(stored)
                                } label: {
                                    Label("Lägg i kön", systemImage: "text.line.first.and.arrowtriangle.forward")
                                }
                                .tint(PoddyTheme.accent)

                                Button {
                                    stored.isPlayed = true
                                    stored.isInInbox = false
                                    stored.playbackPosition = 0
                                    try? modelContext.save()
                                } label: {
                                    Label("Lyssnat", systemImage: "checkmark")
                                }
                                .tint(.green)

                                Button {
                                    stored.isSaved.toggle()
                                    try? modelContext.save()
                                } label: {
                                    Label(stored.isSaved ? "Sparat" : "Spara", systemImage: "bookmark")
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
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(PoddyTheme.canvas)
            .navigationTitle("Inkorg")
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

