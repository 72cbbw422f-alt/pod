import SwiftUI
import SwiftData

private enum LibraryDestination: String, Identifiable {
    case inbox, inProgress, saved, history, downloads, playlists, queue
    var id: String { rawValue }
}

struct LibraryView: View {
    private struct EpisodeCounts {
        var inbox = 0
        var inProgress = 0
        var saved = 0
        var history = 0
        var downloads = 0
    }

    let onPlay: (Episode) -> Void
    var isPlayingEpisode: (Episode) -> Bool = { _ in false }
    var onTogglePlayback: (Episode) -> Void = { _ in }
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    // Exclude the untouched back catalogue from the overview query. The archive
    // remains in SwiftData and is fetched only when a podcast is opened.
    @Query(
        filter: #Predicate<StoredEpisode> {
            $0.isInInbox || $0.isInCurrent || $0.isSaved || $0.isPlayed ||
            $0.playbackPosition > 5 || $0.downloadedAudioPath != nil
        }
    )
    private var allEpisodes: [StoredEpisode]
    @Query(sort: \QueuedEpisode.position, order: .forward) private var queuedItems: [QueuedEpisode]
    @Query(sort: \PodcastPlaylist.sortOrder) private var playlists: [PodcastPlaylist]
    @State private var showingAddFeed = false
    @State private var isRefreshing = false
    @State private var refreshMessage: String?
    @State private var refreshProgress: (completed: Int, total: Int)?
    @State private var searchText = ""
    @State private var destination: LibraryDestination?
    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 240), spacing: 20)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    let counts = episodeCounts
                    HStack(alignment: .center, spacing: 11) {
                        PoddyMascotView(pose: .library, size: 82)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Bibliotek").font(PoddyTheme.titleFont(34)).tracking(-1.1).foregroundStyle(PoddyTheme.ink)
                            Text("\(subscriptions.count) PODDAR").font(.system(size: 10, weight: .bold)).tracking(1.1).foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Spacer()
                        Button { Task { await refreshAllFeeds() } } label: {
                            Image(systemName: "arrow.clockwise").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(PoddyTheme.ink).frame(width: 42, height: 42).background(PoddyTheme.surface, in: Circle())
                        }.disabled(isRefreshing || subscriptions.isEmpty)
                    }
                    if isRefreshing, let refreshProgress {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                ProgressView()
                                    .tint(PoddyTheme.accent)
                                Text("Uppdaterar poddar")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Spacer()
                                Text("\(refreshProgress.completed)/\(refreshProgress.total)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            ProgressView(value: Double(refreshProgress.completed), total: Double(max(refreshProgress.total, 1)))
                                .tint(PoddyTheme.accent)
                        }
                        .padding(13)
                        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                    }
                    if let refreshMessage {
                        Text(refreshMessage).font(.footnote.weight(.medium)).foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    libraryShortcuts(counts: counts)

                    Text("PODDAR I DITT BIBLIOTEK")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .padding(.top, 1)

                    if !subscriptions.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundStyle(PoddyTheme.secondaryInk)
                            TextField("Sök poddar", text: $searchText)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .foregroundStyle(PoddyTheme.ink)
                            if !searchText.isEmpty {
                                Button { searchText = "" } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(PoddyTheme.secondaryInk)
                                }.accessibilityLabel("Rensa sökning")
                            }
                        }
                        .padding(.horizontal, 15).padding(.vertical, 13)
                        .background(PoddyTheme.surface, in: Capsule())
                        .overlay(Capsule().stroke(PoddyTheme.separator, lineWidth: 1))
                    }
                    if subscriptions.isEmpty {
                        PoddyEmptyState(
                            symbol: "books.vertical",
                            title: "Ditt bibliotek är tomt",
                            message: "Lägg till dina favoritpoddar så samlas avsnitten här.",
                            actionTitle: "Lägg till podcast",
                            action: { showingAddFeed = true }
                        )
                        .frame(minHeight: 300)
                    } else {
                        if filteredSubscriptions.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 25, weight: .medium))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                Text("Inga poddar hittades")
                                    .font(PoddyTheme.sectionFont())
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("Prova ett annat sökord eller rensa sökningen.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .multilineTextAlignment(.center)
                                Button("Rensa sökning") { searchText = "" }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .padding(.top, 2)
                            }
                            .frame(maxWidth: .infinity, minHeight: 220)
                        } else {
                            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                HStack(spacing: 6) {
                                    Text("\(filteredSubscriptions.count) träffar")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                    Spacer()
                                    Button("Rensa") { searchText = "" }
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.accent)
                                }
                                .padding(.bottom, 4)
                            }
                        let unreadCounts = newEpisodeCounts
                        LazyVStack(spacing: 0) {
                            ForEach(filteredSubscriptions) { subscription in
                                let newCount = unreadCounts[subscription.feedURL, default: 0]
                                NavigationLink {
                                    PodcastDetailView(subscription: subscription, onPlay: onPlay, isPlayingEpisode: isPlayingEpisode, onTogglePlayback: onTogglePlayback, onUnsubscribe: { unsubscribe(subscription) })
                                } label: {
                                    HStack(spacing: 15) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 14).fill(PoddyTheme.subtleSurface)
                                            PodcastArtwork(
                                                symbol: "waveform",
                                                tint: "orange",
                                                artworkURL: subscription.artworkURL,
                                                size: 66
                                            )
                                        }
                                        .frame(width: 66, height: 66)
                                        .clipShape(RoundedRectangle(cornerRadius: 14))
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(subscription.title).font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(PoddyTheme.ink).lineLimit(2)
                                            Text("\(newCount) nya avsnitt")
                                                .font(.system(size: 11)).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        if newCount > 0 {
                                            Text("\(newCount)")
                                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                                .foregroundStyle(.white)
                                                .frame(minWidth: 24, minHeight: 24)
                                                .background(PoddyTheme.accent, in: Circle())
                                        }
                                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.secondaryInk)
                                    }
                                    .padding(.vertical, 13)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .overlay(alignment: .bottom) {
                                    Rectangle()
                                        .fill(PoddyTheme.separator)
                                        .frame(height: 1)
                                        .padding(.leading, 80)
                                }
                                .contextMenu {
                                    Button { Task { await refresh(feedURL: subscription.feedURL) } } label: {
                                        Label("Uppdatera", systemImage: "arrow.clockwise")
                                    }
                                    Button(role: .destructive) { unsubscribe(subscription) } label: {
                                        Label("Avsluta prenumeration", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 32)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAddFeed = true } label: {
                        Image(systemName: "plus").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white).frame(width: 36, height: 36).background(PoddyTheme.accent, in: Circle())
                    }
                }
            }
            .sheet(isPresented: $showingAddFeed) {
                AddPodcastView { feedURL in
                    _ = try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
                }
            }
            .sheet(item: $destination) { route in
                switch route {
                case .inbox:
                    InboxView(onPlay: onPlay)
                case .inProgress:
                    StartedEpisodesView(onPlay: onPlay, isPlayingEpisode: isPlayingEpisode, onTogglePlayback: onTogglePlayback)
                case .saved:
                    SavedEpisodesView(onPlay: onPlay)
                case .history:
                    PlayedEpisodesView(onPlay: onPlay)
                case .downloads:
                    NavigationStack { DownloadsView(onPlay: onPlay) }
                case .playlists:
                    PlaylistsView(onPlay: onPlay)
                case .queue:
                    QueueView(onPlay: onPlay)
                }
            }
        }
    }

    private func libraryShortcuts(counts: EpisodeCounts) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
            spacing: 10
        ) {
            shortcutButton("Poddar", symbol: "mic", destination: nil, selected: true)
            shortcutButton("Inkorg", symbol: "tray.full", destination: .inbox, count: counts.inbox)
            shortcutButton("Påbörjade", symbol: "play.circle", destination: .inProgress, count: counts.inProgress)
            shortcutButton("Sparade", symbol: "bookmark", destination: .saved, count: counts.saved)
            shortcutButton("Historik", symbol: "clock.arrow.circlepath", destination: .history, count: counts.history)
            shortcutButton("Nedladdat", symbol: "arrow.down.circle", destination: .downloads, count: counts.downloads)
            shortcutButton("Spellistor", symbol: "music.note.list", destination: .playlists, count: playlists.count)
            shortcutButton("Kö", symbol: "text.line.first.and.arrowtriangle.forward", destination: .queue, count: queuedItems.count)
        }
        .accessibilityLabel("Bibliotekets avdelningar")
    }

    /// Calculate all shortcut totals in one pass. Separate filter calls caused
    /// repeated full-library scans every time the overview body was recomputed.
    private var episodeCounts: EpisodeCounts {
        var counts = EpisodeCounts()
        for episode in allEpisodes {
            if episode.isInInbox && !episode.isPlayed { counts.inbox += 1 }
            if !episode.isPlayed && episode.playbackPosition > 5 { counts.inProgress += 1 }
            if episode.isSaved { counts.saved += 1 }
            if episode.isPlayed { counts.history += 1 }
            if let path = episode.downloadedAudioPath,
               FileManager.default.fileExists(atPath: path) {
                counts.downloads += 1
            }
        }
        return counts
    }

    @ViewBuilder
    private func shortcutButton(_ title: String, symbol: String, destination route: LibraryDestination?, selected: Bool = false, count: Int = 0) -> some View {
        let label = HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.88)
            if count > 0 {
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(selected ? PoddyTheme.accent : PoddyTheme.secondaryInk)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(selected ? Color.white : PoddyTheme.subtleSurface, in: Capsule())
            }
        }
        .foregroundStyle(selected ? .white : PoddyTheme.ink)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(selected ? PoddyTheme.accent : PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(selected ? Color.clear : PoddyTheme.separator, lineWidth: 1))

        if selected {
            label
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isSelected)
        } else {
            Button {
                guard let route else { return }
                destination = route
            } label: {
                label
            }
            .buttonStyle(.plain)
        }
    }

    /// Build the per-podcast unread count in one pass. Filtering the entire
    /// episode collection once for every visible subscription made library
    /// rendering scale as podcasts × episodes for large imported OPML libraries.
    private var newEpisodeCounts: [String: Int] {
        var counts: [String: Int] = [:]
        for episode in allEpisodes where episode.isInInbox && !episode.isPlayed {
            counts[episode.podcastFeedURL, default: 0] += 1
        }
        return counts
    }

    private func episodeCount(for subscription: PodcastSubscription) -> Int {
        let feedURL = subscription.feedURL
        let descriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL }
        )
        return (try? modelContext.fetchCount(descriptor)) ?? 0
    }

    private var filteredSubscriptions: [PodcastSubscription] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = subscriptions.filter { subscription in
            query.isEmpty || subscription.title.localizedCaseInsensitiveContains(query)
                || RSSFeedParser.cleanHTML(subscription.summary).localizedCaseInsensitiveContains(query)
                || subscription.feedURL.localizedCaseInsensitiveContains(query)
        }
        return matching.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            return lhs.addedAt > rhs.addedAt
        }
    }

    private var artworkPlaceholder: some View {
        Image(systemName: "waveform").font(.system(size: 34, weight: .light))
            .foregroundStyle(PoddyTheme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func normalizeQueuePositions() throws {
        let remaining = try modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )
        for (index, item) in remaining.enumerated() {
            item.position = index
        }
    }

    private func isQueued(_ stored: StoredEpisode) -> Bool {
        queuedItems.contains { $0.episodeID == stored.stableID }
    }

    private func addToQueue(_ stored: StoredEpisode) {
        guard stored.isInCurrent, !stored.isPlayed, !isQueued(stored) else { return }
        let episodeID = stored.stableID
        let descriptor = FetchDescriptor<QueuedEpisode>(predicate: #Predicate { $0.episodeID == episodeID })
        do {
            guard try modelContext.fetch(descriptor).isEmpty else { return }
            let allItems = try modelContext.fetch(FetchDescriptor<QueuedEpisode>())
            let nextPosition = (allItems.map(\.position).max() ?? -1) + 1
            modelContext.insert(QueuedEpisode(episodeID: episodeID, position: nextPosition))
            saveLibraryChanges()
        } catch {
            refreshMessage = "Avsnittet kunde inte läggas i kön: \(error.localizedDescription)"
        }
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        let localURL: URL? = stored.downloadedAudioPath.flatMap { path in
            FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        return Episode(
            persistentID: stored.stableID, podcast: stored.podcastTitle, title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0, artworkSymbol: "waveform", artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localURL ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed, isSaved: stored.isSaved, isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }

    @MainActor private func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            _ = try await PodcastLibraryService.addOrRefresh(from: subscription.feedURL, in: modelContext)
            refreshMessage = "Podcasten är uppdaterad"
        } catch {
            refreshMessage = "Kunde inte uppdatera podcasten"
        }
    }
}


private struct AddPodcastView: View {
    let onAdd: (String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var feedURL = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("Lägg till podcast").font(PoddyTheme.titleFont(28)).foregroundStyle(PoddyTheme.ink)
                Text("Klistra in podcastens RSS-adress för att börja lyssna.")
                    .font(.subheadline).foregroundStyle(PoddyTheme.secondaryInk)
                TextField("https://exempel.se/podcast.rss", text: $feedURL)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(15).background(PoddyTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 14))
                Text("Hela avsnittsarkivet läggs till i biblioteket. Inga äldre avsnitt markeras som nya eller laddas ner automatiskt. Välj själv vilka avsnitt du vill lägga i inkorgen och hämta offline.")
                    .font(.subheadline)
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .padding(16)
                    .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 18))
                if let errorMessage { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
                Button { Task { await addFeed() } } label: {
                    HStack {
                        Spacer()
                        if isLoading { ProgressView().tint(.white) }
                        else { Text("Hämta podcast").fontWeight(.semibold) }
                        Spacer()
                    }.padding(15).foregroundStyle(.white).background(PoddyTheme.accent, in: Capsule())
                }.disabled(isLoading || feedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
            }.padding(22).background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Avbryt") { dismiss() } } }
        }
        .tint(PoddyTheme.accent)
    }

    @MainActor private func addFeed() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do { try await onAdd(feedURL); dismiss() }
        catch { errorMessage = error.localizedDescription }
    }
}


