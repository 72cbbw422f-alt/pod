import Foundation
import SQLite3
import XCTest
@testable import Poddy

final class PodcastStoreBackupTests: XCTestCase {
    func testCreatesIndependentVerifiedSnapshotOfStore() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyBackupTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(storeURL.path, &database), SQLITE_OK)
        guard let database else {
            XCTFail("Could not create fixture database")
            return
        }
        defer { sqlite3_close(database) }

        XCTAssertEqual(
            sqlite3_exec(database, "CREATE TABLE subscriptions (id TEXT PRIMARY KEY); INSERT INTO subscriptions VALUES ('fixture');", nil, nil, nil),
            SQLITE_OK
        )

        let snapshotURL = try PodcastStoreBackup.createSnapshot(storeURL: storeURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshotURL.path))
        XCTAssertEqual(snapshotURL.deletingLastPathComponent().lastPathComponent, "Backups")

        var snapshot: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(snapshotURL.path, &snapshot, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        guard let snapshot else {
            XCTFail("Could not open snapshot")
            return
        }
        defer { sqlite3_close(snapshot) }

        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(snapshot, "SELECT COUNT(*) FROM subscriptions WHERE id = 'fixture';", -1, &statement, nil), SQLITE_OK)
        guard let statement else {
            XCTFail("Could not prepare snapshot verification")
            return
        }
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(statement, 0), 1)
    }

    func testSnapshotNamesAreUniqueAcrossRapidCalls() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyBackupNames-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(storeURL.path, &database), SQLITE_OK)
        guard let database else {
            XCTFail("Could not create fixture database")
            return
        }
        sqlite3_close(database)

        let first = try PodcastStoreBackup.createSnapshot(storeURL: storeURL)
        let second = try PodcastStoreBackup.createSnapshot(storeURL: storeURL)
        XCTAssertNotEqual(first.lastPathComponent, second.lastPathComponent)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }
    func testRetentionKeepsOnlyMostRecentSnapshots() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyBackupRetention-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(storeURL.path, &database), SQLITE_OK)
        guard let database else {
            XCTFail("Could not create fixture database")
            return
        }
        sqlite3_close(database)

        let first = try PodcastStoreBackup.createSnapshot(storeURL: storeURL, keepLast: 2)
        Thread.sleep(forTimeInterval: 0.02)
        let second = try PodcastStoreBackup.createSnapshot(storeURL: storeURL, keepLast: 2)
        Thread.sleep(forTimeInterval: 0.02)
        let third = try PodcastStoreBackup.createSnapshot(storeURL: storeURL, keepLast: 2)

        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: third.path))

        let backupDirectory = root.appendingPathComponent("Backups", isDirectory: true)
        let snapshots = try FileManager.default.contentsOfDirectory(
            at: backupDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "sqlite" }
        XCTAssertEqual(snapshots.count, 2)
    }

    func testFailedSnapshotIsReportedWithoutTouchingMissingStore() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyBackupFailure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let missingStoreURL = root.appendingPathComponent("Missing.store")
        XCTAssertThrowsError(try PodcastStoreBackup.createSnapshot(storeURL: missingStoreURL))

        let status = PodcastStoreBackup.statusDescription(storeURL: missingStoreURL)
        XCTAssertTrue(status.localizedCaseInsensitiveContains("misslyckades"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingStoreURL.path))
    }

    func testStatusDetectsCorruptedSnapshot() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyBackupIntegrity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(storeURL.path, &database), SQLITE_OK)
        guard let database else {
            XCTFail("Could not create fixture database")
            return
        }
        sqlite3_close(database)

        let snapshotURL = try PodcastStoreBackup.createSnapshot(storeURL: storeURL)
        let validStatus = PodcastStoreBackup.statusDescription(storeURL: storeURL)
        XCTAssertTrue(validStatus.contains("Integritet: godkänd"))

        try Data("not a SQLite database".utf8).write(to: snapshotURL, options: .atomic)
        let corruptedStatus = PodcastStoreBackup.statusDescription(storeURL: storeURL)
        XCTAssertTrue(corruptedStatus.contains("Integritet: UNDERKÄND"))
    }

    func testZeroRetentionLimitStillKeepsOneVerifiedSnapshot() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyBackupMinimumRetention-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(storeURL.path, &database), SQLITE_OK)
        guard let database else {
            XCTFail("Could not create fixture database")
            return
        }
        XCTAssertEqual(
            sqlite3_exec(database, "CREATE TABLE keep_me (id INTEGER PRIMARY KEY); INSERT INTO keep_me VALUES (7);", nil, nil, nil),
            SQLITE_OK
        )
        sqlite3_close(database)

        let snapshotURL = try PodcastStoreBackup.createSnapshot(storeURL: storeURL, keepLast: 0)
        let backupDirectory = root.appendingPathComponent("Backups", isDirectory: true)
        let snapshots = try FileManager.default.contentsOfDirectory(
            at: backupDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "sqlite" }

        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots.first?.standardizedFileURL, snapshotURL.standardizedFileURL)

        var source: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(storeURL.path, &source, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        guard let source else {
            XCTFail("Could not reopen original store")
            return
        }
        defer { sqlite3_close(source) }

        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(source, "SELECT id FROM keep_me;", -1, &statement, nil), SQLITE_OK)
        guard let statement else {
            XCTFail("Could not inspect original store")
            return
        }
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(statement, 0), 7)
    }


    func testRestoreUsesVerifiedStagingAndKeepsPreRestoreSnapshot() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyRestoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        try execute("CREATE TABLE marker (value INTEGER); INSERT INTO marker VALUES (1);", at: storeURL)
        let selectedSnapshot = try PodcastStoreBackup.createSnapshot(storeURL: storeURL)

        try execute("UPDATE marker SET value = 2;", at: storeURL)
        let safetySnapshot = try PodcastStoreBackup.restoreSnapshot(
            snapshotURL: selectedSnapshot,
            storeURL: storeURL
        )

        XCTAssertEqual(try readMarker(at: storeURL), 1)
        XCTAssertNotNil(safetySnapshot)
        XCTAssertEqual(try readMarker(at: try XCTUnwrap(safetySnapshot)), 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: selectedSnapshot.path))
        let restoreStatus = PodcastStoreBackup.statusDescription(storeURL: storeURL)
        XCTAssertTrue(restoreStatus.contains(selectedSnapshot.lastPathComponent))
        XCTAssertTrue(restoreStatus.contains("Integritet: godkänd"))
    }

    func testRestoreDoesNotPruneTheSelectedOlderSnapshot() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyRestoreRetention-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        try execute("CREATE TABLE marker (value INTEGER); INSERT INTO marker VALUES (0);", at: storeURL)

        var snapshots: [URL] = []
        for value in 1...5 {
            try execute("UPDATE marker SET value = \(value);", at: storeURL)
            snapshots.append(try PodcastStoreBackup.createSnapshot(storeURL: storeURL))
            Thread.sleep(forTimeInterval: 0.02)
        }

        let selectedSnapshot = try XCTUnwrap(snapshots.first)
        try execute("UPDATE marker SET value = 99;", at: storeURL)
        _ = try PodcastStoreBackup.restoreSnapshot(snapshotURL: selectedSnapshot, storeURL: storeURL)

        XCTAssertTrue(FileManager.default.fileExists(atPath: selectedSnapshot.path))
        XCTAssertEqual(try readMarker(at: storeURL), 1)
    }

    func testQueuedRestoreRunsBeforeStoreOpensAndConsumesRequest() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyQueuedRestore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        try execute("CREATE TABLE marker (value INTEGER); INSERT INTO marker VALUES (10);", at: storeURL)
        let snapshot = try PodcastStoreBackup.createSnapshot(storeURL: storeURL)

        try execute("UPDATE marker SET value = 20;", at: storeURL)
        try PodcastStoreBackup.scheduleRestore(snapshotURL: snapshot, storeURL: storeURL)

        let requestURL = root.appendingPathComponent("restore-request.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: requestURL.path))

        let restoreError = PodcastStoreBackup.performPendingRestore(storeURL: storeURL)
        XCTAssertNil(restoreError)
        XCTAssertEqual(try readMarker(at: storeURL), 10)
        XCTAssertFalse(FileManager.default.fileExists(atPath: requestURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.path))
    }

    func testQueuedRestoreCanBeCancelledWithoutChangingStore() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyQueuedRestoreCancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        try execute("CREATE TABLE marker (value INTEGER); INSERT INTO marker VALUES (17);", at: storeURL)
        let snapshot = try PodcastStoreBackup.createSnapshot(storeURL: storeURL)
        try PodcastStoreBackup.scheduleRestore(snapshotURL: snapshot, storeURL: storeURL)

        XCTAssertTrue(PodcastStoreBackup.hasPendingRestore(storeURL: storeURL))
        try PodcastStoreBackup.cancelPendingRestore(storeURL: storeURL)

        XCTAssertFalse(PodcastStoreBackup.hasPendingRestore(storeURL: storeURL))
        XCTAssertEqual(try readMarker(at: storeURL), 17)
    }

    func testQueuedRestoreFailureKeepsOriginalAndConsumesRequest() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyQueuedRestoreFailure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        try execute("CREATE TABLE marker (value INTEGER); INSERT INTO marker VALUES (42);", at: storeURL)
        let snapshot = try PodcastStoreBackup.createSnapshot(storeURL: storeURL)
        try PodcastStoreBackup.scheduleRestore(snapshotURL: snapshot, storeURL: storeURL)

        try Data("corrupt after selection".utf8).write(to: snapshot, options: .atomic)
        let requestURL = root.appendingPathComponent("restore-request.json")

        let restoreError = PodcastStoreBackup.performPendingRestore(storeURL: storeURL)
        XCTAssertNotNil(restoreError)
        XCTAssertEqual(try readMarker(at: storeURL), 42)
        XCTAssertFalse(FileManager.default.fileExists(atPath: requestURL.path))
        XCTAssertTrue(PodcastStoreBackup.statusDescription(storeURL: storeURL).contains("misslyckades"))
    }

    func testCorruptRestoreSnapshotCannotChangeOriginalStore() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyRestoreRejectTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("PoddyStore.store")
        try execute("CREATE TABLE marker (value INTEGER); INSERT INTO marker VALUES (9);", at: storeURL)
        let corruptSnapshot = root.appendingPathComponent("corrupt.sqlite")
        try Data("not a SQLite database".utf8).write(to: corruptSnapshot)

        XCTAssertThrowsError(try PodcastStoreBackup.restoreSnapshot(
            snapshotURL: corruptSnapshot,
            storeURL: storeURL
        ))
        XCTAssertEqual(try readMarker(at: storeURL), 9)
    }

    private func execute(_ sql: String, at url: URL) throws {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        guard let database else { throw NSError(domain: "PodcastStoreBackupTests", code: 1) }
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK)
    }

    private func readMarker(at url: URL) throws -> Int {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        guard let database else { throw NSError(domain: "PodcastStoreBackupTests", code: 2) }
        defer { sqlite3_close(database) }

        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(database, "SELECT value FROM marker LIMIT 1;", -1, &statement, nil), SQLITE_OK)
        guard let statement else { throw NSError(domain: "PodcastStoreBackupTests", code: 3) }
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        return Int(sqlite3_column_int(statement, 0))
    }

}
