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

    private var totalBytes: Int64 {
        episodes.reduce(Int64(0)) { $0 + fileSize(for: $1) }
    }

    private var missingCount: Int {
        episodes.filter { !fileExists(for: $0) }.count
    }

    var body: some View {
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
                                    Text(fileExists(for: episode) ? ByteCountFormatter.string(fromByteCount: fileSize(for: episode), countStyle: .file) : "Saknad fil")
                                        .foregroundStyle(fileExists(for: episode) ? PoddyTheme.secondaryInk : .orange)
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
                            .disabled(!fileExists(for: episode))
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
                VStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 27, weight: .regular))
                        .foregroundStyle(PoddyTheme.accent)
                        .frame(width: 62, height: 62)
                        .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                    Text("Inga nedladdningar")
                        .font(PoddyTheme.titleFont(21))
                        .foregroundStyle(PoddyTheme.ink)
                    Text("Avsnitt du hämtar sparas här och kan spelas även när du saknar internet.")
                        .font(.system(size: 14))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 280)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(28)
                .listRowBackground(PoddyTheme.canvas)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .tint(PoddyTheme.accent)
        .navigationTitle("Nedladdningar")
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

    private func fileExists(for episode: StoredEpisode) -> Bool {
        guard let path = episode.downloadedAudioPath else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    private func fileSize(for episode: StoredEpisode) -> Int64 {
        guard let path = episode.downloadedAudioPath,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    private func deleteDownload(for episode: StoredEpisode) {
        EpisodeDownloadService.removeDownload(for: episode)
        try? modelContext.save()
    }

    private func removeMissingFiles() {
        for episode in episodes where !fileExists(for: episode) {
            episode.downloadedAudioPath = nil
            episode.downloadedAt = nil
        }
        try? modelContext.save()
    }

    private func deleteAllDownloads() {
        for episode in episodes {
            EpisodeDownloadService.removeDownload(for: episode)
        }
        try? modelContext.save()
    }
}
