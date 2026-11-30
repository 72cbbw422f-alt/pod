import SwiftUI
import SwiftData

struct DownloadsView: View {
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
                    VStack(alignment: .leading, spacing: 10) {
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

                Section("Nedladdade avsnitt") {
                    ForEach(episodes) { episode in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(episode.title)
                                        .font(.headline)
                                    Text(episode.podcastTitle)
                                        .font(.subheadline)
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                Spacer(minLength: 8)
                                Text(fileExists(for: episode) ? ByteCountFormatter.string(fromByteCount: fileSize(for: episode), countStyle: .file) : "Saknad fil")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(fileExists(for: episode) ? PoddyTheme.secondaryInk : .orange)
                            }
                            if let date = episode.downloadedAt {
                                Text("Nedladdad \(date.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                        }
                        .padding(.vertical, 7)
                        .listRowBackground(PoddyTheme.surface)
                        .listRowSeparator(.hidden)
                        .swipeActions {
                            Button(role: .destructive) {
                                deleteDownload(for: episode)
                            } label: {
                                Label("Radera", systemImage: "trash")
                            }
                        }
                    }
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
                ContentUnavailableView(
                    "Inga nedladdningar",
                    systemImage: "arrow.down.circle",
                    description: Text("Avsnitt du laddar ner visas här och kan spelas utan internet.")
                )
            }
        }
        .listStyle(.insetGrouped)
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
        if let path = episode.downloadedAudioPath {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: path))
        }
        episode.downloadedAudioPath = nil
        episode.downloadedAt = nil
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
            if let path = episode.downloadedAudioPath {
                try? FileManager.default.removeItem(at: URL(fileURLWithPath: path))
            }
            episode.downloadedAudioPath = nil
            episode.downloadedAt = nil
        }
        try? modelContext.save()
    }
}
