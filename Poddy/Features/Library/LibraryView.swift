import SwiftUI

struct LibraryView: View {
    @State private var feeds: [ParsedPodcastFeed] = []
    @State private var showingAddFeed = false

    var body: some View {
        NavigationStack {
            Group {
                if feeds.isEmpty {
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
                    List(feeds) { feed in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(feed.title).font(.headline)
                            Text("\(feed.episodes.count) avsnitt")
                                .font(.caption)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        .padding(.vertical, 5)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Podcasts")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAddFeed = true } label: {
                        Image(systemName: "plus")
                            .font(.headline)
                    }
                    .tint(PoddyTheme.accent)
                    .accessibilityLabel("Lägg till podcast")
                }
            }
            .sheet(isPresented: $showingAddFeed) {
                AddPodcastView { feedURL in
                    let feed = try await loadFeed(from: feedURL)
                    if !feeds.contains(where: { $0.id == feed.id }) {
                        feeds.append(feed)
                    }
                }
            }
        }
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
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Section {
                    Button {
                        Task { await addFeed() }
                    } label: {
                        HStack {
                            Spacer()
                            if isLoading {
                                ProgressView()
                            } else {
                                Text("Hämta podcast")
                                    .fontWeight(.semibold)
                            }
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
