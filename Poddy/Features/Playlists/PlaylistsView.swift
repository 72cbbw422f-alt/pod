import SwiftUI
import SwiftData

struct PlaylistsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastPlaylist.sortOrder) private var playlists: [PodcastPlaylist]
    @State private var showingCreate = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Dina listor")
                                .font(PoddyTheme.titleFont(32))
                                .foregroundStyle(PoddyTheme.ink)
                            Text("Samla avsnitt precis som du vill.")
                                .font(.subheadline)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Spacer()
                        Button { showingCreate = true } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(PoddyTheme.accent, in: Circle())
                        }
                        .accessibilityLabel("Skapa spellista")
                    }
                    .padding(.top, 12)

                    if playlists.isEmpty {
                        PoddyEmptyState(
                            symbol: "music.note.list",
                            title: "Skapa din första lista",
                            message: "Gör egna samlingar för exempelvis nyheter, dokumentärer eller avsnitt du vill lyssna på senare.",
                            actionTitle: "Skapa spellista",
                            action: { showingCreate = true }
                        )
                    } else {
                        LazyVStack(spacing: 11) {
                            ForEach(playlists) { playlist in
                                NavigationLink {
                                    PlaylistDetailView(playlist: playlist)
                                } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: playlist.symbol)
                                            .font(.system(size: 22, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.turquoise)
                                            .frame(width: 58, height: 58)
                                            .background(PoddyTheme.turquoiseSoft, in: RoundedRectangle(cornerRadius: 16))
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(playlist.name)
                                                .font(.system(size: 16, weight: .semibold))
                                                .foregroundStyle(PoddyTheme.ink)
                                            PlaylistCountLabel(playlistID: playlist.id)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.secondaryInk)
                                    }
                                    .padding(13)
                                    .poddyCard()
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        delete(playlist)
                                    } label: {
                                        Label("Radera lista", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingCreate) {
                NavigationStack {
                    Form {
                        Section("Namn på listan") {
                            TextField("Exempelvis Dokumentärer", text: $newName)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(PoddyTheme.canvas)
                    .navigationTitle("Ny spellista")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Avbryt") { showingCreate = false; newName = "" }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Skapa") { createPlaylist() }
                                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }

    private func createPlaylist() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        modelContext.insert(PodcastPlaylist(name: name, sortOrder: playlists.count))
        try? modelContext.save()
        newName = ""
        showingCreate = false
    }

    private func delete(_ playlist: PodcastPlaylist) {
        let id = playlist.id
        let descriptor = FetchDescriptor<PlaylistEpisode>(predicate: #Predicate { $0.playlistID == id })
        for item in (try? modelContext.fetch(descriptor)) ?? [] { modelContext.delete(item) }
        modelContext.delete(playlist)
        try? modelContext.save()
    }
}

private struct PlaylistCountLabel: View {
    @Environment(\.modelContext) private var modelContext
    let playlistID: UUID
    @Query private var allMemberships: [PlaylistEpisode]

    var body: some View {
        Text("\(allMemberships.filter { $0.playlistID == playlistID }.count) avsnitt")
            .font(.caption)
            .foregroundStyle(PoddyTheme.secondaryInk)
    }
}

private struct PlaylistDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var allEpisodes: [StoredEpisode]
    @Query private var allMemberships: [PlaylistEpisode]
    let playlist: PodcastPlaylist
    @State private var showingAddEpisodes = false

    private var memberships: [PlaylistEpisode] {
        allMemberships.filter { $0.playlistID == playlist.id }
    }
    private var episodes: [StoredEpisode] {
        let ids = Set(memberships.map(\.episodeID))
        return allEpisodes.filter { ids.contains($0.stableID) }
    }

    var body: some View {
        List {
            if episodes.isEmpty {
                ContentUnavailableView(
                    "Listan är tom",
                    systemImage: "music.note.list",
                    description: Text("Lägg till avsnitt från ditt bibliotek.")
                )
            } else {
                ForEach(episodes) { episode in
                    HStack(spacing: 12) {
                        PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: episode.artworkURL, size: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(episode.title).font(.subheadline.weight(.semibold)).foregroundStyle(PoddyTheme.ink).lineLimit(2)
                            Text(episode.podcastTitle).font(.caption).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                        }
                        Spacer()
                        Button(role: .destructive) { remove(episode) } label: {
                            Image(systemName: "minus.circle")
                        }
                    }
                    .listRowBackground(PoddyTheme.surface)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(PoddyTheme.canvas)
        .navigationTitle(playlist.name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingAddEpisodes = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Lägg till avsnitt")
            }
        }
        .sheet(isPresented: $showingAddEpisodes) {
            NavigationStack {
                List {
                    ForEach(allEpisodes.sorted { $0.firstSeenAt > $1.firstSeenAt }) { episode in
                        let isIncluded = memberships.contains { $0.episodeID == episode.stableID }
                        Button { toggle(episode, included: isIncluded) } label: {
                            HStack(spacing: 12) {
                                PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: episode.artworkURL, size: 48)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(episode.title).foregroundStyle(PoddyTheme.ink).lineLimit(2)
                                    Text(episode.podcastTitle).font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                Spacer()
                                Image(systemName: isIncluded ? "checkmark.circle.fill" : "plus.circle")
                                    .foregroundStyle(isIncluded ? PoddyTheme.turquoise : PoddyTheme.secondaryInk)
                            }
                        }
                        .listRowBackground(PoddyTheme.surface)
                    }
                }
                .scrollContentBackground(.hidden)
                .background(PoddyTheme.canvas)
                .navigationTitle("Lägg till avsnitt")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Klar") { showingAddEpisodes = false }
                    }
                }
            }
        }
    }

    private func toggle(_ episode: StoredEpisode, included: Bool) {
        if included {
            if let item = memberships.first(where: { $0.episodeID == episode.stableID }) {
                modelContext.delete(item)
            }
        } else {
            modelContext.insert(PlaylistEpisode(playlistID: playlist.id, episodeID: episode.stableID))
        }
        try? modelContext.save()
    }

    private func remove(_ episode: StoredEpisode) {
        if let item = memberships.first(where: { $0.episodeID == episode.stableID }) {
            modelContext.delete(item)
            try? modelContext.save()
        }
    }
}
