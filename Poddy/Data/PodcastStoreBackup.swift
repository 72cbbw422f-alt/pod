import Foundation
import SQLite3

/// Creates verified point-in-time snapshots of Poddy's private SwiftData store.
/// The source is opened read-only; SQLite's backup API includes committed WAL data.
enum PodcastStoreBackup {
    static func createSnapshot(storeURL: URL, keepLast: Int = 5) throws -> URL {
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
        case storeMissing, sourceOpen, destinationOpen, backupStart, backupFailed, integrity
        var errorDescription: String? {
            switch self {
            case .storeMissing: return "Poddy-databasen hittades inte."
            case .sourceOpen: return "Databasen kunde inte öppnas för säkerhetskopiering."
            case .destinationOpen: return "En säkerhetskopia kunde inte skapas."
            case .backupStart: return "SQLite kunde inte starta säkerhetskopieringen."
            case .backupFailed: return "SQLite kunde inte slutföra säkerhetskopieringen."
            case .integrity: return "Säkerhetskopian klarade inte integritetskontrollen."
            }
        }
    }
}
