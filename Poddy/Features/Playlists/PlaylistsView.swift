import SwiftUI
import SwiftData

struct PlaylistsView: View {
    let onPlay: (Episode) -> Void
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastPlaylist.sortOrder) private var playlists: [PodcastPlaylist]
    @State private var showingCreate = false
    @State private var newName = ""
    @State private var editingPlaylist: PodcastPlaylist?
    @State private var editedName = ""
    @State private var persistenceError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("DITT EGET URVAL")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.3)
                            .foregroundStyle(PoddyTheme.accent)
                        HStack(alignment: .center, spacing: 12) {
                            PoddyMascotView(pose: .library, size: 72)
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Dina listor")
                                    .font(PoddyTheme.titleFont(32))
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("Samla avsnitt precis som du vill.")
                                    .font(.subheadline)
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            Spacer(minLength: 8)
                            Button { showingCreate = true } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(PoddyTheme.accent, in: Circle())
                            }
                            .accessibilityLabel("Skapa spellista")
                        }
                    }
                    .padding(.top, 14)

                    if playlists.isEmpty {
                        PoddyEmptyState(
                            symbol: "music.note.list",
                            title: "Skapa din första lista",
                            message: "Gör egna samlingar för exempelvis nyheter, dokumentärer eller avsnitt du vill lyssna på senare.",
                            actionTitle: "Skapa spellista",
                            action: { showingCreate = true }
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("\(playlists.count) LISTOR")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.2)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                            LazyVStack(spacing: 0) {
                            ForEach(playlists) { playlist in
                                NavigationLink {
                                    PlaylistDetailView(playlist: playlist, onPlay: onPlay)
                                } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: playlist.symbol)
                                            .font(.system(size: 22, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.turquoise)
                                            .frame(width: 58, height: 58)
                                            .background(PoddyTheme.turquoiseSoft, in: RoundedRectangle(cornerRadius: 17))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 17)
                                                    .stroke(PoddyTheme.separator.opacity(0.7), lineWidth: 0.8)
                                            }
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
                                    .padding(.vertical, 15)
                                    .contentShape(Rectangle())
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(PoddyTheme.separator).frame(height: 1)
                                    }
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        editingPlaylist = playlist
                                        editedName = playlist.name
                                    } label: {
                                        Label("Byt namn", systemImage: "pencil")
                                    }
                                    if playlist.sortOrder > 0 {
                                        Button { move(playlist, by: -1) } label: {
                                            Label("Flytta upp", systemImage: "arrow.up")
                                        }
                                    }
                                    if playlist.sortOrder < playlists.count - 1 {
                                        Button { move(playlist, by: 1) } label: {
                                            Label("Flytta ned", systemImage: "arrow.down")
                                        }
                                    }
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
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .alert("Spellistan kunde inte sparas", isPresented: Binding(
                get: { persistenceError != nil },
                set: { if !$0 { persistenceError = nil } }
            )) {
                Button("OK", role: .cancel) { persistenceError = nil }
            } message: {
                Text(persistenceError ?? "Försök igen.")
            }
            .tint(PoddyTheme.accent)
            .sheet(item: $editingPlaylist) { playlist in
                NavigationStack {
                    Form {
                        Section("Namn på listan") {
                            TextField("Spellistans namn", text: $editedName)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(PoddyTheme.canvas)
                    .navigationTitle("Byt namn")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Avbryt") { editingPlaylist = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Spara") { rename(playlist) }
                                .disabled(editedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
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
        guard saveChanges() else { return }
        newName = ""
        showingCreate = false
    }

    private func rename(_ playlist: PodcastPlaylist) {
        let name = editedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        playlist.name = name
        guard saveChanges() else { return }
        editingPlaylist = nil
    }

    private func move(_ playlist: PodcastPlaylist, by offset: Int) {
        let ordered = playlists.sorted { $0.sortOrder < $1.sortOrder }
        guard let index = ordered.firstIndex(where: { $0.id == playlist.id }) else { return }
        let destination = index + offset
        guard ordered.indices.contains(destination) else { return }
        let other = ordered[destination]
        let oldOrder = playlist.sortOrder
        playlist.sortOrder = other.sortOrder
        other.sortOrder = oldOrder
        _ = saveChanges()
    }

    private func delete(_ playlist: PodcastPlaylist) {
        let id = playlist.id
        let descriptor = FetchDescriptor<PlaylistEpisode>(predicate: #Predicate { $0.playlistID == id })
        do {
            let memberships = try modelContext.fetch(descriptor)
            for item in memberships { modelContext.delete(item) }
            modelContext.delete(playlist)
            _ = saveChanges()
        } catch {
            persistenceError = error.localizedDescription
        }
    }

    @discardableResult
    private func saveChanges() -> Bool {
        do {
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback()
            persistenceError = error.localizedDescription
            return false
        }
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
    @Query private var queuedItems: [QueuedEpisode]
    let playlist: PodcastPlaylist
    let onPlay: (Episode) -> Void
    @State private var showingAddEpisodes = false
    @State private var persistenceError: String?

    private var memberships: [PlaylistEpisode] {
        allMemberships.filter { $0.playlistID == playlist.id }
    }
    private var episodes: [StoredEpisode] {
        let orderedIDs = memberships.sorted { $0.addedAt < $1.addedAt }.map(\.episodeID)
        return orderedIDs.compactMap { id in allEpisodes.first { $0.stableID == id } }
    }

    var body: some View {
        List {
            Section {
                if episodes.isEmpty {
                    PoddyEmptyState(
                        symbol: "music.note.list",
                        title: "Listan är tom",
                        message: "Lägg till avsnitt från ditt bibliotek."
                    )
                    .listRowBackground(PoddyTheme.canvas)
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(episodes) { episode in
                    HStack(spacing: 12) {
                        PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: episode.artworkURL, size: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(episode.title).font(.subheadline.weight(.semibold)).foregroundStyle(PoddyTheme.ink).lineLimit(2)
                            Text(episode.podcastTitle).font(.caption).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                        }
                        Spacer()
                        Button { onPlay(makeEpisode(episode)) } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(PoddyTheme.ink)
                                .frame(width: 34, height: 34)
                                .background(PoddyTheme.canvas, in: Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Spela avsnitt")
                        .disabled(makeEpisode(episode).audioURL == nil)
                        Button { addToQueue(episode) } label: {
                            Image(systemName: isQueued(episode) ? "checkmark.circle.fill" : "text.line.first.and.arrowtriangle.forward")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(isQueued(episode) ? PoddyTheme.turquoise : PoddyTheme.accent)
                                .frame(width: 34, height: 34)
                                .background(PoddyTheme.canvas, in: Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(isQueued(episode) ? "Redan i kön" : "Lägg i kön")
                        .disabled(isQueued(episode) || !canQueue(episode))
                        Button(role: .destructive) { remove(episode) } label: {
                            Image(systemName: "minus.circle")
                                .font(.system(size: 16, weight: .medium))
                                .frame(width: 34, height: 34)
                                .background(PoddyTheme.canvas, in: Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Ta bort från listan")
                    }
                    .padding(.vertical, 5)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(PoddyTheme.separator)
                            .frame(height: 1)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16))
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("DIN SPELLISTA")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.accent)
                    Text("\(episodes.count) avsnitt")
                        .font(PoddyTheme.titleFont(24))
                        .foregroundStyle(PoddyTheme.ink)
                }
                .textCase(nil)
                .padding(.top, 8)
                .padding(.bottom, 5)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PoddyTheme.canvas)
        .alert("Ändringen kunde inte sparas", isPresented: Binding(
            get: { persistenceError != nil },
            set: { if !$0 { persistenceError = nil } }
        )) {
            Button("OK", role: .cancel) { persistenceError = nil }
        } message: {
            Text(persistenceError ?? "Försök igen.")
        }
        .navigationTitle(playlist.name)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    PoddyMascotView(pose: .library, size: 58)
                    Text(playlist.name).font(.headline).lineLimit(1)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !episodes.isEmpty {
                    Button { addAllToQueue() } label: {
                        Image(systemName: "text.badge.plus")
                    }
                    .accessibilityLabel("Lägg aktiva avsnitt i kön")
                    .disabled(!episodes.contains(where: canQueue))
                }
                Button { showingAddEpisodes = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Lägg till avsnitt")
            }
        }
        .sheet(isPresented: $showingAddEpisodes) {
            NavigationStack {
                List {
                    Section {
                        ForEach(allEpisodes.sorted { $0.firstSeenAt > $1.firstSeenAt }) { episode in
                            let isIncluded = memberships.contains { $0.episodeID == episode.stableID }
                            Button { toggle(episode, included: isIncluded) } label: {
                                HStack(spacing: 12) {
                                    PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: episode.artworkURL, size: 48)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(episode.title)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.ink)
                                            .lineLimit(2)
                                        Text(episode.podcastTitle)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(PoddyTheme.secondaryInk)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: isIncluded ? "checkmark.circle.fill" : "plus.circle")
                                        .font(.system(size: 20, weight: .medium))
                                        .foregroundStyle(isIncluded ? PoddyTheme.turquoise : PoddyTheme.secondaryInk)
                                }
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("VÄLJ FRÅN BIBLIOTEKET")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.2)
                                .foregroundStyle(PoddyTheme.accent)
                            Text("Markera avsnitt att lägga till")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        .textCase(nil)
                        .padding(.top, 8)
                        .padding(.bottom, 5)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(PoddyTheme.canvas)
                .tint(PoddyTheme.accent)
                .navigationTitle("Lägg till avsnitt")
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 8) {
                            PoddyMascotView(pose: .library, size: 54)
                            Text("Lägg till avsnitt").font(.headline)
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Klar") { showingAddEpisodes = false }
                    }
                }
            }
        }
    }

    private func saveChanges() {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            persistenceError = error.localizedDescription
        }
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath, EpisodeDownloadService.hasUsableLocalFile(at: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        Episode(
            persistentID: stored.stableID,
            podcast: stored.podcastTitle,
            title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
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

    private func canQueue(_ episode: StoredEpisode) -> Bool {
        episode.isInCurrent && !episode.isPlayed
    }

    private func isQueued(_ episode: StoredEpisode) -> Bool {
        queuedItems.contains { $0.episodeID == episode.stableID }
    }

    private func addToQueue(_ episode: StoredEpisode) {
        guard canQueue(episode), !isQueued(episode) else { return }
        let nextPosition = (queuedItems.map(\.position).max() ?? -1) + 1
        modelContext.insert(QueuedEpisode(episodeID: episode.stableID, position: nextPosition))
        saveChanges()
    }

    private func addAllToQueue() {
        var nextPosition = (queuedItems.map(\.position).max() ?? -1) + 1
        let queuedIDs = Set(queuedItems.map(\.episodeID))
        for episode in episodes where canQueue(episode) && !queuedIDs.contains(episode.stableID) {
            modelContext.insert(QueuedEpisode(episodeID: episode.stableID, position: nextPosition))
            nextPosition += 1
        }
        saveChanges()
    }

    private func toggle(_ episode: StoredEpisode, included: Bool) {
        if included {
            if let item = memberships.first(where: { $0.episodeID == episode.stableID }) {
                modelContext.delete(item)
            }
        } else {
            modelContext.insert(PlaylistEpisode(playlistID: playlist.id, episodeID: episode.stableID))
        }
        saveChanges()
    }

    private func remove(_ episode: StoredEpisode) {
        if let item = memberships.first(where: { $0.episodeID == episode.stableID }) {
            modelContext.delete(item)
            saveChanges()
        }
    }
}