private struct EpisodeInformationSheet: View {
    let episode: StoredEpisode
    let onMarkPlayed: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text(episode.podcastTitle.uppercased())
                        .font(.system(size: 10, weight: .bold)).tracking(1.1)
                        .foregroundStyle(PoddyTheme.accent)
                    Text(episode.title)
                        .font(PoddyTheme.titleFont(25)).foregroundStyle(PoddyTheme.ink)
                    HStack(spacing: 12) {
                        if let date = episode.publishedAt {
                            Label(date.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
                        }
                        if let duration = episode.duration, duration > 0 {
                            Label("\(Int(duration / 60)) min", systemImage: "clock")
                        }
                    }
                    .font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
                    if !episode.summary.isEmpty {
                        Text(RSSFeedParser.cleanHTML(episode.summary))
                            .font(.body).foregroundStyle(PoddyTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Ingen avsnittsbeskrivning finns tillgänglig.")
                            .font(.subheadline).foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    Button {
                        onMarkPlayed()
                        dismiss()
                    } label: {
                        Label(episode.isPlayed ? "Markera som ospelad" : "Markera som spelad",
                              systemImage: episode.isPlayed ? "arrow.uturn.backward.circle" : "checkmark.circle")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 15)
                            .background(PoddyTheme.accent, in: Capsule())
                    }
                }
                .padding(22)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .navigationTitle("Avsnittsinformation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Stäng") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
