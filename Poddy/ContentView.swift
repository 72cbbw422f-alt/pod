import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var selectedEpisode: Episode?
    @State private var selectedTab = 0
    @State private var showingPlayer = false
    @State private var lastSavedPosition: TimeInterval = 0
    @StateObject private var playback = AudioPlaybackController()

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(onPlay: play)
                .tabItem { Label("Hem", systemImage: "house") }
                .tag(0)
            DiscoverView(onAddPodcast: addPodcastFromDirectory)
                .tabItem { Label("Upptäck", systemImage: "safari") }
                .tag(1)
            LibraryView(onPlay: play)
                .tabItem { Label("Bibliotek", systemImage: "square.grid.2x2") }
                .tag(2)
            QueueView(onPlay: play)
                .tabItem { Label("Spelkö", systemImage: "text.line.first.and.arrowtriangle.forward") }
                .tag(3)
            MoreView(onPlay: play)
                .tabItem { Label("Mer", systemImage: "ellipsis") }
                .tag(4)
        }
        .tint(PoddyTheme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selectedEpisode {
                MiniPlayerView(episode: selectedEpisode, playback: playback, onOpen: { showingPlayer = true })
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
                    .background(.regularMaterial)
            }
        }
        .fullScreenCover(isPresented: $showingPlayer) {
            if let selectedEpisode {
                NowPlayingView(episode: selectedEpisode, playback: playback)
            }
        }
        .onChange(of: playback.currentTime) { _, time in persistPlaybackPosition(time, force: false) }
        .onChange(of: playback.isPlaying) { _, isPlaying in
            if !isPlaying { persistPlaybackPosition(playback.currentTime, force: true) }
        }
        .onChange(of: playback.playbackFinishedCount) { _, _ in
            persistPlaybackPosition(playback.currentTime, force: true)
            markCurrentEpisodePlayed()
            playNextQueuedEpisode()
        }
    }

    @MainActor private func addPodcastFromDirectory(_ feedURL: String) async throws {
        try await PodcastLibraryService.addOrRefresh(from: feedURL, in: modelContext)
    }

    private func play(_ episode: Episode) {
        guard let url = episode.audioURL else { return }
        selectedEpisode = episode
        removeFromQueue(episode)
        let startAt = storedEpisode(for: episode)?.playbackPosition ?? 0
        lastSavedPosition = startAt
        playback.load(url: url, title: episode.title, artist: episode.podcast, startAt: startAt)
    }

    private func removeFromQueue(_ episode: Episode) {
        guard let persistentID = episode.persistentID else { return }
        let descriptor = FetchDescriptor<QueuedEpisode>(predicate: #Predicate { $0.episodeID == persistentID })
        if let queued = try? modelContext.fetch(descriptor).first {
            modelContext.delete(queued)
            try? modelContext.save()
        }
    }

    private func markCurrentEpisodePlayed() {
        guard let episode = selectedEpisode, let stored = storedEpisode(for: episode) else { return }
        stored.isPlayed = true
        stored.isInInbox = false
        stored.playbackPosition = 0
        try? modelContext.save()
    }

    private func playNextQueuedEpisode() {
        let descriptor = FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\QueuedEpisode.position, order: .forward)])
        while let next = (try? modelContext.fetch(descriptor))?.first {
            let episodeID = next.episodeID
            modelContext.delete(next)
            try? modelContext.save()
            let episodeDescriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == episodeID })
            guard let stored = try? modelContext.fetch(episodeDescriptor).first else { continue }
            let episode = makeEpisode(stored)
            guard episode.audioURL != nil else { continue }
            play(episode)
            return
        }
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        Episode(
            persistentID: stored.stableID, podcast: stored.podcastTitle, title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0, artworkSymbol: "waveform", artworkTint: "orange",
            audioURL: localAudioURL(for: stored) ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed, isSaved: stored.isSaved, isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }

    private func storedEpisode(for episode: Episode) -> StoredEpisode? {
        guard let persistentID = episode.persistentID else { return nil }
        let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == persistentID })
        return try? modelContext.fetch(descriptor).first
    }

    private func persistPlaybackPosition(_ time: TimeInterval, force: Bool) {
        guard force || abs(time - lastSavedPosition) >= 5 else { return }
        guard let episode = selectedEpisode, let stored = storedEpisode(for: episode) else { return }
        stored.playbackPosition = max(0, time)
        lastSavedPosition = time
        try? modelContext.save()
    }
}



