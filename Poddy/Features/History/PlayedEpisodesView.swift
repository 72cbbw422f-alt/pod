import SwiftUI
import SwiftData

struct PlayedEpisodesView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(
        filter: #Predicate<StoredEpisode> { $0.isPlayed },
        sort: \StoredEpisode.firstSeenAt,
        order: .reverse
    )
    private var episodes: [StoredEpisode]

    let onPlay: (Episode) -> Void

    var body: some View {
        NavigationStack {
            historyContent
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .navigationTitle("Historik")
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        if episodes.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 29, weight: .medium))
                    .foregroundStyle(PoddyTheme.accent)
                    .frame(width: 76, height: 76)
                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                VStack(spacing: 6) {
                    Text("Ingen lyssningshistorik")
                        .font(PoddyTheme.sectionFont())
                        .foregroundStyle(PoddyTheme.ink)
                    Text("Här samlas avsnitt du har lyssnat klart på eller markerat som lyssnade.")
                        .font(.system(size: 13))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 30)
        } else {
            List {
                Section {
                    ForEach(episodes) { stored in
                        historyRow(for: stored)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("LYSSNINGSHISTORIK")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(PoddyTheme.accent)
                        Text("Dina senaste lyssningar")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                        Text("\(episodes.count) avsnitt")
                            .font(PoddyTheme.titleFont(27))
                            .tracking(-0.65)
                            .foregroundStyle(PoddyTheme.ink)
                    }
                    .textCase(nil)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func historyRow(for stored: StoredEpisode) -> some View {
        let episode = makeEpisode(stored)
        let isDownloaded = localAudioURL(for: stored) != nil

        return EpisodeRow(
            episode: episode,
            isExpanded: false,
            isSaved: stored.isSaved,
            isDownloaded: isDownloaded,
            isDownloading: false,
            onToggle: {},
            onPlay: { onPlay(episode) },
            onQueue: {},
            onDownload: {},
            onMarkPlayed: {},
            onSave: {
                stored.isSaved.toggle()
                try? modelContext.save()
            },
            onRemove: {}
        )
        .listRowSeparator(.hidden)
        .listRowBackground(PoddyTheme.canvas)
        .listRowInsets(EdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16))
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                restoreToInbox(stored)
            } label: {
                Label("Till inkorgen", systemImage: "tray.and.arrow.down")
            }
            .tint(PoddyTheme.accent)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                stored.isSaved.toggle()
                try? modelContext.save()
            } label: {
                Label(stored.isSaved ? "Sparat" : "Spara", systemImage: "bookmark")
            }
            .tint(PoddyTheme.accent)
        }
    }

    private func restoreToInbox(_ stored: StoredEpisode) {
        stored.isPlayed = false
        stored.isInInbox = true
        stored.isInCurrent = true
        stored.playbackPosition = 0

        let episodeID = stored.stableID
        let descriptor = FetchDescriptor<QueuedEpisode>(
            predicate: #Predicate { $0.episodeID == episodeID }
        )
        if let queued = try? modelContext.fetch(descriptor) {
            queued.forEach { modelContext.delete($0) }
        }

        let remaining = (try? modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )) ?? []
        for (index, item) in remaining.enumerated() {
            item.position = index
        }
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
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Lyssnat",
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
