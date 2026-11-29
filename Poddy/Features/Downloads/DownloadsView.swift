import SwiftUI
import SwiftData

struct DownloadsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(
        filter: #Predicate<StoredEpisode> { $0.downloadedAudioPath != nil },
        sort: \\StoredEpisode.downloadedAt,
        order: .reverse
    )
    private var episodes: [StoredEpisode]

    var body: some View {
        List {
            if episodes.isEmpty {
                ContentUnavailableView(
                    "Inga nedladdningar",
                    systemImage: "arrow.down.circle",
                    description: Text("Avsnitt du laddar ner visas här och kan spelas utan internet.")
                )
            } else {
                ForEach(episodes) { episode in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.title).font(.headline)
                        Text(episode.podcastTitle)
                            .font(.subheadline)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                        if let date = episode.downloadedAt {
                            Text("Nedladdad \(date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            deleteDownload(for: episode)
                        } label: {
                            Label("Radera", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Nedladdningar")
    }

    private func deleteDownload(for episode: StoredEpisode) {
        if let path = episode.downloadedAudioPath {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: path))
        }
        episode.downloadedAudioPath = nil
        episode.downloadedAt = nil
        try? modelContext.save()
    }
}
