import SwiftUI
import SwiftData

private struct DownloadFileStats: Sendable {
    let exists: Bool
    let size: Int64
}

struct DownloadsView: View {
    let onPlay: (Episode) -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingDeleteAllConfirmation = false
    @State private var downloadSaveError: String?
    @State private var retryingDownloadIDs: Set<String> = []
    @State private var fileStatsByPath: [String: DownloadFileStats] = [:]
    @AppStorage("poddy.automaticDownloadFailures") private var automaticDownloadFailuresJSON = "{}"

    @Query(
        filter: #Predicate<StoredEpisode> { $0.isAutomaticInboxEpisode && $0.isInInbox },
        sort: \StoredEpisode.firstSeenAt,
        order: .reverse
    )
    private var automaticInboxEpisodes: [StoredEpisode]

    @Query(
        filter: #Predicate<StoredEpisode> { $0.downloadedAudioPath != nil },
        sort: \StoredEpisode.downloadedAt,
        order: .reverse
    )
    private var episodes: [StoredEpisode]

    private var automaticDownloadFailures: [String: String] {
        guard let data = automaticDownloadFailuresJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return decoded
    }

    @Query private var subscriptions: [PodcastSubscription]

    private func failedAutomaticEpisodes(using failures: [String: String]) -> [StoredEpisode] {
        // Decode persisted failures once per render and index subscriptions once.
        // The old per-row lookup decoded the same JSON repeatedly and scanned
        // the full subscription list for every failed episode.
        let globalDeleteAfterListening = UserDefaults.standard.bool(forKey: "poddy.defaultDeleteAfterListening")
        let subscriptionsByFeedURL = subscriptions.reduce(into: [String: PodcastSubscription]()) { result, subscription in
            result[subscription.feedURL] = subscription
        }

        return automaticInboxEpisodes.filter { episode in
            guard episode.downloadedAudioPath == nil,
                  failures[episode.stableID] != nil,
                  let subscription = subscriptionsByFeedURL[episode.podcastFeedURL] else {
                return false
            }
            let deleteAfterListening = subscription.effectiveDeleteAfterListening(
                globalDefault: globalDeleteAfterListening
            )
            return PodcastLibraryService.isEligibleForAutomaticDownload(
                episode,
                deleteAfterListening: deleteAfterListening
            )
        }
    }

    // File attributes are disk I/O. Never walk every downloaded file from the
    // SwiftUI body: the view can be recomputed frequently while the listener
    // scrolls elsewhere in the app. A background snapshot keeps rendering cheap.
    private var downloadPathsSignature: String {
        episodes.compactMap(\.downloadedAudioPath).joined(separator: "|")
    }

    private func cachedFileStats(for episode: StoredEpisode) -> DownloadFileStats? {
        guard let path = episode.downloadedAudioPath else { return nil }
        return fileStatsByPath[path]
    }

    private func downloadSummary(for episodes: [StoredEpisode]) -> (totalBytes: Int64, missingCount: Int) {
        episodes.reduce(into: (totalBytes: Int64(0), missingCount: 0)) { summary, episode in
            guard let path = episode.downloadedAudioPath,
                  let stats = fileStatsByPath[path] else { return }
            summary.totalBytes += stats.size
            if !stats.exists { summary.missingCount += 1 }
        }
    }

