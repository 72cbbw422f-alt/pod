import SwiftUI
import SwiftData
import UIKit

/// Read-only persistence diagnostics. This view never creates, migrates,
/// deletes, imports, or modifies podcast data.
struct PersistenceDiagnosticsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var counts: [String: String] = [
        "Prenumerationer": "—",
        "Sparade avsnitt": "—",
        "Köposter": "—",
        "Spellistor": "—",
        "Spellisteposter": "—",
        "Köposter utan avsnitt": "—",
        "Spellisteposter utan lista/avsnitt": "—"
    ]
    @State private var readErrors: [String] = []
    @State private var lastChecked: Date?
    @State private var backupStatus = "Kontrolleras…"
    @State private var refreshFailures: [PodcastFeedRefreshFailure] = []
    @State private var backgroundRefreshReport = "Ingen bakgrundskörning har registrerats på den här installationen."
    @State private var notificationReport = "Kontrolleras…"

    private var configurations: [ModelConfiguration] {
        Array(modelContext.container.configurations)
    }

    private var report: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "okänd"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "okänt"
        let configLines = configurations.enumerated().map { index, config in
            """
            Lagringskonfiguration \(index + 1):
            URL: \(config.url.path)
            App Group: \(config.groupAppContainerIdentifier ?? "ingen angiven")
            Endast minne: \(config.isStoredInMemoryOnly)
            """
        }.joined(separator: "\n\n")
        let countLines = counts.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "\n")
        let storeLines = candidateStoreReports()
        let backupLine = configurations.first.map { PodcastStoreBackup.statusDescription(storeURL: $0.url) } ?? "Ingen aktiv databas hittades."
        return """
        Poddy \(version) (\(build))
        Bundle ID: \(Bundle.main.bundleIdentifier ?? "okänt")

        \(countLines)

        \(configLines)

        Aktuellt datalager:
        \(storeLines.isEmpty ? "inga sökvägar hittades" : storeLines.joined(separator: "\n"))

        Säkerhetskopiering:
        \(backupLine)

        Bakgrundsuppdatering:
        \(backgroundRefreshReport)

        Senaste RSS-uppdateringsfel:
        \(refreshFailures.isEmpty ? "inga registrerade fel" : refreshFailures.map { "\($0.podcastTitle) — \($0.message) — \($0.occurredAt.formatted(date: .abbreviated, time: .shortened))" }.joined(separator: "\n"))

        Läsfel:
        \(readErrors.isEmpty ? "inga" : readErrors.joined(separator: "\n"))

        Kontrollerad: \(lastChecked?.formatted(date: .abbreviated, time: .standard) ?? "inte ännu")
        """
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("LAGRINGSDIAGNOSTIK")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.accent)
                    Text("Kontroll av biblioteket")
                        .font(PoddyTheme.titleFont(26))
                        .foregroundStyle(PoddyTheme.ink)
                    Text("Kontrollen läser databasen och kontrollerar kopplingar mellan kö, spellistor och avsnitt. Den ändrar eller flyttar inga data.")
                        .font(.system(size: 13))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                }

                VStack(spacing: 0) {
                    ForEach(counts.keys.sorted(), id: \.self) { key in
                        diagnosticRow(key, value: counts[key] ?? "—", symbol: symbol(for: key))
                    }
                }
                .padding(.horizontal, 14)
                .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    Text("SÄKERHETSKOPIERING")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    Text(backupStatus)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(backupStatus.localizedCaseInsensitiveContains("misslyckades") ? .red : PoddyTheme.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 12))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("BAKGRUNDSUPPDATERING")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    Text(backgroundRefreshReport)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(PoddyTheme.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 12))
                    Text("iOS bestämmer när bakgrundsjobbet körs. Här ser du om det faktiskt startat, hur många flöden som hann behandlas och om jobbet avbröts.")
                        .font(.system(size: 11))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("SENASTE RSS-FEL")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                        Spacer()
                        Text("\(refreshFailures.count)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    if refreshFailures.isEmpty {
                        Text("Inga registrerade fel. Ett flöde tas bort från listan när en senare uppdatering lyckas.")
                            .font(.system(size: 12))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 12))
                    } else {
                        ForEach(refreshFailures) { failure in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(failure.podcastTitle)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Text(failure.message)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                                Text(failure.occurredAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 10))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                Text(failure.feedURL)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                                    .textSelection(.enabled)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("DATABASENS PLATS")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    ForEach(Array(configurations.enumerated()), id: \.offset) { index, config in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Konfiguration \(index + 1)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(PoddyTheme.ink)
                            Text(config.url.path)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                            Text("App Group: \(config.groupAppContainerIdentifier ?? "ingen angiven")")
                                .font(.system(size: 11))
                                .textSelection(.enabled)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                            Text("Endast minne: \(config.isStoredInMemoryOnly ? "Ja" : "Nej")")
                                .font(.system(size: 11))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 14))
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("MÖJLIGA DATALAGER")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    ForEach(Array(candidateStoreReports().enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 12))
                    }
                }

                if !readErrors.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("LÄSFEL")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.1)
                        ForEach(Array(readErrors.enumerated()), id: \.offset) { _, error in
                            Text(error)
                                .font(.system(size: 12))
                                .textSelection(.enabled)
                        }
                    }
                    .foregroundStyle(.red)
                }

                Button(action: checkStore) {
                    Label("Kontrollera databasen igen", systemImage: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(PoddyTheme.accent, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }

                Button {
                    UIPasteboard.general.string = report
                } label: {
                    Label("Kopiera diagnostik", systemImage: "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(PoddyTheme.ink)
                }

                if let lastChecked {
                    Text("Senast kontrollerad: \(lastChecked.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 11))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                }
            }
            .padding(20)
        }
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .navigationTitle("Lagringsdiagnostik")
        .navigationBarTitleDisplayMode(.inline)
        .task { checkStore() }
    }

    private func symbol(for key: String) -> String {
        switch key {
        case "Prenumerationer": return "dot.radiowaves.left.and.right"
        case "Sparade avsnitt": return "waveform"
        case "Köposter", "Köposter utan avsnitt": return "text.line.first.and.arrowtriangle.forward"
        case "Spellistor": return "music.note.list"
        default: return "list.bullet"
        }
    }

    private func diagnosticRow(_ title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(PoddyTheme.accent)
                .frame(width: 28)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(PoddyTheme.ink)
            Spacer()
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(PoddyTheme.ink)
        }
        .padding(14)
    }

    /// Inspects only known candidate SwiftData locations. It never opens,
    /// copies, migrates, deletes, or modifies a store.
    private func candidateStoreReports() -> [String] {
        let fileManager = FileManager.default
        var candidates: [(label: String, url: URL)] = []

        for config in configurations {
            candidates.append(("Aktivt Poddy-datalager", config.url))
        }

        var seen = Set<String>()
        return candidates.compactMap { candidate in
            let path = candidate.url.standardizedFileURL.path
            guard seen.insert(path).inserted else { return nil }
            let exists = fileManager.fileExists(atPath: path)
            guard exists else {
                return "\(candidate.label): saknas — \(path)"
            }
            let values = try? candidate.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values?.fileSize.map { "\($0) byte" } ?? "storlek okänd"
            let modified = values?.contentModificationDate?.formatted(date: .abbreviated, time: .shortened) ?? "datum okänt"
            let walExists = fileManager.fileExists(atPath: path + "-wal")
            let shmExists = fileManager.fileExists(atPath: path + "-shm")
            return "\(candidate.label): finns, \(size), ändrad \(modified), WAL \(walExists ? "ja" : "nej"), SHM \(shmExists ? "ja" : "nej") — \(path)"
        }
    }

    private func checkStore() {
        refreshFailures = PodcastLibraryService.refreshFailures()
        notificationReport = PodcastLibraryService.notificationDiagnostics()
        let defaults = UserDefaults.standard
        let started = defaults.object(forKey: "poddy.backgroundRefresh.lastStartedAt") as? Date
        let finished = defaults.object(forKey: "poddy.backgroundRefresh.lastFinishedAt") as? Date
        let attempted = defaults.object(forKey: "poddy.backgroundRefresh.lastAttemptedCount") as? Int
        let succeeded = defaults.object(forKey: "poddy.backgroundRefresh.lastSucceededCount") as? Int
        let failed = defaults.stringArray(forKey: "poddy.backgroundRefresh.lastFailedFeeds") ?? []
        let expired = defaults.bool(forKey: "poddy.backgroundRefresh.lastExpired")
        if let started {
            backgroundRefreshReport = [
                "Start: \(started.formatted(date: .abbreviated, time: .shortened))",
                "Slut: \(finished?.formatted(date: .abbreviated, time: .shortened) ?? "saknas")",
                "Behandlade flöden: \(attempted ?? 0)",
                "Lyckade: \(succeeded ?? 0)",
                "Misslyckade: \(failed.count)",
                "Avbrutet av iOS: \(expired ? "ja" : "nej")",
                failed.isEmpty ? nil : "Fel: " + failed.joined(separator: " | ")
            ].compactMap { $0 }.joined(separator: "\n")
        } else {
            backgroundRefreshReport = "Ingen bakgrundskörning har registrerats på den här installationen."
        }
        backupStatus = configurations.first.map { PodcastStoreBackup.statusDescription(storeURL: $0.url) } ?? "Ingen aktiv databas hittades."
        readErrors = []
        counts = [:]

        readCount("Prenumerationer") {
            try modelContext.fetchCount(FetchDescriptor<PodcastSubscription>())
        }
        readCount("Sparade avsnitt") {
            try modelContext.fetchCount(FetchDescriptor<StoredEpisode>())
        }
        readCount("Köposter") {
            try modelContext.fetchCount(FetchDescriptor<QueuedEpisode>())
        }
        readCount("Spellistor") {
            try modelContext.fetchCount(FetchDescriptor<PodcastPlaylist>())
        }
        readCount("Spellisteposter") {
            try modelContext.fetchCount(FetchDescriptor<PlaylistEpisode>())
        }

        do {
            let episodes = try modelContext.fetch(FetchDescriptor<StoredEpisode>())
            let queue = try modelContext.fetch(FetchDescriptor<QueuedEpisode>())
            let episodeIDs = Set(episodes.map(\.stableID))
            counts["Köposter utan avsnitt"] = String(queue.filter { !episodeIDs.contains($0.episodeID) }.count)
        } catch {
            counts["Köposter utan avsnitt"] = "kunde inte kontrolleras"
            readErrors.append("Kökontroll: \(error.localizedDescription)")
        }

        do {
            let episodes = try modelContext.fetch(FetchDescriptor<StoredEpisode>())
            let playlists = try modelContext.fetch(FetchDescriptor<PodcastPlaylist>())
            let memberships = try modelContext.fetch(FetchDescriptor<PlaylistEpisode>())
            let episodeIDs = Set(episodes.map(\.stableID))
            let playlistIDs = Set(playlists.map(\.id))
            let orphaned = memberships.filter {
                !episodeIDs.contains($0.episodeID) || !playlistIDs.contains($0.playlistID)
            }.count
            counts["Spellisteposter utan lista/avsnitt"] = String(orphaned)
        } catch {
            counts["Spellisteposter utan lista/avsnitt"] = "kunde inte kontrolleras"
            readErrors.append("Spellistekontroll: \(error.localizedDescription)")
        }

        lastChecked = .now
    }

    private func readCount(_ name: String, operation: () throws -> Int) {
        do {
            counts[name] = String(try operation())
        } catch {
            counts[name] = "fel"
            readErrors.append("\(name): \(error.localizedDescription)")
        }
    }
}

