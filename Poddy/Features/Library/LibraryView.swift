import SwiftUI
import SwiftData

struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    @State private var showingAddFeed = false
    @State private var isRefreshing = false
    @State private var refreshMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if subscriptions.isEmpty {
                    ContentUnavailableView {
                        Label("Ditt bibliotek", systemImage: "square.grid.2x2")
                    } description: {
                        Text("Lägg till en podcast via dess RSS-adress så samlas dina prenumerationer här.")
                    } actions: {
                        Button("Lägg till podcast") { showingAddFeed = true }
                            .buttonStyle(.borderedProminent)
                            .tint(PoddyTheme.accent)
                    }
                } else {
                    List {
                        ForEach(subscriptions) { subscription in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(subscription.title).font(.headline)
                                    Spacer()
                                    if isRefreshing {
                                        ProgressView().controlSize(.small)
                                    }
                                }
                                Text(subscription.feedURL)
                                    .font(.caption2)
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .lineLimit(1)
                                if let refreshed = subscription.lastRefreshedAt {
                                    Text("Uppdaterad \(refreshed.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption2)
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                            .padding(.vertical, 5)
                        }
                        .onDelete(perform: deleteSubscriptions)
                    }
                    .listStyle(.plain)
                    .refreshable { await refreshAllFeeds() }
                }
            }
            .navigationTitle("Podcasts")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Task { await refreshAllFeeds() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isRefreshing || subscriptions.isEmpty)
                    .accessibilityLabel("Uppdatera podcasts")

                    Button { showingAddFeed = true } label: {
                        Image(systemName: "plus").font(.headline)
                    }
                    .tint(PoddyTheme.accent)
                    .accessibilityLabel("Lägg till podcast")
                }
            }
            .overlay(alignment: .bottom) {
                if let refreshMessage {
                    Text(refreshMessage)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 12)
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

    private func deleteSubscriptions(at offsets: IndexSet) {
        for index in offsets {
            let subscription = subscriptions[index]
            let feedURL = subscription.feedURL

            // Unsubscribing must not erase a listener's saved episodes,
            // queue entries, playback positions, or downloaded media.
            let descriptor = FetchDescriptor<StoredEpisode>(
                predicate: #Predicate { $0.podcastFeedURL == feedURL }
            )
            if let episodes = try? modelContext.fetch(descriptor) {
                episodes.forEach { $0.isInInbox = false }
            }
            modelContext.delete(subscription)
        }
        try? modelContext.save()
    }

    @MainActor
    private func refreshAllFeeds() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        refreshMessage = nil
        defer { isRefreshing = false }

        var updated = 0
        var failed = 0
        let feedURLs = subscriptions.map(\.feedURL)

        for feedURL in feedURLs {
            do {
                let feed = try await loadFeed(from: feedURL)
                try save(feed)
                updated += 1
            } catch {
                failed += 1
            }
        }

        if failed == 0 {
            refreshMessage = updated == 1 ? "Podcasten är uppdaterad" : "\(updated) podcasts uppdaterade"
        } else {
            refreshMessage = "\(updated) uppdaterade · \(failed) kunde inte hämtas"
        }
    }

    @MainActor
    private func save(_ feed: ParsedPodcastFeed) throws {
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
                stableID: stableID,
                podcastFeedURL: feed.id,
                podcastTitle: feed.title,
                title: episode.title
            )
            stored.podcastTitle = feed.title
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
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw RSSFeedError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode) else {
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
            Form {
                Section("RSS-adress") {
                    TextField("https://exempel.se/podcast.rss", text: $feedURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let errorMessage {
                    Text(errorMessage).font(.footnote).foregroundStyle(.red)
                }
                Section {
                    Button {
                        Task { await addFeed() }
                    } label: {
                        HStack {
                            Spacer()
                            if isLoading { ProgressView() }
                            else { Text("Hämta podcast").fontWeight(.semibold) }
                            Spacer()
                        }
                    }
                    .disabled(isLoading || feedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .tint(PoddyTheme.accent)
                }
            }
            .navigationTitle("Lägg till podcast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Avbryt") { dismiss() }
                }
            }
        }
    }

    @MainActor
    private func addFeed() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            try await onAdd(feedURL)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