    var body: some View {
        let failureMessages = automaticDownloadFailures
        let failedEpisodes = failedAutomaticEpisodes(using: failureMessages)
        let downloadedEpisodes = episodes
        let summary = downloadSummary(for: downloadedEpisodes)

        List {
            if !failedEpisodes.isEmpty {
                Section {
                    ForEach(failedEpisodes) { episode in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(alignment: .top, spacing: 10) {
                                PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: episode.artworkURL, size: 44)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(episode.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink)
                                        .lineLimit(2)
                                    Text(episode.podcastTitle)
                                        .font(.caption)
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                    Text(failureMessages[episode.stableID] ?? "Nedladdningen misslyckades.")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                        .lineLimit(3)
                                }
                                Spacer(minLength: 4)
                                Button {
                                    retryAutomaticDownload(for: episode)
                                } label: {
                                    if retryingDownloadIDs.contains(episode.stableID) {
                                        ProgressView()
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 13, weight: .semibold))
                                    }
                                }
                                .disabled(retryingDownloadIDs.contains(episode.stableID))
                                .accessibilityLabel("Försök ladda ned igen")
                            }
                        }
                        .padding(.vertical, 7)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                } header: {
                    Text("NEDLADDNINGAR SOM MISSLYCKATS")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(.orange)
                        .textCase(nil)
                }
            }

            if !downloadedEpisodes.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("OFFLINE PÅ ENHETEN")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(PoddyTheme.accent)
                        HStack(alignment: .firstTextBaseline) {
                            Text("Använt utrymme")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: summary.totalBytes, countStyle: .file))
                                .font(.title3.weight(.semibold).monospacedDigit())
                        }
                        HStack {
                            Label("\(downloadedEpisodes.count) avsnitt", systemImage: "arrow.down.circle")
                            Spacer()
                            if summary.missingCount > 0 {
                                Text("\(summary.missingCount) saknas")
                                    .foregroundStyle(.orange)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(18)
                    .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                Section {
                    ForEach(downloadedEpisodes) { episode in
                        let fileStats = cachedFileStats(for: episode)
                        HStack(spacing: 12) {
                            PodcastArtwork(symbol: "waveform", tint: "orange", artworkURL: episode.artworkURL, size: 58)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(episode.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                    .lineLimit(2)
                                Text(episode.podcastTitle)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .lineLimit(1)
                                HStack(spacing: 7) {
                                    Text(fileStats?.exists == true ? ByteCountFormatter.string(fromByteCount: fileStats?.size ?? 0, countStyle: .file) : "Saknad fil")
                                        .foregroundStyle(fileStats?.exists == true ? PoddyTheme.secondaryInk : .orange)
                                    if let date = episode.downloadedAt {
                                        Text("·")
                                        Text(date.formatted(date: .abbreviated, time: .omitted))
                                            .foregroundStyle(PoddyTheme.secondaryInk)
                                    }
                                }
                                .font(.caption)
                            }
                            Spacer(minLength: 4)
                            if fileStats?.exists != true {
                                Button {
                                    retryAutomaticDownload(for: episode)
                                } label: {
                                    if retryingDownloadIDs.contains(episode.stableID) {
                                        ProgressView()
                                            .frame(width: 36, height: 36)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.accent)
                                            .frame(width: 36, height: 36)
                                            .background(PoddyTheme.accent.opacity(0.12), in: Circle())
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(retryingDownloadIDs.contains(episode.stableID))
                                .accessibilityLabel("Återställ saknad nedladdning")
                            }
                            Button { onPlay(makeEpisode(episode)) } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(PoddyTheme.accent, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(fileStats?.exists != true)
                            .accessibilityLabel("Spela nedladdat avsnitt")
                        }
                        .padding(.vertical, 11)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(PoddyTheme.separator)
                                .frame(height: 1)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .swipeActions {
                            Button(role: .destructive) {
                                deleteDownload(for: episode)
                            } label: {
                                Label("Radera", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("NEDLADDADE AVSNITT")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .textCase(nil)
                }

                Section {
                    if summary.missingCount > 0 {
                        Button {
                            removeMissingFiles()
                        } label: {
                            Label("Rensa saknade filer", systemImage: "arrow.clockwise")
                        }
                    }
                    Button(role: .destructive) {
                        showingDeleteAllConfirmation = true
                    } label: {
                        Label("Radera alla nedladdningar", systemImage: "trash")
                    }
                }
            } else if failedEpisodes.isEmpty {
                PoddyEmptyState(
                    symbol: "arrow.down.circle",
                    title: "Inga nedladdningar",
                    message: "Avsnitt du hämtar sparas här och kan spelas även när du saknar internet."
                )
                .frame(maxWidth: .infinity, minHeight: 300)
                .listRowBackground(PoddyTheme.canvas)
                .listRowSeparator(.hidden)
            }
        }
        .task(id: "\(downloadPathsSignature)|\(scenePhase)") {
            let paths = Array(Set(downloadedEpisodes.compactMap(\.downloadedAudioPath)))
            let snapshot = await Task.detached(priority: .utility) {
                let manager = FileManager.default
                var stats: [String: DownloadFileStats] = [:]
                stats.reserveCapacity(paths.count)
                for path in paths {
                    guard let attributes = try? manager.attributesOfItem(atPath: path),
                          let type = attributes[.type] as? FileAttributeType,
                          type == .typeRegular,
                          let size = (attributes[.size] as? NSNumber)?.int64Value,
                          size > 0 else {
                        stats[path] = DownloadFileStats(exists: false, size: 0)
                        continue
                    }
                    stats[path] = DownloadFileStats(exists: true, size: size)
                }
                return stats
            }.value
            guard !Task.isCancelled else { return }
            fileStatsByPath = snapshot
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .tint(PoddyTheme.accent)
        .alert("Nedladdningar kunde inte sparas", isPresented: Binding(
            get: { downloadSaveError != nil },
            set: { if !$0 { downloadSaveError = nil } }
        )) {
            Button("OK", role: .cancel) { downloadSaveError = nil }
        } message: {
            Text(downloadSaveError ?? "Försök igen.")
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        PoddyMascotView(pose: .downloads, size: 58)
                        Text("Nedladdningar").font(.headline)
                    }
                }
            }
        .confirmationDialog(
            "Radera alla nedladdningar?",
            isPresented: $showingDeleteAllConfirmation,
            titleVisibility: .visible
        ) {
            Button("Radera alla", role: .destructive) {
                deleteAllDownloads()
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Ljudfilerna tas bort från enheten. Avsnitten finns kvar i poddbiblioteket. Ett avsnitt som är valt i spelaren behålls.")
        }
    }

    private func retryAutomaticDownload(for episode: StoredEpisode) {
        guard let audioURL = episode.audioURL.flatMap(URL.init(string:)) else {
            downloadSaveError = "Det finns ingen giltig ljudadress för det här avsnittet."
            return
        }
        let stableID = episode.stableID
        retryingDownloadIDs.insert(stableID)
        Task { @MainActor in
            defer { retryingDownloadIDs.remove(stableID) }
            var downloadedFileURL: URL?
            var didPersistDownload = false
            // Every exit path after the transfer must either commit the file's
            // metadata or remove the newly downloaded file. This also covers
            // SwiftData fetch errors and eligibility changes after the transfer.
            defer {
                if !didPersistDownload, let downloadedFileURL {
                    try? FileManager.default.removeItem(at: downloadedFileURL)
                }
            }

            do {
                // Automatic retries must obey the same toggle and live episode
                // cap as the background queue. Manual recovery of archived
                // episodes remains available independently of those settings.
                let retryDescriptor = FetchDescriptor<StoredEpisode>(
                    predicate: #Predicate { $0.stableID == stableID }
                )
                guard let initialEpisode = try modelContext.fetch(retryDescriptor).first else { return }
                // Capture the retry's policy at launch. An archived automatic episode
                // is a manual recovery, while an Inbox retry must remain subject to
                // automatic rules even if it is archived during the network transfer.
                let requiresAutomaticPolicy = PodcastLibraryService.requiresAutomaticDownloadPolicy(for: initialEpisode)
                guard try automaticRetryIsAllowed(
                    for: stableID,
                    requiresAutomaticPolicy: requiresAutomaticPolicy
                ) else { return }
                let reservation = try reserveAutomaticRetrySlot(
                    for: stableID,
                    requiresAutomaticPolicy: requiresAutomaticPolicy
                )
                guard reservation.allowed else { return }
                defer {
                    if let feedURL = reservation.feedURL {
                        PodcastLibraryService.releaseAutomaticDownloadSlot(
                            feedURL: feedURL,
                            episodeID: stableID
                        )
                    }
                }
                guard EpisodeDownloadService.beginDownload(for: stableID) else { return }
                defer { EpisodeDownloadService.finishDownload(for: stableID) }
                let localURL = try await EpisodeDownloadService.download(from: audioURL)
                downloadedFileURL = localURL

                // Re-check after the transfer: settings, Inbox membership or
                // the available cap may have changed while the file downloaded.
                guard try automaticRetryIsAllowed(
                    for: stableID,
                    requiresAutomaticPolicy: requiresAutomaticPolicy
                ) else { return }
                let episodeDescriptor = FetchDescriptor<StoredEpisode>(
                    predicate: #Predicate { $0.stableID == stableID }
                )
                guard let currentEpisode = try modelContext.fetch(episodeDescriptor).first else {
                    AutomaticDownloadFailureStore.clear(for: stableID)
                    return
                }

                let previousPath = currentEpisode.downloadedAudioPath
                let previousDate = currentEpisode.downloadedAt
                currentEpisode.downloadedAudioPath = localURL.path
                currentEpisode.downloadedAt = .now
                do {
                    try modelContext.save()
                    didPersistDownload = true
                    AutomaticDownloadFailureStore.clear(for: stableID)
                } catch {
                    currentEpisode.downloadedAudioPath = previousPath
                    currentEpisode.downloadedAt = previousDate
                    throw error
                }
            } catch {
                AutomaticDownloadFailureStore.record(error, for: stableID)
                downloadSaveError = "Kunde inte ladda ned avsnittet: \\(error.localizedDescription)"
            }
        }
    }

    /// Atomically reserves a per-podcast automatic-download slot before retrying.
    /// Manual/archived recovery remains outside the automatic cap.
    private func reserveAutomaticRetrySlot(
        for stableID: String,
        requiresAutomaticPolicy: Bool
    ) throws -> (allowed: Bool, feedURL: String?) {
        let episodeDescriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.stableID == stableID }
        )
        guard let episode = try modelContext.fetch(episodeDescriptor).first else {
            return (false, nil)
        }
        guard requiresAutomaticPolicy else { return (true, nil) }

        let feedURL = episode.podcastFeedURL
        let subscriptionDescriptor = FetchDescriptor<PodcastSubscription>(
            predicate: #Predicate { $0.feedURL == feedURL }
        )
        guard let subscription = try modelContext.fetch(subscriptionDescriptor).first,
              subscription.effectiveAutomaticDownloadsEnabled(
                globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultAutomaticDownloadsEnabled")
              ) else {
            return (false, nil)
        }

        let limit = subscription.effectiveEpisodeLimit(
            globalDefault: UserDefaults.standard.integer(forKey: "poddy.defaultEpisodeLimit")
        )
        let deleteAfterListening = subscription.effectiveDeleteAfterListening(
            globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultDeleteAfterListening")
        )
        let inboxDescriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL && $0.isAutomaticInboxEpisode },
            sortBy: [SortDescriptor(\.publishedAt, order: .reverse)]
        )
        let episodes = try modelContext.fetch(inboxDescriptor)
        let candidates = PodcastLibraryService.automaticDownloadCandidates(
            from: episodes,
            limit: limit,
            deleteAfterListening: deleteAfterListening
        )
        guard candidates.contains(where: { $0.stableID == stableID }) else {
            return (false, nil)
        }
        let activeDownloadCount = episodes.filter {
            PodcastLibraryService.isEligibleForAutomaticDownload(
                $0,
                deleteAfterListening: deleteAfterListening
            ) && $0.downloadedAudioPath.map(EpisodeDownloadService.hasUsableLocalFile(at:)) == true
        }.count
        let reserved = PodcastLibraryService.reserveAutomaticDownloadSlot(
            feedURL: feedURL,
            episodeID: stableID,
            limit: limit,
            activeDownloadCount: activeDownloadCount
        )
        return (reserved, reserved ? feedURL : nil)
    }

    /// Automatic retries share the same live policy as the automatic queue.
    /// Non-automatic/manual downloads are intentionally not constrained by it.
    private func automaticRetryIsAllowed(
        for stableID: String,
        requiresAutomaticPolicy: Bool
    ) throws -> Bool {
        let episodeDescriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.stableID == stableID }
        )
        guard let episode = try modelContext.fetch(episodeDescriptor).first else {
            return false
        }
        guard requiresAutomaticPolicy else { return true }

        let feedURL = episode.podcastFeedURL
        let subscriptionDescriptor = FetchDescriptor<PodcastSubscription>(
            predicate: #Predicate { $0.feedURL == feedURL }
        )
        guard let subscription = try modelContext.fetch(subscriptionDescriptor).first,
              subscription.effectiveAutomaticDownloadsEnabled(
                globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultAutomaticDownloadsEnabled")
              ) else {
            return false
        }

        let globalLimit = UserDefaults.standard.integer(forKey: "poddy.defaultEpisodeLimit")
        let limit = subscription.effectiveEpisodeLimit(globalDefault: globalLimit)
        let deleteAfterListening = subscription.effectiveDeleteAfterListening(
            globalDefault: UserDefaults.standard.bool(forKey: "poddy.defaultDeleteAfterListening")
        )
        let automaticInboxDescriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL && $0.isAutomaticInboxEpisode },
            sortBy: [SortDescriptor(\.publishedAt, order: .reverse)]
        )
        let candidates = PodcastLibraryService.automaticDownloadCandidates(
            from: try modelContext.fetch(automaticInboxDescriptor),
            limit: limit,
            deleteAfterListening: deleteAfterListening
        )
        return candidates.contains(where: { $0.stableID == stableID })
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        let localURL = stored.downloadedAudioPath.flatMap { path -> URL? in
            guard EpisodeDownloadService.hasUsableLocalFile(at: path) else { return nil }
            return URL(fileURLWithPath: path)
        }
        return Episode(
            persistentID: stored.stableID,
            podcast: stored.podcastTitle,
            title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0,
            artworkSymbol: "waveform",
            artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localURL ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed,
            isSaved: stored.isSaved,
            isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }

    private func fileExists(for episode: StoredEpisode) -> Bool {
        guard let path = episode.downloadedAudioPath else { return false }
        return EpisodeDownloadService.hasUsableLocalFile(at: path)
    }

    private func cachedFileSize(for episode: StoredEpisode) -> Int64 {
        guard let path = episode.downloadedAudioPath else { return 0 }
        return fileStatsByPath[path]?.size ?? 0
    }

    private func deleteDownload(for episode: StoredEpisode) {
        guard let originalPath = episode.downloadedAudioPath else { return }
        guard !EpisodeDownloadService.isActivePlaybackEpisode(episode.stableID) else {
            downloadSaveError = "Nedladdningen kan inte raderas medan avsnittet är valt i spelaren. Byt avsnitt först."
            return
        }
        let originalDate = episode.downloadedAt

        // Commit the metadata change before deleting the file. If SwiftData
        // rejects the save, the offline audio remains untouched and usable.
        episode.downloadedAudioPath = nil
        episode.downloadedAt = nil
        guard saveDownloadChanges() else {
            // Restore only this record; do not roll back unrelated edits in
            // the shared view context.
            episode.downloadedAudioPath = originalPath
            episode.downloadedAt = originalDate
            return
        }

        do {
            try removeAudioFile(at: originalPath)
        } catch {
            // Keep the library record recoverable if filesystem cleanup fails.
            episode.downloadedAudioPath = originalPath
            episode.downloadedAt = originalDate
            if !saveDownloadChanges() {
                downloadSaveError = "Ljudfilen kunde inte raderas och avsnittets nedladdningsstatus kunde inte återställas. Kontrollera lagringsutrymmet och försök igen."
            } else {
                downloadSaveError = "Ljudfilen kunde inte raderas: \(error.localizedDescription)"
            }
        }
    }

    private func removeMissingFiles() {
        let missingEpisodes = episodes.compactMap { episode -> (episode: StoredEpisode, path: String, date: Date?)? in
            guard !fileExists(for: episode), let path = episode.downloadedAudioPath else { return nil }
            return (episode, path, episode.downloadedAt)
        }
        guard !missingEpisodes.isEmpty else { return }
        for item in missingEpisodes {
            item.episode.downloadedAudioPath = nil
            item.episode.downloadedAt = nil
        }
        guard saveDownloadChanges() else {
            for item in missingEpisodes {
                item.episode.downloadedAudioPath = item.path
                item.episode.downloadedAt = item.date
            }
            return
        }
    }

    private func deleteAllDownloads() {
        let downloads = episodes.compactMap { episode -> (episode: StoredEpisode, path: String, date: Date?)? in
            guard let path = episode.downloadedAudioPath,
                  !EpisodeDownloadService.isActivePlaybackEpisode(episode.stableID) else { return nil }
            return (episode, path, episode.downloadedAt)
        }
        let protectedCount = episodes.filter {
            $0.downloadedAudioPath != nil && EpisodeDownloadService.isActivePlaybackEpisode($0.stableID)
        }.count
        guard !downloads.isEmpty else {
            if protectedCount > 0 {
                downloadSaveError = "Den aktiva ljudfilen behölls eftersom avsnittet fortfarande är valt i spelaren."
            }
            return
        }

        // Persist the cleared metadata first. Never remove audio while the
        // database can still roll back to a path that no longer exists.
        for item in downloads {
            item.episode.downloadedAudioPath = nil
            item.episode.downloadedAt = nil
        }
        guard saveDownloadChanges() else {
            for item in downloads {
                item.episode.downloadedAudioPath = item.path
                item.episode.downloadedAt = item.date
            }
            return
        }

        var failedRemovals: [(episode: StoredEpisode, path: String, date: Date?, message: String)] = []
        for item in downloads {
            do {
                try removeAudioFile(at: item.path)
            } catch {
                failedRemovals.append((item.episode, item.path, item.date, error.localizedDescription))
            }
        }

        guard !failedRemovals.isEmpty else {
            if protectedCount > 0 {
                downloadSaveError = "Övriga nedladdningar raderades. Den aktiva ljudfilen behölls eftersom avsnittet fortfarande är valt i spelaren."
            }
            return
        }
        for item in failedRemovals {
            item.episode.downloadedAudioPath = item.path
            item.episode.downloadedAt = item.date
        }
        if saveDownloadChanges() {
            downloadSaveError = "\(failedRemovals.count) ljudfil(er) kunde inte raderas. De har behållits i biblioteket så att du kan försöka igen."
        } else {
            downloadSaveError = "Några ljudfiler kunde inte raderas och deras status kunde inte återställas i biblioteket. Kontrollera lagringsutrymmet."
        }
    }

    private func removeAudioFile(at path: String) throws {
        guard FileManager.default.fileExists(atPath: path) else { return }
        try FileManager.default.removeItem(at: URL(fileURLWithPath: path))
    }

    @discardableResult
    private func saveDownloadChanges() -> Bool {
        do {
            try modelContext.save()
            return true
        } catch {
            // This is a shared SwiftData context. Callers restore only the
            // fields they changed so unrelated pending edits are preserved.
            downloadSaveError = error.localizedDescription
            return false
        }
    }
}
