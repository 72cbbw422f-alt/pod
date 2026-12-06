import Foundation
import SQLite3

/// Creates verified point-in-time snapshots of Poddy's private SwiftData store.
/// The source is opened read-only; SQLite's backup API includes committed WAL data.
enum PodcastStoreBackup {
    private static let snapshotLock = NSLock()
    private static let statusLock = NSLock()

    private struct BackupStatus: Codable {
        let succeeded: Bool
        let date: Date
        let fileName: String?
        let message: String?
    }

    static func createSnapshot(storeURL: URL, keepLast: Int = 5) throws -> URL {
        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        do {
            let snapshot = try performSnapshot(storeURL: storeURL, keepLast: keepLast)
            writeStatus(
                BackupStatus(succeeded: true, date: .now, fileName: snapshot.lastPathComponent, message: nil),
                storeURL: storeURL
            )
            return snapshot
        } catch {
            writeStatus(
                BackupStatus(succeeded: false, date: .now, fileName: nil, message: error.localizedDescription),
                storeURL: storeURL
            )
            throw error
        }
    }



    struct Snapshot: Identifiable {
        let url: URL
        let date: Date
        var id: String { url.lastPathComponent }
    }

    private struct RestoreRequest: Codable {
        let fileName: String
        let requestedAt: Date
    }

    static func availableSnapshots(storeURL: URL) -> [Snapshot] {
        let directory = storeURL.deletingLastPathComponent()
            .appendingPathComponent("Backups", isDirectory: true)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        return urls.compactMap { url in
            guard url.pathExtension == "sqlite",
                  isIntegrityVerifiedSnapshot(at: url) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
            return Snapshot(url: url, date: date)
        }.sorted { $0.date > $1.date }
    }

    /// Queues a restore for the next process launch. The active SwiftData store
    /// is never replaced while its ModelContainer is alive.
    static func scheduleRestore(snapshotURL: URL, storeURL: URL) throws {
        let backupDirectory = storeURL.deletingLastPathComponent()
            .appendingPathComponent("Backups", isDirectory: true)
            .standardizedFileURL
        let source = snapshotURL.standardizedFileURL
        guard source.deletingLastPathComponent() == backupDirectory,
              source.pathExtension == "sqlite",
              isIntegrityVerifiedSnapshot(at: source) else {
            throw BackupError.invalidRestoreSnapshot
        }

        let request = RestoreRequest(fileName: source.lastPathComponent, requestedAt: .now)
        let requestURL = storeURL.deletingLastPathComponent()
            .appendingPathComponent("restore-request.json")
        let data = try JSONEncoder().encode(request)
        try data.write(to: requestURL, options: .atomic)
    }

    static func hasPendingRestore(storeURL: URL) -> Bool {
        let requestURL = storeURL.deletingLastPathComponent()
            .appendingPathComponent("restore-request.json")
        return FileManager.default.fileExists(atPath: requestURL.path)
    }

    static func cancelPendingRestore(storeURL: URL) throws {
        let requestURL = storeURL.deletingLastPathComponent()
            .appendingPathComponent("restore-request.json")
        guard FileManager.default.fileExists(atPath: requestURL.path) else { return }
        try FileManager.default.removeItem(at: requestURL)
    }

    /// Must be called before ModelContainer is constructed.
    /// Returns an error message for diagnostics; the app can still open the
    /// existing store if a queued restore cannot be completed.
    static func performPendingRestore(storeURL: URL) -> String? {
        let requestURL = storeURL.deletingLastPathComponent()
            .appendingPathComponent("restore-request.json")
        guard let data = try? Data(contentsOf: requestURL) else { return nil }

        do {
            let request = try JSONDecoder().decode(RestoreRequest.self, from: data)
            guard !request.fileName.contains("/"),
                  !request.fileName.contains("\\"),
                  request.fileName.hasSuffix(".sqlite") else {
                throw BackupError.invalidRestoreSnapshot
            }
            let snapshotURL = storeURL.deletingLastPathComponent()
                .appendingPathComponent("Backups", isDirectory: true)
                .appendingPathComponent(request.fileName)
            _ = try restoreSnapshot(snapshotURL: snapshotURL, storeURL: storeURL)
            try? FileManager.default.removeItem(at: requestURL)
            return nil
        } catch {
            try? FileManager.default.removeItem(at: requestURL)
            writeStatus(
                BackupStatus(succeeded: false, date: .now, fileName: nil,
                             message: "Återställningen kunde inte genomföras: \(error.localizedDescription)"),
                storeURL: storeURL
            )
            return error.localizedDescription
        }
    }

