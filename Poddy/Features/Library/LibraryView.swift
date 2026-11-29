import SwiftUI
import SwiftData

struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    @State private var showingAddFeed = false
    @State private var isRefreshing = false
    @State private var refreshMessage: String?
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
                    if subscriptions.isEmpty {
                        ContentUnavailableView {
                            Label("Ditt bibliotek", systemImage: "books.vertical")
                        } description: {
                            Text("Lägg till dina favoritpoddar så samlas de här.")
                        } actions: {
                            Button("Lägg till podcast") { showingAddFeed = true }.buttonStyle(.borderedProminent).tint(PoddyTheme.accent)
                        }.frame(maxWidth: .infinity, minHeight: 300)
                    } else {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(subscriptions) { subscription in
                                VStack(alignment: .leading, spacing: 9) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 16).fill(PoddyTheme.subtleSurface)
                                        if let raw = subscription.artworkURL, let url = URL(string: raw) {
                                            AsyncImage(url: url) { phase in
                                                if let image = phase.image { image.resizable().scaledToFill() }
                                                else { artworkPlaceholder }
                                            }.clipShape(RoundedRectangle(cornerRadius: 16))
                                        } else { artworkPlaceholder }
                                    }.aspectRatio(1, contentMode: .fit)
                                    Text(subscription.title).font(.subheadline.weight(.semibold))
                                        .foregroundStyle(PoddyTheme.ink).lineLimit(2)
                                    if let date = subscription.lastRefreshedAt {
                                        Text("Uppdaterad \(date.formatted(date: .omitted, time: .shortened))")
                                            .font(.caption2).foregroundStyle(PoddyTheme.secondaryInk)
                                    }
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
                    if let refreshMessage {
                        Text(refreshMessage).font(.footnote.weight(.medium)).foregroundStyle(PoddyTheme.secondaryInk)
                    }
                }.padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 28)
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
                    let feed = try await loadFeed(from: feedURL)
                    try save(feed)
                }
            }
        }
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
            let feed = try await loadFeed(from: feedURL)
            try save(feed)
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
                let feed = try await loadFeed(from: feedURL)
                try save(feed)
                updated += 1
            } catch { failed += 1 }
        }
        refreshMessage = failed == 0 ? "\(updated) poddar uppdaterade" : "\(updated) uppdaterade · \(failed) misslyckades"
    }

    @MainActor private func save(_ feed: ParsedPodcastFeed) throws {
        let feedURL = feed.id
        let descriptor = FetchDescriptor<PodcastSubscription>(predicate: #Predicate { $0.feedURL == feedURL })
        let subscription = try modelContext.fetch(descriptor).first ?? PodcastSubscription(feedURL: feedURL, title: feed.title)
        subscription.title = feed.title
        subscription.summary = feed.summary
        subscription.artworkURL = feed.artworkURL?.absoluteString
        subscription.lastRefreshedAt = .now
        if subscription.modelContext == nil { modelContext.insert(subscription) }
        for episode in feed.episodes {
            let stableID = "\(feed.id)#\(episode.id)"
            let episodeDescriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == stableID })
            let stored = try modelContext.fetch(episodeDescriptor).first ?? StoredEpisode(
                stableID: stableID, podcastFeedURL: feed.id, podcastTitle: feed.title, artworkURL: feed.artworkURL?.absoluteString, title: episode.title
            )
            stored.podcastTitle = feed.title
            stored.artworkURL = feed.artworkURL?.absoluteString
            stored.title = episode.title
            stored.summary = episode.summary
            stored.audioURL = episode.audioURL?.absoluteString
            stored.chapterURL = episode.chapterURL?.absoluteString
            stored.publishedAt = episode.publishedAt
            stored.duration = episode.duration
            if stored.modelContext == nil { modelContext.insert(stored) }
        }
        try modelContext.save()
    }

    private func loadFeed(from rawValue: String) async throws -> ParsedPodcastFeed {
        guard let url = URL(string: rawValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw RSSFeedError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw RSSFeedError.invalidResponse
        }
        return try RSSFeedParser(feedURL: url).parse(data: data)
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
