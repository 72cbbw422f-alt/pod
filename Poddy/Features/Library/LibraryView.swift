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
        var newByFeed: [String: Int] = [:]
    }

    let onPlay: (Episode) -> Void
    var isPlayingEpisode: (Episode) -> Bool = { _ in false }
    var onTogglePlayback: (Episode) -> Void = { _ in }
    var onSeekChapter: (Episode, TimeInterval) -> Void = { _, _ in }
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
                    let snapshot = episodeCounts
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
                    libraryShortcuts(counts: snapshot)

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
                        LazyVStack(spacing: 0) {
                            ForEach(filteredSubscriptions, id: \.feedURL) { subscription in
                                let newCount = snapshot.newByFeed[subscription.feedURL, default: 0]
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
                    InboxView(
                        onPlay: onPlay,
                        isCurrentEpisode: isPlayingEpisode,
                        isPlayingEpisode: isPlayingEpisode,
                        onTogglePlayback: onTogglePlayback,
                        onSeekChapter: onSeekChapter
                    )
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
    /// Calculate overview totals and per-podcast unread counts together.
    /// Two independent scans made every SwiftUI body refresh traverse the
    /// entire active episode set twice, including while typing or navigating.
    private var episodeCounts: EpisodeCounts {
        var counts = EpisodeCounts()
        for episode in allEpisodes {
            if episode.isInInbox && !episode.isPlayed {
                counts.inbox += 1
                counts.newByFeed[episode.podcastFeedURL, default: 0] += 1
            }
            if !episode.isPlayed && episode.playbackPosition > 5 { counts.inProgress += 1 }
            if episode.isSaved { counts.saved += 1 }
            if episode.isPlayed { counts.history += 1 }
            // Avoid synchronous filesystem checks while SwiftUI recomputes
            // the library overview. The downloads screen verifies file existence
            // when it actually needs to open or play a local file.
            if episode.downloadedAudioPath != nil {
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
            Text(LocalizedStringKey(title))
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
        // Swift's sort is not stable. When subscriptions share the same
        // addedAt timestamp, comparing only that date can produce a different
        // row order after unrelated SwiftData updates. Use the feed URL as a
        // deterministic final key so scrolling rows keep their positions.
        return matching.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            if lhs.addedAt != rhs.addedAt { return lhs.addedAt > rhs.addedAt }
            return lhs.feedURL.localizedStandardCompare(rhs.feedURL) == .orderedAscending
        }
    }

    private var artworkPlaceholder: some View {
        Image(systemName: "waveform").font(.system(size: 34, weight: .light))
            .foregroundStyle(PoddyTheme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func normalizeQueuePositions() {
        let remaining = (try? modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )) ?? []
        for (index, item) in remaining.enumerated() {
            item.position = index
        }
    }

    private func unsubscribe(_ subscription: PodcastSubscription) {
        let feedURL = subscription.feedURL
        Task { @MainActor in
            do {
                try await PodcastLibraryService.unsubscribe(feedURL: feedURL, in: modelContext)
                refreshMessage = "Podcasten har tagits bort"
            } catch {
                refreshMessage = "Kunde inte ta bort podcasten"
            }
        }
    }

    @MainActor private func refresh(feedURL: String) async {
        do {
            _ = try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
            refreshMessage = "Podcasten är uppdaterad"
        } catch { refreshMessage = "Kunde inte uppdatera podcasten" }
    }

    @MainActor private func refreshAllFeeds() async {
        guard !isRefreshing else { return }
        let feedURLs = subscriptions
            .sorted {
                ($0.lastRefreshedAt ?? .distantPast) < ($1.lastRefreshedAt ?? .distantPast)
            }
            .map(\.feedURL)
        isRefreshing = true
        refreshMessage = nil
        refreshProgress = (completed: 0, total: feedURLs.count)
        defer {
            isRefreshing = false
            refreshProgress = nil
        }

        var updated = 0
        var failed = 0
        let batchSize = 4

        // Fetch and parse a small batch of RSS feeds concurrently. The parser
        // runs off-main-thread and preview() caches each parsed result, so the
        // following SwiftData updates can remain serial and deterministic
        // without repeating the network request. Small batches stay within
        // the feed cache limit and avoid overwhelming podcast hosts.
        for batchStart in stride(from: 0, to: feedURLs.count, by: batchSize) {
            if Task.isCancelled { break }
            let batchEnd = min(batchStart + batchSize, feedURLs.count)
            let batch = Array(feedURLs[batchStart..<batchEnd])
            var preparedFeeds = Set<String>()

            await withTaskGroup(of: (String, Bool).self) { group in
                for feedURL in batch {
                    group.addTask {
                        do {
                            _ = try await PodcastLibraryService.preview(from: feedURL)
                            return (feedURL, true)
                        } catch {
                            return (feedURL, false)
                        }
                    }
                }

                for await (feedURL, succeeded) in group {
                    if succeeded { preparedFeeds.insert(feedURL) }
                }
            }

            // Keep all SwiftData mutations and automatic-download bookkeeping
            // on this actor, in the same predictable order as before.
            for feedURL in batch {
                if Task.isCancelled { break }
                if preparedFeeds.contains(feedURL) {
                    do {
                        _ = try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
                        updated += 1
                    } catch {
                        if Task.isCancelled { break }
                        failed += 1
                    }
                } else {
                    failed += 1
                }
                refreshProgress = (completed: updated + failed, total: feedURLs.count)
            }
        }

        if Task.isCancelled {
            refreshMessage = "Uppdateringen avbröts · \(updated) poddar uppdaterade"
        } else {
            refreshMessage = failed == 0 ? "\(updated) poddar uppdaterade" : "\(updated) uppdaterade · \(failed) misslyckades"
        }
    }

}

private struct PodcastDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allEpisodes: [StoredEpisode]
    @Query private var queuedItems: [QueuedEpisode]
    @Query(sort: \PodcastPlaylist.sortOrder) private var playlists: [PodcastPlaylist]
    let subscription: PodcastSubscription
    let onPlay: (Episode) -> Void
    let isPlayingEpisode: (Episode) -> Bool
    let onTogglePlayback: (Episode) -> Void
    let onUnsubscribe: () -> Void

    init(subscription: PodcastSubscription, onPlay: @escaping (Episode) -> Void, isPlayingEpisode: @escaping (Episode) -> Bool = { _ in false }, onTogglePlayback: @escaping (Episode) -> Void = { _ in }, onUnsubscribe: @escaping () -> Void) {
        self.subscription = subscription
        self.onPlay = onPlay
        self.isPlayingEpisode = isPlayingEpisode
        self.onTogglePlayback = onTogglePlayback
        self.onUnsubscribe = onUnsubscribe
        let feedURL = subscription.feedURL
        _allEpisodes = Query(filter: #Predicate<StoredEpisode> { $0.podcastFeedURL == feedURL })
    }

    @State private var isRefreshing = false
    @State private var refreshMessage: String?
    @State private var downloadingIDs: Set<String> = []
    @State private var showingPodcastSettings = false
    @State private var selectedSection = "current"
    @State private var episodeSearchText = ""
    @State private var expandedEpisodeID: String?
    @State private var playlistEpisodeID: String?
    @State private var isDescriptionExpanded = false
    @State private var infoEpisode: StoredEpisode?
    @State private var showingUnsubscribeConfirmation = false

    var body: some View {
        let activeEpisodeCount = allEpisodes.reduce(into: 0) { count, episode in
            if episode.isInCurrent { count += 1 }
        }
        // Build the filtered/sorted episode snapshot once per body evaluation.
        // episodeContent uses it for both the empty state and the lazy list;
        // recomputing orderedEpisodes at each use repeated an O(n log n) sort.
        let visibleEpisodes = orderedEpisodes

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                podcastHeader
                podcastDescription
                libraryHeadingAndPicker(activeEpisodeCount: activeEpisodeCount)
                episodeContent(activeEpisodeCount: activeEpisodeCount, episodes: visibleEpisodes)
                refreshStatus
            }
            .padding(18)
        }
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .navigationTitle("Podcast")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showingPodcastSettings = true } label: {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(PoddyTheme.accent)
                }
                .accessibilityLabel("Podcastinställningar")
                Button { Task { await refresh() } } label: {
                    if isRefreshing { ProgressView() }
                    else { Image(systemName: "arrow.clockwise").foregroundStyle(PoddyTheme.turquoise) }
                }
                .disabled(isRefreshing)
                .accessibilityLabel("Uppdatera podcast")
            }
        }
        .sheet(isPresented: $showingPodcastSettings) {
            PodcastSettingsView(subscription: subscription)
        }
        .sheet(item: $infoEpisode) { stored in
            EpisodeInformationSheet(episode: stored, onMarkPlayed: { markPlayed(stored) })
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
    }

    @ViewBuilder
    private var podcastHeader: some View {
                        HStack(alignment: .center, spacing: 17) {
                            artwork
                                .frame(width: 112, height: 112)
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                                .overlay(RoundedRectangle(cornerRadius: 18).stroke(PoddyTheme.separator.opacity(0.7), lineWidth: 1))
                            VStack(alignment: .leading, spacing: 8) {
                                Text(subscription.title)
                                    .font(PoddyTheme.titleFont(26))
                                    .tracking(-0.65)
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("\(allEpisodes.count) AVSNITT")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(1.1)
                                    .foregroundStyle(PoddyTheme.accent)
                                subscriptionAction
                                if let refreshed = subscription.lastRefreshedAt {
                                    Text("Uppdaterad \(refreshed.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                            Spacer(minLength: 0)
                        }
    }

    private var subscriptionAction: some View {
        Button(role: .destructive) {
            showingUnsubscribeConfirmation = true
        } label: {
            Label("Avprenumerera", systemImage: "minus.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(PoddyTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(PoddyTheme.separator, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .confirmationDialog("Avsluta prenumerationen?", isPresented: $showingUnsubscribeConfirmation, titleVisibility: .visible) {
            Button("Avsluta prenumeration", role: .destructive) {
                onUnsubscribe()
                dismiss()
            }
            Button("Behåll prenumerationen", role: .cancel) {}
        } message: {
            Text("Podden tas bort från biblioteket och framtida uppdateringar stoppas. Din lyssningshistorik och sparade avsnitt behålls.")
        }
    }

    @ViewBuilder
    private var podcastDescription: some View {
                        if !subscription.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(RSSFeedParser.cleanHTML(subscription.summary))
                                    .font(.subheadline)
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .lineSpacing(3)
                                    .lineLimit(isDescriptionExpanded ? nil : 3)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button(isDescriptionExpanded ? "Visa mindre" : "Läs mer") {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        isDescriptionExpanded.toggle()
                                    }
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PoddyTheme.accent)
                                .buttonStyle(.plain)
                            }
                        }
    }

    @ViewBuilder
    private func libraryHeadingAndPicker(activeEpisodeCount: Int) -> some View {
                        Text("AVSNITTSBIBLIOTEK")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .padding(.top, 2)
                        Picker("Avsnitt", selection: $selectedSection) {
                            Text("Aktiva (\(activeEpisodeCount))").tag("current")
                            Text("Alla (\(allEpisodes.count))").tag("all")
                        }
                        .pickerStyle(.segmented)
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(PoddyTheme.secondaryInk)
                            TextField("Sök avsnitt i podden", text: $episodeSearchText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.search)
                            if !episodeSearchText.isEmpty {
                                Button {
                                    episodeSearchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Rensa sökning")
                            }
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 11)
                        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 13))
                        .overlay(RoundedRectangle(cornerRadius: 13).stroke(PoddyTheme.separator, lineWidth: 0.8))
    }

    private var orderedEpisodes: [StoredEpisode] {
        let source: [StoredEpisode]
        let sortOrder: String
        if selectedSection == "current" {
            source = allEpisodes.filter { $0.isInCurrent }
            sortOrder = subscription.currentSortOrder
        } else {
            source = allEpisodes
            sortOrder = subscription.allSortOrder
        }
        let sorted = source.sorted { leftEpisode, rightEpisode in
            let leftDate = leftEpisode.publishedAt ?? leftEpisode.firstSeenAt
            let rightDate = rightEpisode.publishedAt ?? rightEpisode.firstSeenAt
            if sortOrder == "oldest" {
                return leftDate < rightDate
            }
            return leftDate > rightDate
        }
        let query = episodeSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return sorted }
        return sorted.filter { episode in
            episode.title.localizedCaseInsensitiveContains(query) ||
            RSSFeedParser.cleanHTML(episode.summary).localizedCaseInsensitiveContains(query)
        }
    }

    @ViewBuilder
    private func episodeContent(activeEpisodeCount: Int, episodes: [StoredEpisode]) -> some View {
                        // Index queue membership once instead of scanning the queue per row.
                        let queuedEpisodeIDs = Set(queuedItems.map(\.episodeID))
                        if allEpisodes.isEmpty {
                            PoddyEmptyState(symbol: "waveform", title: "Inga avsnitt ännu",
                                            message: "Uppdatera podcasten för att hämta de senaste avsnitten.")
                        } else if selectedSection == "current" && activeEpisodeCount == 0 {
                            PoddyEmptyState(symbol: "tray", title: "Inga aktiva avsnitt",
                                            message: "Välj ett avsnitt under Alla med plusknappen för att lägga det bland dina aktiva avsnitt och i inkorgen.")
                        } else if episodes.isEmpty {
                            PoddyEmptyState(symbol: "magnifyingglass", title: "Inga träffar",
                                            message: "Prova ett annat sökord eller byt till Alla avsnitt.")
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(episodes, id: \.stableID) { stored in
                                    let isEpisodeQueued = queuedEpisodeIDs.contains(stored.stableID)
                                    HStack(spacing: 13) {
                                        episodeArtwork(stored.artworkURL)
                                            .opacity(stored.isInCurrent ? 1 : 0.58)
                                        Button {
                                            withAnimation(.snappy(duration: 0.2)) {
                                                expandedEpisodeID = expandedEpisodeID == stored.stableID ? nil : stored.stableID
                                            }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(stored.title).font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(stored.isInCurrent ? PoddyTheme.ink : PoddyTheme.secondaryInk).lineLimit(2)
                                                Text(stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Datum saknas")
                                                    .font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
                                                if let duration = stored.duration, duration > 0 {
                                                    if stored.playbackPosition > 5,
                                                       stored.playbackPosition < duration - 5 {
                                                        let remainingMinutes = max(1, Int(ceil((duration - stored.playbackPosition) / 60)))
                                                        Text(String.localizedStringWithFormat(
                                                            NSLocalizedString("%d min kvar", comment: "Remaining listening time in an episode row"),
                                                            remainingMinutes
                                                        ))
                                                        .font(.caption2).foregroundStyle(PoddyTheme.secondaryInk)
                                                    } else {
                                                        Text(Int(duration / 60) > 0 ? "\(Int(duration / 60)) min" : "<1 min")
                                                            .font(.caption2).foregroundStyle(PoddyTheme.secondaryInk)
                                                    }
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .opacity(stored.isInCurrent ? 1 : 0.58)
                                        Button { infoEpisode = stored } label: {
                                            Image(systemName: "info.circle")
                                                .font(.system(size: 20, weight: .regular))
                                                .foregroundStyle(PoddyTheme.turquoise)
                                                .frame(width: 32, height: 38)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Information om \(stored.title)")
                                        Spacer(minLength: 2)
                                        // Keep playback available for every feed episode, including
                                        // older episodes that have not yet been added to the active library.
                                        let episode = makeEpisode(stored)
                                        let isPlaying = isPlayingEpisode(episode)
                                        Button { onTogglePlayback(episode) } label: {
                                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(.white).frame(width: 36, height: 36)
                                                .background(PoddyTheme.accent, in: Circle())
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(episode.audioURL == nil)
                                        .accessibilityLabel(isPlaying ? "Pausa \(stored.title)" : "Spela \(stored.title)")

                                        if selectedSection == "all" && stored.isInCurrent {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 19, weight: .semibold))
                                                .foregroundStyle(PoddyTheme.turquoise)
                                                .accessibilityLabel("Finns bland aktiva avsnitt")
                                        } else if selectedSection == "all" && !stored.isInCurrent {
                                            Button { Task { await addToCurrent(stored) } } label: {
                                                Image(systemName: "plus.circle.fill")
                                                    .font(.system(size: 22, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.accent)
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(downloadingIDs.contains(stored.stableID))
                                            .accessibilityLabel("Lägg till bland aktiva och ladda ner")
                                        } else if selectedSection == "current" {
                                            Button {
                                                stored.isInInbox = false
                                                stored.isInCurrent = false
                                                stored.isAutomaticInboxEpisode = false
                                                removeFromCurrentAndDeleteDownload(stored)
                                            } label: {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 20, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.turquoise)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("Ta bort från aktiva och radera nedladdning")
                                            if hasValidDownload(stored) {
                                                Image(systemName: "arrow.down.circle.fill")
                                                    .font(.system(size: 17, weight: .semibold))
                                                    .foregroundStyle(PoddyTheme.turquoise)
                                                    .accessibilityLabel("Nedladdat")
                                            } else {
                                                Button { Task { await retryDownload(stored) } } label: {
                                                    Image(systemName: "arrow.down.circle")
                                                        .font(.system(size: 18, weight: .semibold))
                                                        .foregroundStyle(PoddyTheme.accent)
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(downloadingIDs.contains(stored.stableID) || stored.audioURL == nil)
                                                .accessibilityLabel("Försök ladda ner igen")
                                            }
                                            Button { addToQueue(stored) } label: {
                                                Image(systemName: isEpisodeQueued ? "checkmark.circle.fill" : "text.line.first.and.arrowtriangle.forward")
                                                    .font(.system(size: 17, weight: .semibold))
                                                    .foregroundStyle(isEpisodeQueued ? PoddyTheme.turquoise : PoddyTheme.secondaryInk)
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(isEpisodeQueued)
                                            .accessibilityLabel(isEpisodeQueued ? "Finns redan i spelkön" : "Lägg i spelkön")
                                        }
                                    }
                                    .padding(.vertical, 12)
                                    .contentShape(Rectangle())
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(PoddyTheme.separator).frame(height: 1).padding(.leading, 70)
                                    }
                                    if expandedEpisodeID == stored.stableID {
                                        expandedEpisodeActions(for: stored)
                                    }
                                }
                            }
                        }
    }

    @ViewBuilder
    private func expandedEpisodeActions(for stored: StoredEpisode) -> some View {
        HStack(spacing: 0) {
            detailAction("play.fill", "Spela") { onPlay(makeEpisode(stored)) }
            detailAction(stored.isPlayed ? "arrow.uturn.backward.circle" : "checkmark.circle",
                         stored.isPlayed ? "Ospelat" : "Spelad") {
                markPlayed(stored)
            }
            if stored.isInCurrent {
                detailAction("text.line.first.and.arrowtriangle.forward", "Kö") { addToQueue(stored) }
                detailAction(
                    hasValidDownload(stored) ? "checkmark.circle.fill" : "arrow.down.to.line",
                    hasValidDownload(stored) ? "Nedladdad" : "Hämta"
                ) {
                    Task { await retryDownload(stored) }
                }
                detailAction(stored.isSaved ? "bookmark.fill" : "bookmark",
                             stored.isSaved ? "Sparat" : "Spara") {
                    stored.isSaved.toggle()
                    saveLibraryChanges()
                }
                detailAction("text.badge.plus", "Spellista") {
                    playlistEpisodeID = stored.stableID
                }
                detailAction("archivebox", "Ta bort", destructive: true) {
                    stored.isInCurrent = false
                    stored.isInInbox = false
                    stored.isAutomaticInboxEpisode = false
                    removeFromCurrentAndDeleteDownload(stored)
                    expandedEpisodeID = nil
                }
            } else {
                detailAction("plus.circle.fill", "Lägg till") {
                    Task { await addToCurrent(stored) }
                }
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
            Rectangle().fill(PoddyTheme.separator).frame(height: 1)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    @ViewBuilder
    private var refreshStatus: some View {
                        if let refreshMessage {
                            Text(refreshMessage).font(.footnote).foregroundStyle(PoddyTheme.secondaryInk)
                        }
    }

    private func addToPlaylist(_ playlist: PodcastPlaylist) {
        guard let episodeID = playlistEpisodeID else { return }
        let playlistID = playlist.id
        let descriptor = FetchDescriptor<PlaylistEpisode>(predicate: #Predicate {
            $0.playlistID == playlistID && $0.episodeID == episodeID
        })
        do {
            let existing = try modelContext.fetch(descriptor)
            if existing.isEmpty {
                modelContext.insert(PlaylistEpisode(playlistID: playlistID, episodeID: episodeID))
                // Adding an episode to a playlist is not an inbox dismissal.
                saveLibraryChanges()
            }
        } catch {
            refreshMessage = "Spellistan kunde inte uppdateras: \\(error.localizedDescription)"
        }
        playlistEpisodeID = nil
    }

    private func detailAction(_ symbol: String, _ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(destructive ? Color.red : PoddyTheme.accent)
                Text(LocalizedStringKey(title))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(destructive ? Color.red : PoddyTheme.secondaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var artwork: some View {
        PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: subscription.artworkURL, size: 112)
    }

    private var artworkFallback: some View {
        ZStack {
            PoddyTheme.subtleSurface
            Image(systemName: "waveform").font(.system(size: 34)).foregroundStyle(PoddyTheme.accent)
        }
    }

    private func episodeArtwork(_ rawURL: String?) -> some View {
        PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: rawURL, size: 58)
    }

    @MainActor private func addToCurrent(_ stored: StoredEpisode) async {
        guard !stored.isInCurrent else { return }
        downloadingIDs.insert(stored.stableID)
        defer { downloadingIDs.remove(stored.stableID) }
        do {
            try PodcastLibraryService.addToCurrent(stored, in: modelContext)
            if let path = stored.downloadedAudioPath, EpisodeDownloadService.hasUsableLocalFile(at: path) {
                refreshMessage = "Tillagt bland aktiva – redan nedladdat"
                return
            }
            if stored.downloadedAudioPath != nil {
                stored.downloadedAudioPath = nil
                stored.downloadedAt = nil
            }
            guard let rawURL = stored.audioURL, let url = URL(string: rawURL) else {
                refreshMessage = "Tillagt bland aktiva, men saknar ljudadress"
                return
            }
            let episodeID = stored.stableID
            guard EpisodeDownloadService.beginDownload(for: episodeID) else { return }
            defer { EpisodeDownloadService.finishDownload(for: episodeID) }
            let localURL = try await EpisodeDownloadService.download(from: url)
            // The user may remove the episode from Aktiva or unsubscribe while
            // the network request is running. Do not attach an orphaned download.
            guard stored.isInCurrent,
                  isStillSubscribed(to: stored) else {
                try? FileManager.default.removeItem(at: localURL)
                return
            }
            try persistDownloadedFile(localURL, for: stored)
            refreshMessage = "Nedladdat och tillagt bland aktiva"
        } catch {
            // Keep the episode active so the user can retry when Wi-Fi is available.
            refreshMessage = "Tillagt bland aktiva. " + error.localizedDescription
        }
    }
    @MainActor private func retryDownload(_ stored: StoredEpisode) async {
        guard let rawURL = stored.audioURL, let url = URL(string: rawURL),
              !downloadingIDs.contains(stored.stableID) else { return }
        downloadingIDs.insert(stored.stableID)
        defer { downloadingIDs.remove(stored.stableID) }
        do {
            guard EpisodeDownloadService.beginDownload(for: stored.stableID) else { return }
            defer { EpisodeDownloadService.finishDownload(for: stored.stableID) }
            let localURL = try await EpisodeDownloadService.download(from: url)
            guard stored.isInCurrent,
                  isStillSubscribed(to: stored) else {
                try? FileManager.default.removeItem(at: localURL)
                return
            }
            try persistDownloadedFile(localURL, for: stored)
            refreshMessage = "Nedladdningen är klar"
        } catch {
            refreshMessage = error.localizedDescription
        }
    }

    /// Commit download metadata before keeping the transferred file. If SwiftData
    /// rejects the save, restore the last durable model state before deleting the
    /// new file so the store can never point at an audio file that was discarded.
    private func persistDownloadedFile(_ localURL: URL, for stored: StoredEpisode) throws {
        let previousPath = stored.downloadedAudioPath
        let previousDate = stored.downloadedAt
        stored.downloadedAudioPath = localURL.path
        stored.downloadedAt = .now
        do {
            try modelContext.save()
        } catch {
            // Preserve unrelated pending changes in the shared model context.
            stored.downloadedAudioPath = previousPath
            stored.downloadedAt = previousDate
            try? FileManager.default.removeItem(at: localURL)
            throw error
        }
    }

    private func isStillSubscribed(to stored: StoredEpisode) -> Bool {
        let feedURL = stored.podcastFeedURL
        let descriptor = FetchDescriptor<PodcastSubscription>(
            predicate: #Predicate { $0.feedURL == feedURL }
        )
        guard let matches = try? modelContext.fetch(descriptor) else { return false }
        return !matches.isEmpty
    }

    private func markPlayed(_ stored: StoredEpisode) {
        stored.isPlayed.toggle()
        if stored.isPlayed {
            stored.isInInbox = false
            stored.isInCurrent = false
            stored.playbackPosition = 0
            // Manual "mark as played" must not delete a listener's offline copy
            // unless this podcast explicitly enables delete-after-listening.
            if subscription.deleteAfterListening {
                markPlayedAndDeleteDownload(stored)
                return
            }
            for item in queuedItems where item.episodeID == stored.stableID {
                modelContext.delete(item)
            }
            normalizeQueuePositions()
        }
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            refreshMessage = "Ändringen kunde inte sparas: \(error.localizedDescription)"
        }
    }

    /// Save library and queue changes before deleting the offline audio file.
    private func removeFromCurrentAndDeleteDownload(_ stored: StoredEpisode) {
        let preserveActiveDownload = EpisodeDownloadService.isActivePlaybackEpisode(stored.stableID)
        let path = stored.downloadedAudioPath
        let date = stored.downloadedAt
        stored.isInInbox = false
        stored.isInCurrent = false
        stored.isAutomaticInboxEpisode = false
        if !preserveActiveDownload {
            stored.downloadedAudioPath = nil
            stored.downloadedAt = nil
        }
        for item in queuedItems where item.episodeID == stored.stableID {
            modelContext.delete(item)
        }
        normalizeQueuePositions()

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            refreshMessage = "Avsnittet kunde inte tas bort: \(error.localizedDescription)"
            return
        }

        if preserveActiveDownload {
            refreshMessage = "Avsnittet togs bort från Aktiva. Ljudfilen behölls eftersom den fortfarande är vald i spelaren."
            return
        }
        guard let path else { return }
        do {
            if FileManager.default.fileExists(atPath: path) {
                try FileManager.default.removeItem(atPath: path)
            }
        } catch {
            stored.downloadedAudioPath = path
            stored.downloadedAt = date
            do {
                try modelContext.save()
                refreshMessage = "Avsnittet togs bort, men ljudfilen kunde inte raderas. Nedladdningen har behållits."
            } catch {
                modelContext.rollback()
                refreshMessage = "Ljudfilen kunde inte raderas och nedladdningsstatus kunde inte återställas: \(error.localizedDescription)"
            }
        }
    }

    /// Apply delete-after-listening only after the played state is safely stored.
    private func markPlayedAndDeleteDownload(_ stored: StoredEpisode) {
        let preserveActiveDownload = EpisodeDownloadService.isActivePlaybackEpisode(stored.stableID)
        let path = stored.downloadedAudioPath
        let date = stored.downloadedAt
        if !preserveActiveDownload {
            stored.downloadedAudioPath = nil
            stored.downloadedAt = nil
        }
        for item in queuedItems where item.episodeID == stored.stableID {
            modelContext.delete(item)
        }
        normalizeQueuePositions()

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            refreshMessage = "Avsnittet kunde inte markeras som lyssnat: \(error.localizedDescription)"
            return
        }

        if preserveActiveDownload {
            refreshMessage = "Avsnittet markerades som lyssnat. Ljudfilen behölls eftersom den fortfarande är vald i spelaren."
            return
        }
        guard let path else { return }
        do {
            if FileManager.default.fileExists(atPath: path) {
                try FileManager.default.removeItem(atPath: path)
            }
        } catch {
            stored.downloadedAudioPath = path
            stored.downloadedAt = date
            do {
                try modelContext.save()
                refreshMessage = "Avsnittet markerades som lyssnat, men ljudfilen kunde inte raderas. Nedladdningen har behållits."
            } catch {
                modelContext.rollback()
                refreshMessage = "Ljudfilen kunde inte raderas och nedladdningsstatus kunde inte återställas: \(error.localizedDescription)"
            }
        }
    }

    private func saveLibraryChanges() {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            refreshMessage = "Ändringen kunde inte sparas: \\(error.localizedDescription)"
        }
    }

    private func hasValidDownload(_ stored: StoredEpisode) -> Bool {
        guard let path = stored.downloadedAudioPath else { return false }
        return EpisodeDownloadService.hasUsableLocalFile(at: path)
    }

    private func normalizeQueuePositions() {
        let remaining = (try? modelContext.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )) ?? []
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
            EpisodeDownloadService.hasUsableLocalFile(at: path) ? URL(fileURLWithPath: path) : nil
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
