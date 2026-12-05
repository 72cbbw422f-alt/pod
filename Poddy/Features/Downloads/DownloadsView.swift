import SwiftUI
import SwiftData

struct DownloadsView: View {
    let onPlay: (Episode) -> Void
    @Environment(\.modelContext) private var modelContext
    @State private var showingDeleteAllConfirmation = false

    @Query(
        filter: #Predicate<StoredEpisode> { $0.downloadedAudioPath != nil },
        sort: \StoredEpisode.downloadedAt,
        order: .reverse
    )
    private var episodes: [StoredEpisode]

    private struct DownloadFileInfo {
        let exists: Bool
        let size: Int64
    }

    var body: some View {
        // Read file metadata once per render. Previously the header and every
        // row independently hit FileManager several times, which scales poorly
        // for listeners with large offline libraries.
        let fileInfoByID = Dictionary(
            episodes.map { episode in
                let info = fileInfo(for: episode)
                return (episode.stableID, info)
            },
            uniquingKeysWith: { first, _ in first }
        )
        let totalBytes = fileInfoByID.values.reduce(Int64(0)) { $0 + $1.size }
        let missingCount = fileInfoByID.values.filter { !$0.exists }.count

        List {
            if !episodes.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("OFFLINE PÅ ENHETEN")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(PoddyTheme.accent)
                        HStack(alignment: .firstTextBaseline) {
                            Text("Använt utrymme")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                                .font(.title3.weight(.semibold).monospacedDigit())
                        }
                        HStack {
                            Label("\(episodes.count) avsnitt", systemImage: "arrow.down.circle")
                            Spacer()
                            if missingCount > 0 {
                                Text("\(missingCount) saknas")
                                    .foregroundStyle(.orange)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(18)
                    .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                Section {
                    ForEach(episodes) { episode in
                        HStack(spacing: 12) {
                            PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: episode.artworkURL, size: 58)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(episode.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                    .lineLimit(2)
                                Text(episode.podcastTitle)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .lineLimit(1)
                                HStack(spacing: 7) {
                                    Text((fileInfoByID[episode.stableID]?.exists ?? false)
                                         ? ByteCountFormatter.string(fromByteCount: fileInfoByID[episode.stableID]?.size ?? 0, countStyle: .file)
                                         : "Saknad fil")
                                        .foregroundStyle((fileInfoByID[episode.stableID]?.exists ?? false) ? PoddyTheme.secondaryInk : .orange)
                                    if let date = episode.downloadedAt {
                                        Text("·")
                                        Text(date.formatted(date: .abbreviated, time: .omitted))
                                            .foregroundStyle(PoddyTheme.secondaryInk)
                                    }
                                }
                                .font(.caption)
                            }
                            Spacer(minLength: 4)
                            Button { onPlay(makeEpisode(episode)) } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(PoddyTheme.accent, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!(fileInfoByID[episode.stableID]?.exists ?? false))
                            .accessibilityLabel("Spela nedladdat avsnitt")
                        }
                        .padding(.vertical, 11)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(PoddyTheme.separator)
                                .frame(height: 1)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .swipeActions {
                            Button(role: .destructive) {
                                deleteDownload(for: episode)
                            } label: {
                                Label("Radera", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("NEDLADDADE AVSNITT")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .textCase(nil)
                }

                Section {
                    if missingCount > 0 {
                        Button {
                            removeMissingFiles()
                        } label: {
                            Label("Rensa saknade filer", systemImage: "arrow.clockwise")
                        }
                    }
                    Button(role: .destructive) {
                        showingDeleteAllConfirmation = true
                    } label: {
                        Label("Radera alla nedladdningar", systemImage: "trash")
                    }
                }
            } else {
                PoddyEmptyState(
                    symbol: "arrow.down.circle",
                    title: "Inga nedladdningar",
                    message: "Avsnitt du hämtar sparas här och kan spelas även när du saknar internet."
                )
                .frame(maxWidth: .infinity, minHeight: 300)
                .listRowBackground(PoddyTheme.canvas)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .tint(PoddyTheme.accent)
        .onAppear {
            // Remove stale download records automatically; they should not appear
            // as playable offline episodes when their local file is gone.
            removeMissingFiles()
        }
         .navigationTitle("Nedladdningar")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        PoddyMascotView(pose: .downloads, size: 58)
                        Text("Nedladdningar").font(.headline)
                    }
                }
            }
        .confirmationDialog(
            "Radera alla nedladdningar?",
            isPresented: $showingDeleteAllConfirmation,
            titleVisibility: .visible
        ) {
            Button("Radera alla", role: .destructive) {
                deleteAllDownloads()
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Ljudfilerna tas bort från enheten. Avsnitten finns kvar i poddbiblioteket.")
        }
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        let localURL = stored.downloadedAudioPath.flatMap { path -> URL? in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return URL(fileURLWithPath: path)
        }
        return Episode(
            persistentID: stored.stableID,
            podcast: stored.podcastTitle,
            title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0,
            artworkSymbol: "waveform",
            artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localURL ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed,
            isSaved: stored.isSaved,
            isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }

    private func fileInfo(for episode: StoredEpisode) -> DownloadFileInfo {
        guard let path = episode.downloadedAudioPath,
              FileManager.default.fileExists(atPath: path) else {
            return DownloadFileInfo(exists: false, size: 0)
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        return DownloadFileInfo(exists: true, size: size)
    }

    private func deleteDownload(for episode: StoredEpisode) {
        EpisodeDownloadService.removeDownload(for: episode)
        try? modelContext.save()
    }

    private func removeMissingFiles() {
        var didChange = false
        for episode in episodes where episode.downloadedAudioPath.map({ !FileManager.default.fileExists(atPath: $0) }) ?? true {
            episode.downloadedAudioPath = nil
            episode.downloadedAt = nil
            didChange = true
        }
        // Avoid a SwiftData write every time the Downloads screen appears
        // when there are no stale file references to clean up.
        if didChange {
            try? modelContext.save()
        }
    }

    private func deleteAllDownloads() {
        for episode in episodes {
            EpisodeDownloadService.removeDownload(for: episode)
        }
        try? modelContext.save()
    }
}