    /// Restores a verified snapshot while preserving the current store first.
    ///
    /// Call only before creating the SwiftData ModelContainer (or after fully
    /// tearing it down). Replacing a database with live SwiftData connections is unsafe.
    @discardableResult
    static func restoreSnapshot(snapshotURL: URL, storeURL: URL) throws -> URL? {
        snapshotLock.lock()
        defer { snapshotLock.unlock() }

        let manager = FileManager.default
        let source = snapshotURL.standardizedFileURL
        let destination = storeURL.standardizedFileURL
        guard source != destination,
              manager.fileExists(atPath: source.path),
              isIntegrityVerifiedSnapshot(at: source) else {
            throw BackupError.invalidRestoreSnapshot
        }

        let parent = destination.deletingLastPathComponent()
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        let token = UUID().uuidString
        let stagingURL = parent.appendingPathComponent(".Poddy-restore-\(token).sqlite")
        let rollbackURL = parent.appendingPathComponent(".Poddy-before-restore-\(token).store")
        defer { try? manager.removeItem(at: stagingURL) }

        try manager.copyItem(at: source, to: stagingURL)
        guard isIntegrityVerifiedSnapshot(at: stagingURL) else {
            throw BackupError.invalidRestoreSnapshot
        }

        let safetySnapshot = manager.fileExists(atPath: destination.path)
            // Do not run normal retention while restoring: it could delete the
            // older snapshot the user explicitly selected.
            ? try performSnapshot(storeURL: destination, keepLast: Int.max)
            : nil

        let sidecars = ["-wal", "-shm"].compactMap { suffix -> (URL, URL)? in
            let original = URL(fileURLWithPath: destination.path + suffix)
            guard manager.fileExists(atPath: original.path) else { return nil }
            let parked = URL(fileURLWithPath: original.path + ".pre-restore-\(token)")
            return (original, parked)
        }

        var originalMoved = false
        var restoredStoreInstalled = false
        var parkedSidecars: [(URL, URL)] = []
        do {
            if manager.fileExists(atPath: destination.path) {
                try manager.moveItem(at: destination, to: rollbackURL)
                originalMoved = true
            }
            for (original, parked) in sidecars {
                try manager.moveItem(at: original, to: parked)
                parkedSidecars.append((original, parked))
            }
            try manager.moveItem(at: stagingURL, to: destination)
            restoredStoreInstalled = true
        } catch {
            // Never remove the original if moving it to the rollback path failed.
            if restoredStoreInstalled {
                try? manager.removeItem(at: destination)
            }
            if originalMoved {
                try? manager.moveItem(at: rollbackURL, to: destination)
            }
            for (original, parked) in parkedSidecars.reversed() {
                try? manager.moveItem(at: parked, to: original)
            }
            throw BackupError.restoreFailed(error.localizedDescription)
        }

        guard isIntegrityVerifiedSnapshot(at: destination) else {
            if restoredStoreInstalled {
                try? manager.removeItem(at: destination)
            }
            if originalMoved {
                do {
                    try manager.moveItem(at: rollbackURL, to: destination)
                } catch {
                    if let safetySnapshot {
                        try? manager.copyItem(at: safetySnapshot, to: destination)
                    }
                }
            } else if let safetySnapshot {
                try? manager.copyItem(at: safetySnapshot, to: destination)
            }
            for (original, parked) in parkedSidecars.reversed() {
                try? manager.moveItem(at: parked, to: original)
            }
            throw BackupError.restoredStoreIntegrity
        }

        // Only discard rollback files after the replacement passes integrity.
        if originalMoved { try? manager.removeItem(at: rollbackURL) }
        for (_, parked) in parkedSidecars { try? manager.removeItem(at: parked) }

        // Point diagnostics at the snapshot that is now active. The selected
        // snapshot remains in Backups and is never deleted by the restore path.
        let backupDirectory = destination.deletingLastPathComponent()
            .appendingPathComponent("Backups", isDirectory: true)
            .standardizedFileURL
        if source.deletingLastPathComponent().standardizedFileURL == backupDirectory {
            writeStatus(
                BackupStatus(
                    succeeded: true,
                    date: .now,
                    fileName: source.lastPathComponent,
                    message: "Återställd från verifierad säkerhetskopia."
                ),
                storeURL: destination
            )
        }
        return safetySnapshot
    }

    static func statusDescription(storeURL: URL) -> String {
        let directory = storeURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        let statusURL = directory.appendingPathComponent("backup-status.json")
        guard let data = try? Data(contentsOf: statusURL),
              let status = try? JSONDecoder().decode(BackupStatus.self, from: data) else {
            return "Ingen registrerad säkerhetskopiering ännu."
        }
        let date = status.date.formatted(date: .abbreviated, time: .shortened)
        if status.succeeded {
            let snapshot = status.fileName ?? "okänd fil"
            let snapshotURL = directory.appendingPathComponent(snapshot)
            let exists = FileManager.default.fileExists(atPath: snapshotURL.path)
            let integrity = exists ? (isIntegrityVerifiedSnapshot(at: snapshotURL) ? "godkänd" : "UNDERKÄND") : "saknas"
            return "Senast lyckad: \(date). Fil: \(snapshot). Filen finns: \(exists ? "ja" : "nej"). Integritet: \(integrity)."
        }
        return "Senaste försöket misslyckades: \(date). \(status.message ?? "Okänt fel")"
    }

