import SwiftUI
import SwiftData
import UIKit
import SQLite3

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
    @State private var legacyBackupURL: URL?
    @State private var isCreatingLegacyBackup = false
    @State private var legacyBackupMessage: String?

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
        return """
        Poddy \(version) (\(build))
        Bundle ID: \(Bundle.main.bundleIdentifier ?? "okänt")

        \(countLines)

        \(configLines)

        Möjliga datalager:
        \(storeLines.isEmpty ? "inga sökvägar hittades" : storeLines.joined(separator: "\n"))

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

                VStack(alignment: .leading, spacing: 10) {
                    Text("ÄLDRE DATABAS – SÄKERHETSKOPIA")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    Text("Skapar en separat, skrivskyddad SQLite-säkerhetskopia av den tidigare App Group-databasen. Originalet öppnas inte av SwiftData och ändras inte.")
                        .font(.system(size: 12))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    Button {
                        createLegacyBackup()
                    } label: {
                        HStack {
                            if isCreatingLegacyBackup { ProgressView().tint(.white) }
                            else { Image(systemName: "externaldrive.badge.timemachine") }
                            Text(isCreatingLegacyBackup ? "Skapar säkerhetskopia…" : "Säkerhetskopiera äldre databas")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(PoddyTheme.accent, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                    }
                    .disabled(isCreatingLegacyBackup)
                    if let legacyBackupMessage {
                        Text(legacyBackupMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .textSelection(.enabled)
                    }
                    if let legacyBackupURL {
                        ShareLink(item: legacyBackupURL) {
                            Label("Dela säkerhetskopian", systemImage: "square.and.arrow.up")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 14))
                                .foregroundStyle(PoddyTheme.ink)
                        }
                    }
                }
                .padding(14)
                .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 18))
                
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

        if let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            candidates.append(("Appens Application Support", appSupport.appendingPathComponent("default.store")))
        }

        for config in configurations {
            candidates.append(("Aktuell SwiftData-konfiguration", config.url))
            if let groupID = config.groupAppContainerIdentifier,
               let groupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                let groupSupport = groupURL.appendingPathComponent("Library/Application Support", isDirectory: true)
                candidates.append(("Aktuell App Group " + groupID, groupSupport.appendingPathComponent("default.store")))
            }
        }

        // Build 45 reported this exact group identifier. Keep it as a
        // read-only legacy candidate so the new private store can be compared
        // with the former shared location without opening or changing it.
        let legacyGroupID = "group.3090daa7b8d8c75c.4"
        if let legacyGroupURL = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: legacyGroupID
        ) {
            let legacySupport = legacyGroupURL.appendingPathComponent(
                "Library/Application Support",
                isDirectory: true
            )
            candidates.append((
                "Tidigare App Group " + legacyGroupID,
                legacySupport.appendingPathComponent("default.store")
            ))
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

    /// Uses SQLite's online backup API against a read-only source handle.
    /// This includes committed WAL contents without modifying the legacy store.
    private func createLegacyBackup() {
        guard !isCreatingLegacyBackup else { return }
        isCreatingLegacyBackup = true
        legacyBackupURL = nil
        legacyBackupMessage = nil

        Task { @MainActor in
            do {
                let destinationURL = try await Task.detached(priority: .userInitiated) {
                let fileManager = FileManager.default
                let groupID = "group.3090daa7b8d8c75c.4"
                guard let groupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
                    throw LegacyBackupError.unavailable
                }
                let sourceURL = groupURL.appendingPathComponent("Library/Application Support/default.store")
                guard fileManager.fileExists(atPath: sourceURL.path) else {
                    throw LegacyBackupError.unavailable
                }

                let destinationURL = fileManager.temporaryDirectory
                    .appendingPathComponent("Poddy-Legacy-Backup-\(Int(Date().timeIntervalSince1970)).sqlite")
                var sourceDB: OpaquePointer?
                var destinationDB: OpaquePointer?
                let sourceResult = sqlite3_open_v2(sourceURL.path, &sourceDB, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
                guard sourceResult == SQLITE_OK, let sourceDB else {
                    if let sourceDB { sqlite3_close(sourceDB) }
                    throw LegacyBackupError.openSource
                }
                defer { sqlite3_close(sourceDB) }

                // Never back up an arbitrary database found in a shared
                // App Group. Confirm the two core Poddy entities first.
                var schemaStatement: OpaquePointer?
                guard sqlite3_prepare_v2(
                    sourceDB,
                    "SELECT name FROM sqlite_master WHERE type='table'",
                    -1,
                    &schemaStatement,
                    nil
                ) == SQLITE_OK, let schemaStatement else {
                    throw LegacyBackupError.invalidSchema
                }
                defer { sqlite3_finalize(schemaStatement) }
                var tableNames = Set<String>()
                while sqlite3_step(schemaStatement) == SQLITE_ROW {
                    if let name = sqlite3_column_text(schemaStatement, 0) {
                        tableNames.insert(String(cString: name).uppercased())
                    }
                }
                guard tableNames.contains(where: { $0.contains("PODCASTSUBSCRIPTION") }),
                      tableNames.contains(where: { $0.contains("STOREDEPISODE") }) else {
                    throw LegacyBackupError.invalidSchema
                }

                let destinationResult = sqlite3_open_v2(destinationURL.path, &destinationDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
                guard destinationResult == SQLITE_OK, let destinationDB else {
                    if let destinationDB { sqlite3_close(destinationDB) }
                    throw LegacyBackupError.openDestination
                }
                defer { sqlite3_close(destinationDB) }

                guard let backup = sqlite3_backup_init(destinationDB, "main", sourceDB, "main") else {
                    throw LegacyBackupError.backupStart
                }
                let stepResult = sqlite3_backup_step(backup, -1)
                let finishResult = sqlite3_backup_finish(backup)
                guard (stepResult == SQLITE_DONE || stepResult == SQLITE_OK), finishResult == SQLITE_OK else {
                    throw LegacyBackupError.backupFailed
                }

                var checkStatement: OpaquePointer?
                guard sqlite3_prepare_v2(destinationDB, "PRAGMA integrity_check;", -1, &checkStatement, nil) == SQLITE_OK,
                      let checkStatement else { throw LegacyBackupError.integrityCheck }
                defer { sqlite3_finalize(checkStatement) }
                guard sqlite3_step(checkStatement) == SQLITE_ROW,
                      let integrityText = sqlite3_column_text(checkStatement, 0),
                      String(cString: integrityText) == "ok" else {
                    throw LegacyBackupError.integrityCheck
                }

                return destinationURL
                }.value
                legacyBackupURL = destinationURL
                legacyBackupMessage = "Säkerhetskopian skapades och klarade SQLite-integritetskontrollen."
            } catch {
                legacyBackupMessage = "Säkerhetskopian kunde inte skapas: \(error.localizedDescription)"
            }
            isCreatingLegacyBackup = false
        }
    }

    private func checkStore() {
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


private enum LegacyBackupError: LocalizedError {
    case unavailable, openSource, invalidSchema, openDestination, backupStart, backupFailed, integrityCheck
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Den äldre databasen hittades inte."
        case .openSource: return "Den äldre databasen kunde inte öppnas skrivskyddat."
        case .invalidSchema: return "Databasen tillhör inte Poddy. Den innehåller inte Poddys prenumerations- och avsnittsmodeller. Ingen kopia skapades."
        case .openDestination: return "En separat säkerhetskopia kunde inte skapas."
        case .backupStart: return "SQLite kunde inte starta säkerhetskopieringen."
        case .backupFailed: return "SQLite kunde inte slutföra säkerhetskopieringen."
        case .integrityCheck: return "Säkerhetskopian klarade inte integritetskontrollen."
        }
    }
}