private struct HomeView: View {
    let onPlay: (Episode) -> Void
    @Query(sort: \StoredEpisode.firstSeenAt, order: .reverse) private var allEpisodes: [StoredEpisode]
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    @Query(sort: \QueuedEpisode.position, order: .forward) private var queue: [QueuedEpisode]

    private var inbox: [StoredEpisode] {
        allEpisodes.filter { $0.isInInbox && !$0.isPlayed }
    }
    private var inProgress: [StoredEpisode] {
        allEpisodes.filter { !$0.isPlayed && $0.playbackPosition > 5 }
            .sorted { $0.firstSeenAt > $1.firstSeenAt }
    }
    private var queuedNext: StoredEpisode? {
        guard let nextID = queue.first?.episodeID else { return nil }
        return allEpisodes.first { $0.stableID == nextID }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 7) {
                            Circle().fill(PoddyTheme.turquoise).frame(width: 7, height: 7)
                            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Text("Vad vill du lyssna på?")
                            .font(PoddyTheme.titleFont(34))
                            .tracking(-1.0)
                            .foregroundStyle(PoddyTheme.ink)
                        Text("Dina poddar. Ditt tempo.")
                            .font(.subheadline)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(.top, 18)

                    HStack(spacing: 10) {
                        NavigationLink {
                            InboxView(onPlay: onPlay)
                        } label: {
                            overviewCard(title: "Inkorg", value: "\(inbox.count)", detail: "Nya avsnitt", symbol: "tray", tint: PoddyTheme.accent)
                        }
                        NavigationLink {
                            QueueView(onPlay: onPlay)
                        } label: {
                            overviewCard(title: "Spelkö", value: "\(queue.count)", detail: "Att lyssna på", symbol: "text.line.first.and.arrowtriangle.forward", tint: PoddyTheme.turquoise)
                        }
                    }
                    .buttonStyle(.plain)

                    if let next = queuedNext {
                        VStack(alignment: .leading, spacing: 11) {
                            sectionHeading("NÄST PÅ TUR")
                            Button { onPlay(makeEpisode(next)) } label: {
                                episodeCard(next, eyebrow: "FORTSÄTT MED KÖN")
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !inProgress.isEmpty {
                        VStack(alignment: .leading, spacing: 11) {
                            sectionHeading("FORTSÄTT LYSSNA")
                            ForEach(inProgress.prefix(3)) { stored in
                                Button { onPlay(makeEpisode(stored)) } label: {
                                    HStack(spacing: 12) {
                                        artwork(for: stored)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(stored.title).font(.subheadline.weight(.semibold))
                                                .foregroundStyle(PoddyTheme.ink).lineLimit(2)
                                            Text(stored.podcastTitle).font(.caption)
                                                .foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                                            if let duration = stored.duration, duration > 0 {
                                                ProgressView(value: min(1, stored.playbackPosition / duration))
                                                    .tint(PoddyTheme.turquoise)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "play.circle.fill")
                                            .font(.title2).foregroundStyle(PoddyTheme.accent)
                                    }
                                    .padding(11)
                                    .poddyCard()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            sectionHeading("SENASTE NYTT")
                            Spacer()
                            NavigationLink("Visa inkorg") { InboxView(onPlay: onPlay) }
                                .font(.caption.weight(.semibold)).foregroundStyle(PoddyTheme.turquoise)
                        }
                        if inbox.isEmpty {
                            PoddyEmptyState(symbol: "tray", title: "Lugnt i inkorgen", message: "Nya avsnitt från dina poddar dyker upp här.")
                        } else {
                            ForEach(inbox.prefix(3)) { stored in
                                Button { onPlay(makeEpisode(stored)) } label: {
                                    episodeCard(stored, eyebrow: stored.podcastTitle)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack(spacing: 12) {
                        Image(systemName: "mic.fill")
                            .font(.title2).foregroundStyle(PoddyTheme.turquoise)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(subscriptions.count) poddar i biblioteket")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(PoddyTheme.ink)
                            Text("Hitta nästa favorit eller utforska dina prenumerationer.")
                                .font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Spacer()
                    }
                    .padding(14).poddyCard()
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title).font(.caption.weight(.bold)).tracking(1.1).foregroundStyle(PoddyTheme.secondaryInk)
    }

    private func overviewCard(title: String, value: String, detail: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(tint)
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(PoddyTheme.secondaryInk.opacity(0.75))
            }
            Text(value).font(.system(size: 31, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(PoddyTheme.ink)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(PoddyTheme.ink)
            Text(detail).font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .frame(minHeight: 132, alignment: .leading)
        .poddyCard()
    }

    private func episodeCard(_ stored: StoredEpisode, eyebrow: String) -> some View {
        HStack(spacing: 13) {
            artwork(for: stored)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 23, height: 23)
                        .background(PoddyTheme.accent, in: Circle())
                        .overlay(Circle().stroke(PoddyTheme.surface, lineWidth: 2))
                        .offset(x: 5, y: 5)
                }
            VStack(alignment: .leading, spacing: 5) {
                Text(eyebrow.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.85)
                    .foregroundStyle(PoddyTheme.turquoise)
                    .lineLimit(1)
                Text(stored.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PoddyTheme.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(stored.podcastTitle)
                    .font(.caption)
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .lineLimit(1)
                if let duration = stored.duration, duration > 0 {
                    ProgressView(value: min(1, max(0, stored.playbackPosition / duration)))
                        .tint(PoddyTheme.turquoise)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(PoddyTheme.secondaryInk.opacity(0.8))
        }
        .padding(13)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .poddyCard()
    }

    private func artwork(for stored: StoredEpisode) -> some View {
        PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: stored.artworkURL, size: 58)
    }

    private func localAudioURL(for stored: StoredEpisode) -> URL? {
        guard let path = stored.downloadedAudioPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        Episode(
            persistentID: stored.stableID, podcast: stored.podcastTitle, title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0, artworkSymbol: "waveform", artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localAudioURL(for: stored) ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed, isSaved: stored.isSaved, isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }
}

private struct MoreView: View {
    let onPlay: (Episode) -> Void
    @Query(filter: #Predicate<StoredEpisode> { $0.isSaved }) private var savedEpisodes: [StoredEpisode]
    @Query private var subscriptions: [PodcastSubscription]
    @Query private var queuedItems: [QueuedEpisode]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        SavedEpisodesView(onPlay: onPlay)
                    } label: {
                        moreRow("Sparat", detail: "\(savedEpisodes.count) avsnitt", symbol: "bookmark.fill")
                    }
                    NavigationLink {
                        PlayedEpisodesView(onPlay: onPlay)
                    } label: {
                        moreRow("Lyssningshistorik", detail: "Tidigare avsnitt", symbol: "clock.arrow.circlepath")
                    }
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        moreRow("Nedladdningar", detail: "Avsnitt för offline-lyssning", symbol: "arrow.down.circle")
                    }
                } header: {
                    Text("DIN LYSSNING")
                }

                Section {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        moreRow("Inställningar", detail: "Uppspelning, import och appinformation", symbol: "slider.horizontal.3")
                    }
                }

                Section {
                    HStack {
                        Label("Poddar", systemImage: "mic")
                        Spacer()
                        Text("\(subscriptions.count)").foregroundStyle(PoddyTheme.secondaryInk).monospacedDigit()
                    }
                    HStack {
                        Label("I spelkön", systemImage: "text.line.first.and.arrowtriangle.forward")
                        Spacer()
                        Text("\(queuedItems.count)").foregroundStyle(PoddyTheme.secondaryInk).monospacedDigit()
                    }
                } header: {
                    Text("ÖVERSIKT")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .navigationTitle("Mer")
        }
    }

    private func moreRow(_ title: String, detail: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(PoddyTheme.turquoise)
                .frame(width: 36, height: 36)
                .background(PoddyTheme.turquoiseSoft, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(PoddyTheme.ink).font(.subheadline.weight(.semibold))
                Text(detail).foregroundStyle(PoddyTheme.secondaryInk).font(.caption)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct DiscoverView: View {
    let onAddPodcast: (String) async throws -> Void
    @State private var query = ""
    @State private var results: [PodcastDirectoryResult] = []
    @State private var isSearching = false
    @State private var addingID: Int?
    @State private var message: String?
    @State private var activeSearchID = UUID()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Upptäck något\\nnytt.")
                            .font(PoddyTheme.titleFont(32))
                            .foregroundStyle(PoddyTheme.ink)
                        Text("Hitta röster, berättelser och nya perspektiv.")
                            .font(.subheadline)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(.top, 14)

                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(PoddyTheme.secondaryInk)
                        TextField("Sök podd eller ämne", text: $query)
                            .foregroundStyle(PoddyTheme.ink)
                            .tint(PoddyTheme.turquoise)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { Task { await search() } }
                        if !query.isEmpty {
                            Button {
                                activeSearchID = UUID()
                                isSearching = false
                                query = ""
                                results = []
                                message = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(PoddyTheme.secondaryInk)
                            }
                        }
                        Button { Task { await search() } } label: {
                            if isSearching { ProgressView() }
                            else { Text("Sök").fontWeight(.semibold) }
                        }
                        .disabled(isSearching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .tint(PoddyTheme.accent)
                    }
                    .padding(14)
                    .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 0.8) }

                    if let message {
                        Text(message).font(.footnote).foregroundStyle(PoddyTheme.secondaryInk)
                    }

                    if results.isEmpty && !isSearching && message == nil {
                        VStack(alignment: .leading, spacing: 13) {
                            Text("UTFORSKA ÄMNEN")
                                .font(.caption.weight(.bold))
                                .tracking(1.1)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                            Text("Vad är du sugen på?")
                                .font(PoddyTheme.sectionFont())
                                .foregroundStyle(PoddyTheme.ink)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 9) {
                                    ForEach(["Humor", "Historia", "Samhälle", "Teknik", "True crime", "Vetenskap"], id: \.self) { topic in
                                        Button {
                                            query = topic
                                            Task { await search() }
                                        } label: {
                                            Text(topic)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(PoddyTheme.ink)
                                                .padding(.horizontal, 14)
                                                .padding(.vertical, 11)
                                                .background(PoddyTheme.surface, in: Capsule())
                                                .overlay(Capsule().stroke(PoddyTheme.separator, lineWidth: 0.8))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        VStack(spacing: 12) {
                            Image(systemName: "headphones").font(.system(size: 42, weight: .light)).foregroundStyle(PoddyTheme.accent)
                            Text("Din nästa favoritpodd väntar").font(.headline).foregroundStyle(PoddyTheme.ink)
                            Text("Sök på titel, person eller ämne. Välj sedan Lägg till för att prenumerera.")
                                .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 38).padding(.horizontal, 22)
                        .poddyCard()
                    }

                    LazyVStack(spacing: 12) {
                        ForEach(results) { result in
                            HStack(spacing: 12) {
                                AsyncImage(url: result.artworkURL) { phase in
                                    if let image = phase.image { image.resizable().scaledToFill() }
                                    else { artworkFallback }
                                }
                                .frame(width: 76, height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(result.title).font(.subheadline.weight(.semibold))
                                        .foregroundStyle(PoddyTheme.ink).lineLimit(2)
                                    Text(result.artist).font(.caption).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                                    if let genre = result.genre {
                                        Text(genre).font(.caption2).foregroundStyle(PoddyTheme.secondaryInk).lineLimit(1)
                                    }
                                    Button {
                                        Task { await add(result) }
                                    } label: {
                                        HStack(spacing: 5) {
                                            if addingID == result.id { ProgressView().scaleEffect(0.75) }
                                            else { Image(systemName: "plus.circle.fill") }
                                            Text(addingID == result.id ? "Lägger till…" : "Lägg till")
                                        }
                                        .font(.caption.weight(.semibold))
                                    }
                                    .disabled(addingID != nil || result.feedURL == nil)
                                    .tint(PoddyTheme.accent)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .poddyCard()
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var artworkFallback: some View {
        RoundedRectangle(cornerRadius: 13).fill(PoddyTheme.accentSoft)
            .overlay(Image(systemName: "waveform").foregroundStyle(PoddyTheme.accent))
    }

    @MainActor private func search() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        let searchID = UUID()
        activeSearchID = searchID
        isSearching = true
        message = nil
        results = []
        defer {
            if activeSearchID == searchID { isSearching = false }
        }
        do {
            guard var components = URLComponents(string: "https://itunes.apple.com/search") else {
                throw PodcastDirectoryError.invalidEndpoint
            }
            components.queryItems = [
                URLQueryItem(name: "term", value: term),
                URLQueryItem(name: "media", value: "podcast"),
                URLQueryItem(name: "entity", value: "podcast"),
                URLQueryItem(name: "limit", value: "30"),
                URLQueryItem(name: "country", value: "se")
            ]
            guard let requestURL = components.url else { throw PodcastDirectoryError.invalidEndpoint }
            var request = URLRequest(url: requestURL)
            request.timeoutInterval = 15
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard activeSearchID == searchID else { return }
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
                throw PodcastDirectoryError.requestFailed
            }
            let decoded = try JSONDecoder().decode(PodcastDirectoryResponse.self, from: data)
            results = decoded.results
            if results.isEmpty { message = "Inga poddar hittades. Prova ett annat sökord." }
        } catch is CancellationError {
            return
        } catch {
            guard activeSearchID == searchID else { return }
            message = "Sökningen kunde inte genomföras. Kontrollera anslutningen och försök igen."
        }
    }

    @MainActor private func add(_ result: PodcastDirectoryResult) async {
        guard let feedURL = result.feedURL else {
            message = "Den här podden saknar en tillgänglig RSS-adress."
            return
        }
        addingID = result.id
        defer { addingID = nil }
        do {
            try await onAddPodcast(feedURL)
            message = "「\\(result.title)」 har lagts till i ditt bibliotek."
        } catch {
            message = "Kunde inte lägga till podden: \\(error.localizedDescription)"
        }
    }
}


private struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastSubscription.addedAt, order: .reverse) private var subscriptions: [PodcastSubscription]
    @State private var showingOPMLImporter = false
    @State private var isImportingOPML = false
    @State private var transferMessage: String?
    @State private var shareURL: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    settingsRow("Uppspelningshastighet", detail: "Ändras direkt i spelaren", symbol: "speedometer")
                    settingsRow("Voice Boost", detail: "För tydligare tal", symbol: "waveform")
                    settingsRow("Smart Speed", detail: "Kommer senare", symbol: "forward.end", isComingSoon: true)
                } header: {
                    sectionHeader("UPPSPELNING")
                }

                Section {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        settingsRow("Nedladdningar", detail: "Hantera avsnitt offline", symbol: "arrow.down.circle")
                    }

                    Button {
                        showingOPMLImporter = true
                    } label: {
                        HStack(spacing: 12) {
                            settingsRow("Importera OPML", detail: "Flytta poddar från Overcast och andra appar", symbol: "square.and.arrow.down")
                            if isImportingOPML { ProgressView() }
                        }
                    }
                    .disabled(isImportingOPML)

                    Button(action: exportOPML) {
                        settingsRow("Exportera OPML", detail: "Spara dina \(subscriptions.count) prenumerationer", symbol: "square.and.arrow.up")
                    }
                    .disabled(subscriptions.isEmpty)
                    .foregroundStyle(PoddyTheme.ink)

                    if let shareURL {
                        ShareLink(item: shareURL) {
                            Label("Dela OPML-filen", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PoddyTheme.turquoise)
                        }
                    }

                    if let transferMessage {
                        Text(transferMessage)
                            .font(.footnote)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    sectionHeader("BIBLIOTEK")
                } footer: {
                    Text("OPML flyttar podcastprenumerationer. Egna spellistor, kö och lyssningshistorik från andra appar följer inte med om de inte finns i exportfilen.")
                }

                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "headphones")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(PoddyTheme.turquoise)
                            .frame(width: 42, height: 42)
                            .background(PoddyTheme.turquoiseSoft, in: RoundedRectangle(cornerRadius: 13))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Poddy").font(.headline).foregroundStyle(PoddyTheme.ink)
                            Text("En bättre plats för dina poddar").font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Spacer()
                        Text("0.1.0").font(.caption.monospaced()).foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(.vertical, 5)
                } header: {
                    sectionHeader("OM PODDY")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .navigationTitle("Inställningar")
            .navigationBarTitleDisplayMode(.large)
            .fileImporter(
                isPresented: $showingOPMLImporter,
                allowedContentTypes: [.xml],
                allowsMultipleSelection: false,
                onCompletion: handleOPMLSelection
            )
            .alert("OPML", isPresented: Binding(
                get: { transferMessage != nil && !isImportingOPML },
                set: { if !$0 { transferMessage = nil } }
            )) {
                Button("OK", role: .cancel) { transferMessage = nil }
            } message: {
                Text(transferMessage ?? "")
            }
        }
    }

    private func handleOPMLSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            transferMessage = "Kunde inte öppna filen: \(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            Task { await importOPML(from: url) }
        }
    }

    @MainActor private func importOPML(from url: URL) async {
        isImportingOPML = true
        defer { isImportingOPML = false }
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }

        do {
            let data = try Data(contentsOf: url)
            let entries = try OPMLParser.parse(data: data)
            var imported = 0
            var failed = 0
            for entry in entries {
                do {
                    try await PodcastLibraryService.addOrRefresh(from: entry.feedURL.absoluteString, in: modelContext)
                    imported += 1
                } catch {
                    failed += 1
                }
            }
            transferMessage = failed == 0
                ? "Import klar. \(imported) poddar har lagts till eller uppdaterats."
                : "Importen är klar: \(imported) poddar tillagda eller uppdaterade, \(failed) kunde inte hämtas."
        } catch {
            transferMessage = error.localizedDescription
        }
    }

    private func exportOPML() {
        do {
            let data = try OPMLExporter.data(from: subscriptions)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("Poddy-prenumerationer.opml")
            try data.write(to: url, options: .atomic)
            shareURL = url
            transferMessage = "OPML-filen är skapad. Tryck på Dela OPML-filen för att spara eller skicka den."
        } catch {
            transferMessage = error.localizedDescription
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title).font(.caption.weight(.bold)).tracking(1.1).foregroundStyle(PoddyTheme.secondaryInk)
    }

    private func settingsRow(_ title: String, detail: String, symbol: String, isComingSoon: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(PoddyTheme.turquoise)
                .frame(width: 34, height: 34)
                .background(PoddyTheme.turquoiseSoft, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(PoddyTheme.ink)
                Text(detail).font(.caption).foregroundStyle(PoddyTheme.secondaryInk)
            }
            Spacer()
            if isComingSoon {
                Text("SNART").font(.system(size: 9, weight: .bold)).tracking(0.7)
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .padding(.horizontal, 7).padding(.vertical, 5)
                    .background(PoddyTheme.subtleSurface, in: Capsule())
            }
        }
        .padding(.vertical, 3)
        .opacity(isComingSoon ? 0.72 : 1)
    }
}

#Preview {
    ContentView()
}