    /// Reopens the recorded snapshot read-only so diagnostics can detect a
    /// missing, replaced, or corrupted backup instead of checking its filename alone.
    private static func isIntegrityVerifiedSnapshot(at url: URL) -> Bool {
        var database: OpaquePointer?
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let database else {
            if let database { sqlite3_close(database) }
            return false
        }
        defer { sqlite3_close(database) }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "PRAGMA integrity_check;", -1, &statement, nil) == SQLITE_OK,
              let statement else {
            if let statement { sqlite3_finalize(statement) }
            return false
        }
        defer { sqlite3_finalize(statement) }

        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0),
              String(cString: value) == "ok" else {
            return false
        }
        return sqlite3_step(statement) == SQLITE_DONE
    }

    private static func writeStatus(_ status: BackupStatus, storeURL: URL) {
        let directory = storeURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        let statusURL = directory.appendingPathComponent("backup-status.json")
        statusLock.lock()
        defer { statusLock.unlock() }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(status)
            try data.write(to: statusURL, options: .atomic)
        } catch {
            // Diagnostics remain available even if status metadata cannot be written.
        }
    }

    private static func performSnapshot(storeURL: URL, keepLast: Int) throws -> URL {
        let manager = FileManager.default
        guard manager.fileExists(atPath: storeURL.path) else {
            throw BackupError.storeMissing
        }

        let backupDirectory = storeURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        try manager.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        let destination = backupDirectory.appendingPathComponent(
            "Poddy-" + String(Int(Date().timeIntervalSince1970)) + "-" + UUID().uuidString + ".sqlite"
        )

        var source: OpaquePointer?
        var target: OpaquePointer?
        guard sqlite3_open_v2(storeURL.path, &source, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let source else {
            if let source { sqlite3_close(source) }
            throw BackupError.sourceOpen
        }
        defer { sqlite3_close(source) }
        sqlite3_busy_timeout(source, 5_000)

        guard sqlite3_open_v2(destination.path, &target, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let target else {
            if let target { sqlite3_close(target) }
            throw BackupError.destinationOpen
        }
        defer { sqlite3_close(target) }
        sqlite3_busy_timeout(target, 5_000)

        guard let backup = sqlite3_backup_init(target, "main", source, "main") else {
            throw BackupError.backupStart
        }
        var step = sqlite3_backup_step(backup, -1)
        var retries = 0
        while (step == SQLITE_BUSY || step == SQLITE_LOCKED) && retries < 50 {
            sqlite3_sleep(100)
            step = sqlite3_backup_step(backup, -1)
            retries += 1
        }
        let finish = sqlite3_backup_finish(backup)
        guard step == SQLITE_DONE, finish == SQLITE_OK else {
            try? manager.removeItem(at: destination)
            throw BackupError.backupFailed
        }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(target, "PRAGMA integrity_check;", -1, &statement, nil) == SQLITE_OK,
              let statement else {
            try? manager.removeItem(at: destination)
            throw BackupError.integrity
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0),
              String(cString: value) == "ok" else {
            try? manager.removeItem(at: destination)
            throw BackupError.integrity
        }

        let backups = (try? manager.contentsOfDirectory(
            at: backupDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ))?.filter { $0.pathExtension == "sqlite" }.sorted {
            let lhs = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rhs = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lhs > rhs
        } ?? []
        for obsolete in backups.dropFirst(max(1, keepLast)) {
            try? manager.removeItem(at: obsolete)
        }
        return destination
    }

    private enum BackupError: LocalizedError {
        case storeMissing, sourceOpen, destinationOpen, backupStart, backupFailed, integrity, invalidRestoreSnapshot, restoredStoreIntegrity
        case restoreFailed(String)
        var errorDescription: String? {
            switch self {
            case .storeMissing: return "Poddy-databasen hittades inte."
            case .sourceOpen: return "Databasen kunde inte öppnas för säkerhetskopiering."
            case .destinationOpen: return "En säkerhetskopia kunde inte skapas."
            case .backupStart: return "SQLite kunde inte starta säkerhetskopieringen."
            case .backupFailed: return "SQLite kunde inte slutföra säkerhetskopieringen."
            case .integrity: return "Säkerhetskopian klarade inte integritetskontrollen."
            case .invalidRestoreSnapshot: return "Den valda återställningskopian saknas eller har underkänd integritet."
            case .restoredStoreIntegrity: return "Den återställda databasen klarade inte integritetskontrollen."
            case .restoreFailed(let reason): return "Återställningen avbröts och originalet återställdes: \(reason)"
            }
        }
    }
}
