import SwiftUI
import SwiftData

struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    @State private var showingAddFeed = false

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
                                Text(subscription.title).font(.headline)
                                Text(subscription.feedURL)
                                    .font(.caption2)
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 5)
                        }
                        .onDelete(perform: deleteSubscriptions)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Podcasts")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAddFeed = true } label: {
                        Image(systemName: "plus").font(.headline)
                    }
                    .tint(PoddyTheme.accent)
                    .accessibilityLabel("Lägg till podcast")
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
            modelContext.delete(subscription)
            let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.podcastFeedURL == feedURL })
            if let episodes = try? modelContext.fetch(descriptor) {
                episodes.forEach(modelContext.delete)
            }
        }
        try? modelContext.save()
    }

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
