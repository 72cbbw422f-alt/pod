import SwiftUI
import SwiftData

struct LibraryView: View {
    let onPlay: (Episode) -> Void
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    @State private var showingAddFeed = false
    @State private var isRefreshing = false
    @State private var refreshMessage: String?
    @State private var searchText = ""
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Ditt bibliotek").font(PoddyTheme.titleFont(30)).foregroundStyle(PoddyTheme.ink)
                            Text("\(subscriptions.count) poddar").font(.subheadline).foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Spacer()
                        Button { Task { await refreshAllFeeds() } } label: {
                            Image(systemName: "arrow.clockwise").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(PoddyTheme.ink).frame(width: 42, height: 42).background(.white, in: Circle())
                        }.disabled(isRefreshing || subscriptions.isEmpty)
                    }
                    if !subscriptions.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundStyle(PoddyTheme.secondaryInk)
                            TextField("Sök i dina poddar", text: $searchText)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .foregroundStyle(PoddyTheme.ink)
                            if !searchText.isEmpty {
                                Button { searchText = "" } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(PoddyTheme.secondaryInk)
                                }.accessibilityLabel("Rensa sökning")
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 15))
                    }
                    if subscriptions.isEmpty {
                        ContentUnavailableView {
                            Label("Ditt bibliotek", systemImage: "books.vertical")
                        } description: {
                            Text("Lägg till dina favoritpoddar så samlas de här.")
                        } actions: {
                            Button("Lägg till podcast") { showingAddFeed = true }.buttonStyle(.borderedProminent).tint(PoddyTheme.accent)
                        }.frame(maxWidth: .infinity, minHeight: 300)
                    } else {
                        if filteredSubscriptions.isEmpty {
                            ContentUnavailableView.search(text: searchText)
                                .frame(maxWidth: .infinity, minHeight: 220)
                        } else {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(filteredSubscriptions) { subscription in
                                VStack(alignment: .leading, spacing: 9) {
                                    ZStack(alignment: .topTrailing) {
                                        RoundedRectangle(cornerRadius: 16).fill(PoddyTheme.subtleSurface)
                                        if let raw = subscription.artworkURL, let url = URL(string: raw) {
                                            AsyncImage(url: url) { phase in
                                                if let image = phase.image { image.resizable().scaledToFill() }
                                                else { artworkPlaceholder }
                                            }.clipShape(RoundedRectangle(cornerRadius: 16))
                                        } else { artworkPlaceholder }
                                        Text("\(episodeCount(for: subscription)) avsnitt")
                                            .font(.caption2.weight(.bold)).foregroundStyle(.white)
                                            .padding(.horizontal, 9).padding(.vertical, 6)
                                            .background(.black.opacity(0.68), in: Capsule()).padding(9)
                                    }
                                    .aspectRatio(1, contentMode: .fit)
                                    Text(subscription.title).font(.subheadline.weight(.semibold))
                                        .foregroundStyle(PoddyTheme.ink).lineLimit(2)
                                    if !subscription.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Text(subscription.summary).font(.caption)
                                            .foregroundStyle(PoddyTheme.secondaryInk).lineLimit(2)
                                    }
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.clockwise")
                                        if let date = subscription.lastRefreshedAt {
                                            Text(date.formatted(date: .omitted, time: .shortened))
                                        } else { Text("Inte uppdaterad ännu") }
                                    }
                                    .font(.caption2).foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(10).poddyCard()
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
                    if let refreshMessage {
                        Text(refreshMessage).font(.footnote.weight(.medium)).foregroundStyle(PoddyTheme.secondaryInk)
                    }
                }.padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 28)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        PlaylistsView(onPlay: onPlay)
                    } label: {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(PoddyTheme.turquoise)
                    }
                    .accessibilityLabel("Egna spellistor")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAddFeed = true } label: {
                        Image(systemName: "plus").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white).frame(width: 36, height: 36).background(PoddyTheme.accent, in: Circle())
                    }
                }
            }
            .sheet(isPresented: $showingAddFeed) {
                AddPodcastView { feedURL in
                    try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
                }
            }
        }
    }

    private func episodeCount(for subscription: PodcastSubscription) -> Int {
        allEpisodes.filter { $0.podcastFeedURL == subscription.feedURL }.count
    }

    private var filteredSubscriptions: [PodcastSubscription] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return subscriptions }
        return subscriptions.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private var artworkPlaceholder: some View {
        Image(systemName: "waveform").font(.system(size: 34, weight: .light))
            .foregroundStyle(PoddyTheme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func unsubscribe(_ subscription: PodcastSubscription) {
        let feedURL = subscription.feedURL
        let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.podcastFeedURL == feedURL })
        if let episodes = try? modelContext.fetch(descriptor) { episodes.forEach { $0.isInInbox = false } }
        modelContext.delete(subscription)
        try? modelContext.save()
    }

    @MainActor private func refresh(feedURL: String) async {
        do {
            try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
            refreshMessage = "Podcasten är uppdaterad"
        } catch { refreshMessage = "Kunde inte uppdatera podcasten" }
    }

    @MainActor private func refreshAllFeeds() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        var updated = 0
        var failed = 0
        for feedURL in subscriptions.map(\.feedURL) {
            do {
                try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
                updated += 1
            } catch { failed += 1 }
        }
        refreshMessage = failed == 0 ? "\(updated) poddar uppdaterade" : "\(updated) uppdaterade · \(failed) misslyckades"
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
    }

    @MainActor private func addFeed() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do { try await onAdd(feedURL); dismiss() }
        catch { errorMessage = error.localizedDescription }
    }
}
