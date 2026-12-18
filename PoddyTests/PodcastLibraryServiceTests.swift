import XCTest
import SwiftData
@testable import Poddy

@MainActor
final class PodcastLibraryServiceTests: XCTestCase {
    private enum SynchronizationTimeout: Error {
        case conditionNotMet
    }

    /// Bound synchronization waits so a broken gate cannot hang CI forever.
    private func waitForCondition(
        timeout: TimeInterval = 2,
        condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                throw SynchronizationTimeout.conditionNotMet
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testFeedOperationGateSerializesWorkAndReleasesAfterFailure() async throws {
        enum ExpectedFailure: Error { case deliberate }

        let gate = PodcastFeedOperationGate()
        var firstOperationStarted = false
        var activeOperations = 0
        var maximumConcurrentOperations = 0

        let first = Task { @MainActor in
            try await gate.withLock {
                firstOperationStarted = true
                activeOperations += 1
                maximumConcurrentOperations = max(maximumConcurrentOperations, activeOperations)
                defer { activeOperations -= 1 }
                try await Task.sleep(for: .milliseconds(40))
                throw ExpectedFailure.deliberate
            }
        }

        try await waitForCondition { firstOperationStarted }

        let second = Task { @MainActor in
            try await gate.withLock {
                activeOperations += 1
                maximumConcurrentOperations = max(maximumConcurrentOperations, activeOperations)
                activeOperations -= 1
            }
        }

        do {
            try await first.value
            XCTFail("The first operation should fail")
        } catch is ExpectedFailure {
            // Expected: the gate must still release its next waiter.
        }

        try await second.value
        XCTAssertEqual(maximumConcurrentOperations, 1)
        XCTAssertEqual(activeOperations, 0)
    }

    func testFeedOperationGateReportsIdleOnlyAfterAllWaitersFinish() async throws {
        let gate = PodcastFeedOperationGate()
        var firstStarted = false
        let releaseFirst = Task { @MainActor in
            try await gate.withLock {
                firstStarted = true
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        try await waitForCondition { firstStarted }

        let waiting = Task { @MainActor in
            try await gate.withLock {}
        }
        try await waitForCondition { gate.pendingWaiterCount > 0 }

        XCTAssertFalse(gate.isIdle)
        try await releaseFirst.value
        try await waiting.value
        XCTAssertTrue(gate.isIdle)
        XCTAssertEqual(gate.pendingWaiterCount, 0)
    }

    func testFeedOperationGateCancelsWaiterWithoutWaitingForCurrentOperation() async throws {
        let gate = PodcastFeedOperationGate()
        var firstOperationStarted = false

        let first = Task { @MainActor in
            try await gate.withLock {
                firstOperationStarted = true
                try await Task.sleep(for: .milliseconds(250))
            }
        }

        try await waitForCondition { firstOperationStarted }

        let waiting = Task { @MainActor in
            try await gate.withLock {
                XCTFail("A cancelled waiter must not enter the protected operation")
            }
        }

        try await waitForCondition { gate.pendingWaiterCount > 0 }

        waiting.cancel()
        do {
            try await waiting.value
            XCTFail("The waiting operation should throw CancellationError")
        } catch is CancellationError {
            // Expected: cancellation removes the waiter immediately.
        }

        XCTAssertTrue(firstOperationStarted)
        try await first.value
    }

    func testAutomaticDownloadEligibilityRechecksInboxSaveAndPlayedState() throws {
        let eligible = StoredEpisode(
            stableID: "eligible", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Eligible", isInInbox: true, isAutomaticInboxEpisode: true
        )
        let archived = StoredEpisode(
            stableID: "archived", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Archived", isInInbox: false, isAutomaticInboxEpisode: true
        )
        let manuallySaved = StoredEpisode(
            stableID: "saved", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Saved", isSaved: true, isInInbox: true, isAutomaticInboxEpisode: true
        )
        let played = StoredEpisode(
            stableID: "played", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Played", isPlayed: true, isInInbox: true, isAutomaticInboxEpisode: true
        )

        XCTAssertTrue(PodcastLibraryService.isEligibleForAutomaticDownload(
            eligible, deleteAfterListening: false
        ))
        XCTAssertFalse(PodcastLibraryService.isEligibleForAutomaticDownload(
            archived, deleteAfterListening: false
        ))
        XCTAssertFalse(PodcastLibraryService.isEligibleForAutomaticDownload(
            manuallySaved, deleteAfterListening: false
        ))
        XCTAssertTrue(PodcastLibraryService.isEligibleForAutomaticDownload(
            played, deleteAfterListening: false
        ))
        XCTAssertFalse(PodcastLibraryService.isEligibleForAutomaticDownload(
            played, deleteAfterListening: true
        ))
    }

    func testEpisodeDownloadGateAllowsOnlyOneTransferPerEpisode() async {
        let gate = EpisodeDownloadGate()
        let firstEpisodeStarted = gate.begin("episode-1")
        let duplicateEpisodeStarted = gate.begin("episode-1")
        let secondEpisodeStarted = gate.begin("episode-2")
        XCTAssertTrue(firstEpisodeStarted)
        XCTAssertFalse(duplicateEpisodeStarted)
        XCTAssertTrue(secondEpisodeStarted)
        gate.finish("episode-1")
        let firstEpisodeRestarted = gate.begin("episode-1")
        XCTAssertTrue(firstEpisodeRestarted)
        gate.finish("episode-1")
        gate.finish("episode-2")
    }

    func testActivePlaybackEpisodeRemainsProtectedUntilSelectionChanges() {
        EpisodeDownloadService.setActivePlaybackEpisode("episode-paused")
        XCTAssertTrue(EpisodeDownloadService.isActivePlaybackEpisode("episode-paused"))
        XCTAssertFalse(EpisodeDownloadService.isActivePlaybackEpisode("another-episode"))

        // Pausing playback does not clear the selected episode registry.
        XCTAssertTrue(EpisodeDownloadService.isActivePlaybackEpisode("episode-paused"))

        EpisodeDownloadService.setActivePlaybackEpisode("next-episode")
        XCTAssertFalse(EpisodeDownloadService.isActivePlaybackEpisode("episode-paused"))
        XCTAssertTrue(EpisodeDownloadService.isActivePlaybackEpisode("next-episode"))

        EpisodeDownloadService.setActivePlaybackEpisode(nil)
        XCTAssertFalse(EpisodeDownloadService.isActivePlaybackEpisode("next-episode"))
    }

    func testSharedDownloadRemovalPreservesActivePlaybackFileAndMetadata() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyActiveDownload-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            EpisodeDownloadService.setActivePlaybackEpisode(nil)
            try? FileManager.default.removeItem(at: directory)
        }

        let file = directory.appendingPathComponent("active.mp3")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data([1, 2, 3])))
        let episode = StoredEpisode(
            stableID: "active-download-episode",
            podcastFeedURL: "https://example.com/feed.xml",
            podcastTitle: "Testpodden",
            title: "Aktivt avsnitt",
            downloadedAudioPath: file.path,
            downloadedAt: Date()
        )

        EpisodeDownloadService.setActivePlaybackEpisode(episode.stableID)
        EpisodeDownloadService.removeDownload(for: episode)

        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(episode.downloadedAudioPath, file.path)
        XCTAssertNotNil(episode.downloadedAt)
    }

    func testDownloadFileValidationRejectsMissingEmptyAndDirectoryPaths() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoddyDownloadFileValidation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let validFile = root.appendingPathComponent("valid.mp3")
        let emptyFile = root.appendingPathComponent("empty.mp3")
        let directory = root.appendingPathComponent("folder", isDirectory: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: validFile.path, contents: Data([1, 2, 3])))
        XCTAssertTrue(FileManager.default.createFile(atPath: emptyFile.path, contents: Data()))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)

        XCTAssertTrue(EpisodeDownloadService.hasUsableLocalFile(at: validFile.path))
        XCTAssertFalse(EpisodeDownloadService.hasUsableLocalFile(at: emptyFile.path))
        XCTAssertFalse(EpisodeDownloadService.hasUsableLocalFile(at: directory.path))
        XCTAssertFalse(EpisodeDownloadService.hasUsableLocalFile(at: root.appendingPathComponent("missing.mp3").path))
    }

    func testAutomaticDownloadCandidatesSupportsLargeCustomLimits() throws {
        let episodes = (1...75).map { index in
            StoredEpisode(
                stableID: "large-limit-\(index)",
                podcastFeedURL: "https://example.com/large-limit.xml",
                podcastTitle: "Stor katalog",
                title: "Avsnitt \(index)",
                audioURL: "https://example.com/audio-\(index).mp3",
                isInInbox: true,
                isAutomaticInboxEpisode: true
            )
        }

        let cappedAt51 = PodcastLibraryService.automaticDownloadCandidates(
            from: episodes,
            limit: 51,
            deleteAfterListening: false
        )
        let cappedAt75 = PodcastLibraryService.automaticDownloadCandidates(
            from: episodes,
            limit: 75,
            deleteAfterListening: false
        )

        XCTAssertEqual(cappedAt51.count, 51)
        XCTAssertEqual(cappedAt75.count, 75)
        XCTAssertEqual(cappedAt51.first?.stableID, "large-limit-1")
        XCTAssertEqual(cappedAt51.last?.stableID, "large-limit-51")
    }

    func testAutomaticDownloadLimitCountsExistingAutomaticDownloads() throws {
        let eligibleOne = StoredEpisode(
            stableID: "one", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Ett", audioURL: "https://example.com/one.mp3",
            isAutomaticInboxEpisode: true
        )
        let alreadySavedFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-saved-\(UUID().uuidString).mp3")
        let downloadedFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-download-\(UUID().uuidString).mp3")
        let playedDownloadedFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-played-\(UUID().uuidString).mp3")
        for file in [alreadySavedFile, downloadedFile, playedDownloadedFile] {
            XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data([1, 2, 3])))
        }
        defer {
            for file in [alreadySavedFile, downloadedFile, playedDownloadedFile] {
                try? FileManager.default.removeItem(at: file)
            }
        }

        let alreadySaved = StoredEpisode(
            stableID: "saved", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Manuellt sparat", audioURL: "https://example.com/saved.mp3",
            isSaved: true, isAutomaticInboxEpisode: true,
            downloadedAudioPath: alreadySavedFile.path
        )
        let alreadyDownloaded = StoredEpisode(
            stableID: "downloaded", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Nedladdat", audioURL: "https://example.com/downloaded.mp3",
            isAutomaticInboxEpisode: true, downloadedAudioPath: downloadedFile.path
        )
        let playedButRetained = StoredEpisode(
            stableID: "played-retained", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Lyssnat men behållet", audioURL: "https://example.com/played.mp3",
            isPlayed: true, isAutomaticInboxEpisode: true,
            downloadedAudioPath: playedDownloadedFile.path
        )
        let staleDownloadPath = StoredEpisode(
            stableID: "stale", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Saknad fil med gammal sökväg",
            audioURL: "https://example.com/recover.mp3",
            isAutomaticInboxEpisode: true,
            downloadedAudioPath: downloadedFile.appendingPathExtension("missing").path
        )
        let missingAudioURL = StoredEpisode(
            stableID: "missing", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Saknar ljudadress", isAutomaticInboxEpisode: true
        )
        let eligibleTwo = StoredEpisode(
            stableID: "two", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Två", audioURL: "https://example.com/two.mp3",
            isAutomaticInboxEpisode: true
        )
        let archivedAutomaticEpisode = StoredEpisode(
            stableID: "archived-auto", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Arkiverat automatiskt avsnitt",
            audioURL: "https://example.com/archived.mp3",
            isInInbox: false,
            isAutomaticInboxEpisode: true
        )
        let episodes = [
            alreadySaved, alreadyDownloaded, playedButRetained,
            missingAudioURL, eligibleOne, staleDownloadPath, eligibleTwo,
            archivedAutomaticEpisode
        ]

        let limited = PodcastLibraryService.automaticDownloadCandidates(
            from: episodes, limit: 3, deleteAfterListening: false
        )
        let limitedToFour = PodcastLibraryService.automaticDownloadCandidates(
            from: episodes, limit: 4, deleteAfterListening: false
        )
        let disabled = PodcastLibraryService.automaticDownloadCandidates(
            from: episodes, limit: 0, deleteAfterListening: false
        )

        // Two active automatic files occupy two of the three/four slots.
        // The manually saved file is deliberately excluded from the quota.
        XCTAssertEqual(limited.map(\.stableID), ["one"])
        XCTAssertEqual(limitedToFour.map(\.stableID), ["one", "stale"])
        XCTAssertTrue(disabled.isEmpty, "A limit of zero must disable automatic downloads.")
    }

    func testPlayedAutomaticEpisodesFollowDeleteAfterListeningSetting() throws {
        let retainedFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-played-\(UUID().uuidString).mp3")
        XCTAssertTrue(FileManager.default.createFile(atPath: retainedFile.path, contents: Data([1, 2, 3])))
        defer { try? FileManager.default.removeItem(at: retainedFile) }

        let playedAndDownloaded = StoredEpisode(
            stableID: "played-downloaded", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Lyssnat och nedladdat", audioURL: "https://example.com/played.mp3",
            isPlayed: true, isAutomaticInboxEpisode: true,
            downloadedAudioPath: retainedFile.path
        )
        let playedButMissing = StoredEpisode(
            stableID: "played-missing", podcastFeedURL: "feed", podcastTitle: "Test",
            title: "Lyssnat men fil saknas", audioURL: "https://example.com/missing.mp3",
            isPlayed: true, isAutomaticInboxEpisode: true,
            downloadedAudioPath: retainedFile.appendingPathExtension("missing").path
        )
        let episodes = [playedAndDownloaded, playedButMissing]

        let keepAfterListening = PodcastLibraryService.automaticDownloadCandidates(
            from: episodes, limit: 1, deleteAfterListening: false
        )
        let keepWithAvailableSlot = PodcastLibraryService.automaticDownloadCandidates(
            from: episodes, limit: 2, deleteAfterListening: false
        )
        let deleteAfterListening = PodcastLibraryService.automaticDownloadCandidates(
            from: episodes, limit: 1, deleteAfterListening: true
        )

        // A retained played download consumes one slot. A missing played file
        // is eligible again when capacity is available. With deletion enabled,
        // played episodes are not downloaded again.
        XCTAssertTrue(keepAfterListening.isEmpty)
        XCTAssertEqual(keepWithAvailableSlot.map(\.stableID), ["played-missing"])
        XCTAssertTrue(deleteAfterListening.isEmpty)
    }

    func testEffectivePodcastPreferencesRespectGlobalAndIndividualModes() {
        let subscription = PodcastSubscription(feedURL: "https://example.com/feed.xml", title: "Test")

        // Existing subscriptions in individual mode must keep their own values,
        // even when the shared defaults change.
        subscription.usesGlobalNotifications = false
        subscription.notificationsEnabled = false
        subscription.usesGlobalAutomaticDownloads = false
        subscription.automaticDownloadsEnabled = true
        subscription.usesGlobalDeleteAfterListening = false
        subscription.deleteAfterListening = true
        subscription.usesGlobalEpisodeLimit = false
        subscription.episodeLimit = 5
        subscription.usesGlobalIntroSkip = false
        subscription.introSkipSeconds = 15
        subscription.usesGlobalOutroSkip = false
        subscription.outroSkipSeconds = 30
        subscription.usesGlobalPlaybackRate = false
        subscription.podcastPlaybackRate = 1.5
        subscription.usesGlobalVoiceBoost = false
        subscription.podcastVoiceBoostEnabled = true

        XCTAssertFalse(subscription.effectiveNotificationsEnabled(globalDefault: true))
        XCTAssertTrue(subscription.effectiveAutomaticDownloadsEnabled(globalDefault: false))
        XCTAssertTrue(subscription.effectiveDeleteAfterListening(globalDefault: false))
        XCTAssertEqual(subscription.effectiveEpisodeLimit(globalDefault: 20), 5)
        XCTAssertEqual(subscription.effectiveIntroSkipSeconds(globalDefault: 45), 15)
        XCTAssertEqual(subscription.effectiveOutroSkipSeconds(globalDefault: 60), 30)
        XCTAssertEqual(subscription.effectivePlaybackRate(globalDefault: 2.0), 1.5)
        XCTAssertTrue(subscription.effectiveVoiceBoostEnabled(globalDefault: false))

        // Switching to global mode changes only the mode flag; the saved
        // individual values remain available if the listener switches back.
        subscription.usesGlobalNotifications = true
        subscription.usesGlobalAutomaticDownloads = true
        subscription.usesGlobalDeleteAfterListening = true
        subscription.usesGlobalEpisodeLimit = true
        subscription.usesGlobalIntroSkip = true
        subscription.usesGlobalOutroSkip = true
        subscription.usesGlobalPlaybackRate = true
        subscription.usesGlobalVoiceBoost = true

        XCTAssertTrue(subscription.effectiveNotificationsEnabled(globalDefault: true))
        XCTAssertFalse(subscription.effectiveAutomaticDownloadsEnabled(globalDefault: false))
        XCTAssertFalse(subscription.effectiveDeleteAfterListening(globalDefault: false))
        XCTAssertEqual(subscription.effectiveEpisodeLimit(globalDefault: 20), 20)
        XCTAssertEqual(subscription.effectiveIntroSkipSeconds(globalDefault: 45), 45)
        XCTAssertEqual(subscription.effectiveOutroSkipSeconds(globalDefault: 60), 60)
        XCTAssertEqual(subscription.effectivePlaybackRate(globalDefault: 2.0), 2.0)
        XCTAssertFalse(subscription.effectiveVoiceBoostEnabled(globalDefault: false))

        XCTAssertFalse(subscription.notificationsEnabled)
        XCTAssertTrue(subscription.automaticDownloadsEnabled)
        XCTAssertTrue(subscription.deleteAfterListening)
        XCTAssertEqual(subscription.episodeLimit, 5)
        XCTAssertEqual(subscription.introSkipSeconds, 15)
        XCTAssertEqual(subscription.outroSkipSeconds, 30)
        XCTAssertEqual(subscription.podcastPlaybackRate, 1.5)
        XCTAssertTrue(subscription.podcastVoiceBoostEnabled)
    }

    func testConcurrentAutomaticQueuesRespectSinglePodcastSlot() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/concurrent-queues.xml"
        let subscription = PodcastSubscription(feedURL: feedURL, title: "Samtidiga köer")
        subscription.usesGlobalAutomaticDownloads = false
        subscription.automaticDownloadsEnabled = true
        subscription.usesGlobalEpisodeLimit = false
        subscription.episodeLimit = 1
        context.insert(subscription)

        let episodes = (1...2).map { index in
            StoredEpisode(
                stableID: "\(feedURL)#episode-\(index)",
                podcastFeedURL: feedURL,
                podcastTitle: "Samtidiga köer",
                title: "Avsnitt \(index)",
                audioURL: "https://example.com/audio/concurrent-\(index).mp3",
                publishedAt: Date(timeIntervalSince1970: TimeInterval(20_000 - index)),
                isInInbox: true,
                isAutomaticInboxEpisode: true
            )
        }
        episodes.forEach(context.insert)
        try context.save()

        var transferContinuation: CheckedContinuation<URL, Never>?
        var firstTransferStarted = false
        var transferCount = 0
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-concurrent-queues-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("episode.mp3")
        defer {
            transferContinuation?.resume(returning: file)
            try? FileManager.default.removeItem(at: directory)
        }

        let firstQueue = Task { @MainActor in
            try await PodcastLibraryService.runAutomaticDownloads(for: feedURL, in: context) { _ in
                transferCount += 1
                return await withCheckedContinuation { continuation in
                    transferContinuation = continuation
                    firstTransferStarted = true
                }
            }
        }
        try await waitForCondition { firstTransferStarted }

        try await PodcastLibraryService.runAutomaticDownloads(for: feedURL, in: context) { _ in
            transferCount += 1
            return file
        }

        XCTAssertEqual(transferCount, 1, "A second queue must not consume a slot already reserved by the first.")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data([1, 2, 3])))
        transferContinuation?.resume(returning: file)
        transferContinuation = nil
        try await firstQueue.value

        XCTAssertEqual(episodes.filter { $0.downloadedAudioPath != nil }.count, 1)
    }

    func testAutomaticDownloadReservationsEnforcePerPodcastCap() {
        let feedURL = "https://example.com/reservation-cap.xml"

        XCTAssertTrue(PodcastLibraryService.reserveAutomaticDownloadSlot(
            feedURL: feedURL,
            episodeID: "episode-1",
            limit: 1,
            activeDownloadCount: 0
        ))
        XCTAssertFalse(PodcastLibraryService.reserveAutomaticDownloadSlot(
            feedURL: feedURL,
            episodeID: "episode-2",
            limit: 1,
            activeDownloadCount: 0
        ))
        XCTAssertFalse(PodcastLibraryService.reserveAutomaticDownloadSlot(
            feedURL: feedURL,
            episodeID: "episode-1",
            limit: 1,
            activeDownloadCount: 0
        ))

        PodcastLibraryService.releaseAutomaticDownloadSlot(
            feedURL: feedURL,
            episodeID: "episode-1"
        )
        XCTAssertTrue(PodcastLibraryService.reserveAutomaticDownloadSlot(
            feedURL: feedURL,
            episodeID: "episode-2",
            limit: 1,
            activeDownloadCount: 0
        ))

        // Limits are per podcast, not shared across the whole library.
        XCTAssertTrue(PodcastLibraryService.reserveAutomaticDownloadSlot(
            feedURL: "https://example.com/another-podcast.xml",
            episodeID: "episode-1",
            limit: 1,
            activeDownloadCount: 0
        ))

        PodcastLibraryService.releaseAutomaticDownloadSlot(
            feedURL: feedURL,
            episodeID: "episode-2"
        )
        PodcastLibraryService.releaseAutomaticDownloadSlot(
            feedURL: "https://example.com/another-podcast.xml",
            episodeID: "episode-1"
        )
    }

    func testChangingAutomaticDownloadLimitToZeroStopsSuspendedQueue() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/change-limit-in-flight.xml"
        let subscription = PodcastSubscription(feedURL: feedURL, title: "Ändrad gräns")
        subscription.usesGlobalAutomaticDownloads = false
        subscription.automaticDownloadsEnabled = true
        subscription.usesGlobalEpisodeLimit = false
        subscription.episodeLimit = 3
        context.insert(subscription)

        let episodes = (1...3).map { index in
            StoredEpisode(
                stableID: "\(feedURL)#episode-\(index)",
                podcastFeedURL: feedURL,
                podcastTitle: "Ändrad gräns",
                title: "Avsnitt \(index)",
                audioURL: "https://example.com/audio/episode-\(index).mp3",
                publishedAt: Date(timeIntervalSince1970: TimeInterval(10_000 - index)),
                isInInbox: true,
                isAutomaticInboxEpisode: true
            )
        }
        episodes.forEach(context.insert)
        try context.save()

        var transferContinuation: CheckedContinuation<URL, Never>?
        var transferStarted = false
        var transferCount = 0
        let lateDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-change-limit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: lateDirectory, withIntermediateDirectories: true)
        let lateFile = lateDirectory.appendingPathComponent("late.mp3")
        defer {
            transferContinuation?.resume(returning: lateFile)
            try? FileManager.default.removeItem(at: lateDirectory)
        }

        let transfer = Task { @MainActor in
            try await PodcastLibraryService.runAutomaticDownloads(
                for: feedURL,
                in: context
            ) { _ in
                transferCount += 1
                return await withCheckedContinuation { continuation in
                    transferContinuation = continuation
                    transferStarted = true
                }
            }
        }
        try await waitForCondition { transferStarted }

        // A setting change during a suspended network request must take effect
        // before the returned file is persisted or another candidate is started.
        subscription.episodeLimit = 0
        try context.save()
        XCTAssertTrue(FileManager.default.createFile(
            atPath: lateFile.path,
            contents: Data([1, 2, 3])
        ))
        transferContinuation?.resume(returning: lateFile)
        transferContinuation = nil
        try await transfer.value

        XCTAssertEqual(transferCount, 1, "No subsequent transfer may start after the cap is changed to zero.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: lateFile.path))
        XCTAssertTrue(episodes.allSatisfy { $0.downloadedAudioPath == nil })
        XCTAssertTrue(episodes.allSatisfy { $0.downloadedAt == nil })
    }

    func testReducingAutomaticDownloadLimitToOneStopsRemainingSuspendedQueue() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/reduce-limit-in-flight.xml"
        let subscription = PodcastSubscription(feedURL: feedURL, title: "Sänkt gräns")
        subscription.usesGlobalAutomaticDownloads = false
        subscription.automaticDownloadsEnabled = true
        subscription.usesGlobalEpisodeLimit = false
        subscription.episodeLimit = 3
        context.insert(subscription)

        let episodes = (1...3).map { index in
            StoredEpisode(
                stableID: "\(feedURL)#episode-\(index)",
                podcastFeedURL: feedURL,
                podcastTitle: "Sänkt gräns",
                title: "Avsnitt \(index)",
                audioURL: "https://example.com/audio/episode-\(index).mp3",
                publishedAt: Date(timeIntervalSince1970: TimeInterval(10_000 - index)),
                isInInbox: true,
                isAutomaticInboxEpisode: true
            )
        }
        episodes.forEach(context.insert)
        try context.save()

        var transferContinuation: CheckedContinuation<URL, Never>?
        var transferStarted = false
        var transferCount = 0
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-reduce-limit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let downloadedFile = directory.appendingPathComponent("episode.mp3")
        defer {
            transferContinuation?.resume(returning: downloadedFile)
            try? FileManager.default.removeItem(at: directory)
        }

        let transfer = Task { @MainActor in
            try await PodcastLibraryService.runAutomaticDownloads(
                for: feedURL,
                in: context
            ) { _ in
                transferCount += 1
                return await withCheckedContinuation { continuation in
                    transferContinuation = continuation
                    transferStarted = true
                }
            }
        }
        try await waitForCondition { transferStarted }

        // The in-flight episode may complete as the single permitted download,
        // but the remaining queued episodes must not start.
        subscription.episodeLimit = 1
        try context.save()
        XCTAssertTrue(FileManager.default.createFile(
            atPath: downloadedFile.path,
            contents: Data([1, 2, 3])
        ))
        transferContinuation?.resume(returning: downloadedFile)
        transferContinuation = nil
        try await transfer.value

        XCTAssertEqual(transferCount, 1, "The reduced cap must prevent any subsequent transfer.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: downloadedFile.path))
        XCTAssertEqual(episodes.filter { $0.downloadedAudioPath != nil }.count, 1)
        XCTAssertEqual(episodes.filter { $0.downloadedAt != nil }.count, 1)
    }

    func testUnsubscribeCompletesWhileAutomaticTransferIsSuspended() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/in-flight-unsubscribe.xml"
        let episodeID = "\(feedURL)#episode-1"
        let subscription = PodcastSubscription(feedURL: feedURL, title: "Pågående hämtning")
        subscription.automaticDownloadsEnabled = true
        // This test must reach the suspended transport after zero was redefined
        // as disabled; give the podcast an explicit positive automatic-download cap.
        subscription.usesGlobalEpisodeLimit = false
        subscription.episodeLimit = 1
        context.insert(subscription)
        let episode = StoredEpisode(
            stableID: episodeID,
            podcastFeedURL: feedURL,
            podcastTitle: "Pågående hämtning",
            title: "Avsnitt under hämtning",
            audioURL: "https://example.com/audio/episode-1.mp3",
            isInInbox: true,
            isAutomaticInboxEpisode: true
        )
        context.insert(episode)
        try context.save()

        var transferContinuation: CheckedContinuation<URL, Never>?
        var transferStarted = false
        let lateDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-late-unsubscribe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: lateDirectory, withIntermediateDirectories: true)
        let lateFile = lateDirectory.appendingPathComponent("late.mp3")
        defer {
            transferContinuation?.resume(returning: lateFile)
            // The service owns and removes the returned file after unsubscribe.
            // The test owns only this unique directory, avoiding a second removal
            // of the same file during XCTest teardown.
            try? FileManager.default.removeItem(at: lateDirectory)
        }

        // Exercise the real automatic-download operation. Only the network
        // transport is replaced, allowing the test to pause at the exact
        // suspension point without depending on an external audio host.
        let transfer = Task { @MainActor in
            try await PodcastLibraryService.runAutomaticDownloads(
                for: feedURL,
                in: context
            ) { _ in
                await withCheckedContinuation { continuation in
                    transferContinuation = continuation
                    transferStarted = true
                }
            }
        }
        try await waitForCondition { transferStarted }

        // This must finish without waiting for the suspended audio transfer.
        try await PodcastLibraryService.unsubscribe(feedURL: feedURL, in: context)
        XCTAssertFalse(episode.isInInbox)
        XCTAssertFalse(episode.isAutomaticInboxEpisode)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PodcastSubscription>()), 0)

        XCTAssertTrue(FileManager.default.createFile(
            atPath: lateFile.path,
            contents: Data([1, 2, 3])
        ))
        transferContinuation?.resume(returning: lateFile)
        transferContinuation = nil
        try await transfer.value

        XCTAssertFalse(FileManager.default.fileExists(atPath: lateFile.path))
        XCTAssertNil(episode.downloadedAudioPath)
        XCTAssertNil(episode.downloadedAt)
    }

    func testUnsubscribePreservesActivePlaybackDownloadUntilPlaybackMovesOn() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/active-unsubscribe.xml"
        let episodeID = "\(feedURL)#episode-1"
        let audioFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-active-unsubscribe-\(UUID().uuidString).mp3")
        XCTAssertTrue(FileManager.default.createFile(
            atPath: audioFile.path,
            contents: Data([1, 2, 3])
        ))
        defer {
            EpisodeDownloadService.setActivePlaybackEpisode(nil)
            try? FileManager.default.removeItem(at: audioFile)
        }

        context.insert(PodcastSubscription(feedURL: feedURL, title: "Aktiv uppspelning"))
        let episode = StoredEpisode(
            stableID: episodeID,
            podcastFeedURL: feedURL,
            podcastTitle: "Aktiv uppspelning",
            title: "Spelas fortfarande",
            isInInbox: true,
            isInCurrent: true,
            isAutomaticInboxEpisode: true,
            downloadedAudioPath: audioFile.path,
            downloadedAt: .now
        )
        context.insert(episode)
        try context.save()

        EpisodeDownloadService.setActivePlaybackEpisode(episodeID)
        try await PodcastLibraryService.unsubscribe(feedURL: feedURL, in: context)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PodcastSubscription>()), 0)
        XCTAssertFalse(episode.isInInbox)
        XCTAssertFalse(episode.isInCurrent)
        XCTAssertFalse(episode.isAutomaticInboxEpisode)
        XCTAssertEqual(episode.downloadedAudioPath, audioFile.path)
        XCTAssertNotNil(episode.downloadedAt)
        XCTAssertTrue(FileManager.default.fileExists(atPath: audioFile.path))

        // Once playback selects another episode, the retained file can be removed normally.
        EpisodeDownloadService.setActivePlaybackEpisode("next-episode")
        EpisodeDownloadService.removeDownload(for: episode)
        XCTAssertNil(episode.downloadedAudioPath)
        XCTAssertNil(episode.downloadedAt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioFile.path))
    }

    func testUnsubscribeRemovesFeedStateAndNormalizesRemainingQueue() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/unsubscribe.xml"
        let otherFeedURL = "https://example.com/other.xml"
        let episodeID = "\(feedURL)#episode-1"
        let audioFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-unsubscribe-\(UUID().uuidString).mp3")
        XCTAssertTrue(FileManager.default.createFile(
            atPath: audioFile.path,
            contents: Data([1, 2, 3])
        ))
        defer { try? FileManager.default.removeItem(at: audioFile) }

        context.insert(PodcastSubscription(feedURL: feedURL, title: "Ta bort"))
        let episode = StoredEpisode(
            stableID: episodeID,
            podcastFeedURL: feedURL,
            podcastTitle: "Ta bort",
            title: "Avsnitt",
            isInInbox: true,
            isInCurrent: true,
            isAutomaticInboxEpisode: true,
            downloadedAudioPath: audioFile.path,
            downloadedAt: .now
        )
        context.insert(episode)
        context.insert(QueuedEpisode(episodeID: episodeID, position: 0))
        context.insert(QueuedEpisode(episodeID: "\(otherFeedURL)#episode-2", position: 1))
        try context.save()

        try await PodcastLibraryService.unsubscribe(feedURL: feedURL, in: context)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PodcastSubscription>()), 0)
        XCTAssertFalse(episode.isInInbox)
        XCTAssertFalse(episode.isInCurrent)
        XCTAssertFalse(episode.isAutomaticInboxEpisode)
        XCTAssertNil(episode.downloadedAudioPath)
        XCTAssertNil(episode.downloadedAt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioFile.path))

        let remainingQueue = try context.fetch(
            FetchDescriptor<QueuedEpisode>(sortBy: [SortDescriptor(\.position, order: .forward)])
        )
        XCTAssertEqual(remainingQueue.count, 1)
        XCTAssertEqual(remainingQueue.first?.episodeID, "\(otherFeedURL)#episode-2")
        XCTAssertEqual(remainingQueue.first?.position, 0)
    }

    func testOPMLParserDeduplicatesFeedsAndAcceptsNestedOutlines() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <body>
            <outline text="Grupp">
              <outline text="Första" xmlUrl="https://example.com/feed.xml" />
              <outline text="Duplicerad" xmlUrl="https://EXAMPLE.com/feed.xml" />
              <outline text="Ogiltig" xmlUrl="file:///tmp/feed.xml" />
            </outline>
          </body>
        </opml>
        """
        let subscriptions = try OPMLParser.parse(data: Data(xml.utf8))
        XCTAssertEqual(subscriptions.count, 1)
        XCTAssertEqual(subscriptions.first?.feedURL.absoluteString, "https://example.com/feed.xml")
    }

    func testOPMLParserRejectsMalformedXML() {
        let xml = Data("<opml><body><outline".utf8)
        XCTAssertThrowsError(try OPMLParser.parse(data: xml))
    }

    func testOPMLParserRejectsDocumentsWithoutFeeds() {
        let xml = Data("<opml version=\"2.0\"><body><outline text=\"Folder\" /></body></opml>".utf8)
        XCTAssertThrowsError(try OPMLParser.parse(data: xml)) { error in
            guard case OPMLTransferError.noFeeds = error else { return XCTFail("Expected noFeeds") }
        }
    }

    func testOPMLExporterEscapesSubscriptionMetadataAndRoundTrips() throws {
        let subscription = PodcastSubscription(
            feedURL: "https://example.com/feed?a=1&b=2",
            title: "Rock & Roll <Live>"
        )
        let data = try OPMLExporter.data(from: [subscription])
        let xml = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(xml.contains("Rock &amp; Roll &lt;Live&gt;"))
        XCTAssertTrue(xml.contains("a=1&amp;b=2"))

        let imported = try OPMLParser.parse(data: data)
        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(imported.first?.title, "Rock & Roll <Live>")
        XCTAssertEqual(imported.first?.feedURL.absoluteString, "https://example.com/feed?a=1&b=2")
    }

    func testOPMLExporterRejectsEmptySubscriptions() {
        XCTAssertThrowsError(try OPMLExporter.data(from: [])) { error in
            guard case OPMLTransferError.noFeeds = error else { return XCTFail("Expected noFeeds") }
        }
    }

    private func makeContext() throws -> ModelContext {
        let schema = Schema([PodcastSubscription.self, StoredEpisode.self, QueuedEpisode.self])
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return ModelContext(container)
    }

    func testRollbackInDedicatedImportContextDoesNotDiscardLibraryChanges() throws {
        let libraryContext = try makeContext()
        let pendingSubscription = PodcastSubscription(
            feedURL: "https://example.com/pending-library-edit.xml",
            title: "Osparad biblioteksändring"
        )
        libraryContext.insert(pendingSubscription)

        let importContext = ModelContext(libraryContext.container)
        let failedImportSubscription = PodcastSubscription(
            feedURL: "https://example.com/failed-import.xml",
            title: "Misslyckad import"
        )
        importContext.insert(failedImportSubscription)
        importContext.rollback()

        let librarySubscriptions = try libraryContext.fetch(FetchDescriptor<PodcastSubscription>())
        XCTAssertTrue(
            librarySubscriptions.contains { $0.feedURL == pendingSubscription.feedURL },
            "Rolling back a feed-specific import must not discard pending library edits."
        )
        XCTAssertFalse(
            librarySubscriptions.contains { $0.feedURL == failedImportSubscription.feedURL },
            "Uncommitted changes from the failed import context must remain discarded."
        )
    }


    func testRefreshPreservesListenerStateAndUpdatesFeedMetadata() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/feed.xml"
        let stableID = "\(feedURL)#episode-1"
        let stored = StoredEpisode(
            stableID: stableID,
            podcastFeedURL: feedURL,
            podcastTitle: "Gammalt namn",
            title: "Gammal titel",
            isPlayed: true,
            isSaved: true,
            isInInbox: false,
            isInCurrent: true,
            playbackPosition: 245,
            downloadedAudioPath: "/tmp/episode.mp3",
            downloadedAt: Date(timeIntervalSince1970: 100)
        )
        context.insert(stored)

        let refreshed = ParsedPodcastFeed(
            id: feedURL,
            title: "Nytt poddnamn",
            summary: "Ny beskrivning",
            artworkURL: URL(string: "https://example.com/new-art.jpg"),
            episodes: [
                ParsedPodcastEpisode(
                    id: "episode-1",
                    title: "Uppdaterad avsnittstitel",
                    summary: "Uppdaterad text",
                    audioURL: URL(string: "https://example.com/new.mp3"),
                    chapterURL: URL(string: "https://example.com/chapters.json"),
                    publishedAt: Date(timeIntervalSince1970: 200),
                    duration: 900
                )
            ]
        )

        try await PodcastLibraryService.save(refreshed, in: context)

        let subscriptions = try context.fetch(FetchDescriptor<PodcastSubscription>())
        let episodes = try context.fetch(FetchDescriptor<StoredEpisode>())
        let result = try XCTUnwrap(episodes.first)

        XCTAssertEqual(subscriptions.count, 1)
        XCTAssertEqual(subscriptions.first?.title, "Nytt poddnamn")
        XCTAssertEqual(subscriptions.first?.summary, "Ny beskrivning")
        XCTAssertEqual(episodes.count, 1)
        XCTAssertEqual(result.title, "Uppdaterad avsnittstitel")
        XCTAssertEqual(result.summary, "Uppdaterad text")
        XCTAssertEqual(result.audioURL, "https://example.com/new.mp3")
        XCTAssertEqual(result.chapterURL, "https://example.com/chapters.json")
        XCTAssertEqual(result.isPlayed, true)
        XCTAssertEqual(result.isSaved, true)
        XCTAssertEqual(result.isInInbox, false)
        XCTAssertEqual(result.isInCurrent, true)
        XCTAssertEqual(result.playbackPosition, 245)
        XCTAssertEqual(result.downloadedAudioPath, "/tmp/episode.mp3")
        XCTAssertEqual(result.downloadedAt, Date(timeIntervalSince1970: 100))
    }

    func testImportingSameFeedTwiceDoesNotCreateDuplicateRecords() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/feed.xml"
        let episode = ParsedPodcastEpisode(
            id: "episode-1",
            title: "Avsnitt ett",
            summary: "",
            audioURL: URL(string: "https://example.com/one.mp3"),
            chapterURL: nil,
            publishedAt: nil,
            duration: nil
        )
        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Testpodden",
            summary: "",
            artworkURL: nil,
            episodes: [episode]
        )

        try await PodcastLibraryService.save(feed, in: context)
        try await PodcastLibraryService.save(feed, in: context)

        XCTAssertEqual(try context.fetch(FetchDescriptor<PodcastSubscription>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredEpisode>()).count, 1)
    }

    func testDisabledNewEpisodeFollowingKeepsDiscoveredReleaseOutOfInbox() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/not-following.xml"
        let subscription = PodcastSubscription(
            feedURL: feedURL,
            title: "Pausad bevakning",
            lastRefreshedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        subscription.followsNewEpisodes = false
        context.insert(subscription)

        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Pausad bevakning",
            summary: "",
            artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(
                    id: "new-release",
                    title: "Nytt men inte bevakat",
                    summary: "",
                    audioURL: nil,
                    chapterURL: nil,
                    publishedAt: Date(),
                    duration: nil
                )
            ]
        )

        let newReleaseIDs = try await PodcastLibraryService.save(feed, in: context)
        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<StoredEpisode>()).first)

        XCTAssertTrue(newReleaseIDs.isEmpty)
        XCTAssertFalse(stored.isInInbox)
        XCTAssertFalse(stored.isInCurrent)
        XCTAssertFalse(stored.isAutomaticInboxEpisode)
    }

    func testNewReleaseAutomaticallyEntersInboxAndCurrent() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/feed.xml"
        let oldEpisode = ParsedPodcastEpisode(
            id: "back-catalogue",
            title: "Äldre avsnitt",
            summary: "",
            audioURL: URL(string: "https://example.com/old.mp3"),
            chapterURL: nil,
            publishedAt: Date(timeIntervalSinceNow: -60 * 24 * 60 * 60),
            duration: nil
        )
        let initialFeed = ParsedPodcastFeed(
            id: feedURL,
            title: "Testpodden",
            summary: "",
            artworkURL: nil,
            episodes: [oldEpisode]
        )

        // The first subscription seeds Inbox with the full unplayed back catalogue.
        try await PodcastLibraryService.save(initialFeed, in: context)
        let initialEpisode = try XCTUnwrap(
            context.fetch(FetchDescriptor<StoredEpisode>()).first
        )
        XCTAssertTrue(initialEpisode.isInInbox)
        XCTAssertTrue(initialEpisode.isInCurrent)
        XCTAssertTrue(initialEpisode.isAutomaticInboxEpisode)

        let newEpisode = ParsedPodcastEpisode(
            id: "new-episode",
            title: "Nytt avsnitt",
            summary: "",
            audioURL: URL(string: "https://example.com/new.mp3"),
            chapterURL: nil,
            publishedAt: Date(),
            duration: nil
        )
        let refreshedFeed = ParsedPodcastFeed(
            id: feedURL,
            title: "Testpodden",
            summary: "",
            artworkURL: nil,
            episodes: [oldEpisode, newEpisode]
        )

        try await PodcastLibraryService.save(refreshedFeed, in: context)

        let episodes = try context.fetch(FetchDescriptor<StoredEpisode>())
        let stored = try XCTUnwrap(episodes.first { $0.stableID == "\(feedURL)#new-episode" })
        XCTAssertTrue(stored.isInInbox)
        XCTAssertTrue(stored.isAutomaticInboxEpisode)
        XCTAssertTrue(stored.isInCurrent)
        XCTAssertFalse(stored.isPlayed)
        XCTAssertFalse(stored.isSaved)
        XCTAssertEqual(stored.playbackPosition, 0)
    }


    func testReleasePublishedSeveralDaysAfterLastRefreshStillEntersInbox() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/delayed-refresh.xml"
        let lastRefresh = Date(timeIntervalSince1970: 1_700_000_000)
        context.insert(PodcastSubscription(
            feedURL: feedURL,
            title: "Försenad uppdatering",
            lastRefreshedAt: lastRefresh
        ))

        let releaseDate = lastRefresh.addingTimeInterval(4 * 24 * 60 * 60)
        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Försenad uppdatering",
            summary: "",
            artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(
                    id: "missed-window",
                    title: "Avsnitt efter fyra dagar",
                    summary: "",
                    audioURL: URL(string: "https://example.com/four-days.mp3"),
                    chapterURL: nil,
                    publishedAt: releaseDate,
                    duration: nil
                )
            ]
        )

        try await PodcastLibraryService.save(feed, in: context)

        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<StoredEpisode>()).first)
        XCTAssertTrue(stored.isInInbox)
        XCTAssertTrue(stored.isAutomaticInboxEpisode)
        XCTAssertTrue(stored.isInCurrent)
    }

    func testInitialImportPutsEntireBackCatalogueInInbox() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/archive.xml"
        let episodes = (1...427).map { index in
            ParsedPodcastEpisode(
                id: "episode-\(index)",
                title: "Avsnitt \(index)",
                summary: "",
                audioURL: URL(string: "https://example.com/\(index).mp3"),
                chapterURL: nil,
                publishedAt: Date(timeIntervalSince1970: TimeInterval(index * 86_400)),
                duration: nil
            )
        }
        let feed = ParsedPodcastFeed(
            id: feedURL, title: "Arkivpodden", summary: "", artworkURL: nil, episodes: episodes
        )

        try await PodcastLibraryService.save(feed, in: context)

        let stored = try context.fetch(FetchDescriptor<StoredEpisode>())
        XCTAssertEqual(stored.count, 427)
        XCTAssertTrue(stored.allSatisfy { $0.isInInbox })
        XCTAssertTrue(stored.allSatisfy { $0.isInCurrent })
        XCTAssertTrue(stored.allSatisfy { $0.isAutomaticInboxEpisode })
    }

    func testInitialArchiveAutomaticDownloadsRespectCustomLimitAndZero() async throws {
        let context = try makeContext()

        func makeFeed(_ feedURL: String) -> ParsedPodcastFeed {
            let episodes = (1...8).map { index in
                ParsedPodcastEpisode(
                    id: "episode-\(index)",
                    title: "Avsnitt \(index)",
                    summary: "",
                    audioURL: URL(string: "https://example.com/\(index).mp3"),
                    chapterURL: nil,
                    publishedAt: Date(timeIntervalSince1970: TimeInterval(index * 86_400)),
                    duration: nil
                )
            }
            return ParsedPodcastFeed(
                id: feedURL, title: "Arkivpodden", summary: "", artworkURL: nil, episodes: episodes
            )
        }

        let limitedFeedURL = "https://example.com/archive-limit-three.xml"
        try await PodcastLibraryService.save(makeFeed(limitedFeedURL), in: context)
        let limitedSubscription = try XCTUnwrap(
            context.fetch(FetchDescriptor<PodcastSubscription>(
                predicate: #Predicate { $0.feedURL == limitedFeedURL }
            )).first
        )
        limitedSubscription.usesGlobalAutomaticDownloads = false
        limitedSubscription.automaticDownloadsEnabled = true
        limitedSubscription.usesGlobalEpisodeLimit = false
        limitedSubscription.episodeLimit = 3
        try context.save()

        var limitedTransferCount = 0
        var downloadedFiles: [URL] = []
        try await PodcastLibraryService.runAutomaticDownloads(for: limitedFeedURL, in: context) { _ in
            limitedTransferCount += 1
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("poddy-limit-test-\(UUID().uuidString).mp3")
            XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data([1, 2, 3])))
            downloadedFiles.append(file)
            return file
        }
        defer {
            for file in downloadedFiles {
                try? FileManager.default.removeItem(at: file)
            }
        }

        XCTAssertEqual(limitedTransferCount, 3, "A custom limit of three must cap the initial archive downloads.")
        let limitedEpisodes = try context.fetch(FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == limitedFeedURL }
        ))
        XCTAssertEqual(limitedEpisodes.filter { $0.downloadedAudioPath != nil }.count, 3)

        let disabledFeedURL = "https://example.com/archive-limit-zero.xml"
        try await PodcastLibraryService.save(makeFeed(disabledFeedURL), in: context)
        let disabledSubscription = try XCTUnwrap(
            context.fetch(FetchDescriptor<PodcastSubscription>(
                predicate: #Predicate { $0.feedURL == disabledFeedURL }
            )).first
        )
        disabledSubscription.usesGlobalAutomaticDownloads = false
        disabledSubscription.automaticDownloadsEnabled = true
        disabledSubscription.usesGlobalEpisodeLimit = false
        disabledSubscription.episodeLimit = 0
        try context.save()

        var disabledTransferCount = 0
        try await PodcastLibraryService.runAutomaticDownloads(for: disabledFeedURL, in: context) { _ in
            disabledTransferCount += 1
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("poddy-zero-test-\(UUID().uuidString).mp3")
            XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data([1, 2, 3])))
            downloadedFiles.append(file)
            return file
        }

        XCTAssertEqual(disabledTransferCount, 0, "A custom limit of zero must prevent the transport from starting.")
        let disabledEpisodes = try context.fetch(FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == disabledFeedURL }
        ))
        XCTAssertTrue(disabledEpisodes.allSatisfy { $0.downloadedAudioPath == nil })
    }

    func testInitialArchiveAutomaticDownloadsRespectGlobalLimit() async throws {
        let defaults = UserDefaults.standard
        let keys = [
            "poddy.defaultAutomaticDownloadsEnabled",
            "poddy.defaultEpisodeLimit",
            "poddy.defaultDeleteAfterListening"
        ]
        let previousValues = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            for (key, value) in previousValues {
                if let value {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }

        defaults.set(true, forKey: "poddy.defaultAutomaticDownloadsEnabled")
        defaults.set(2, forKey: "poddy.defaultEpisodeLimit")
        defaults.set(false, forKey: "poddy.defaultDeleteAfterListening")

        let context = try makeContext()
        let feedURL = "https://example.com/archive-global-limit.xml"
        let episodes = (1...6).map { index in
            ParsedPodcastEpisode(
                id: "episode-\(index)",
                title: "Avsnitt \(index)",
                summary: "",
                audioURL: URL(string: "https://example.com/global/\(index).mp3"),
                chapterURL: nil,
                publishedAt: Date(timeIntervalSince1970: TimeInterval(index * 86_400)),
                duration: nil
            )
        }
        try await PodcastLibraryService.save(
            ParsedPodcastFeed(id: feedURL, title: "Globalgräns", summary: "", artworkURL: nil, episodes: episodes),
            in: context
        )

        let subscription = try XCTUnwrap(
            context.fetch(FetchDescriptor<PodcastSubscription>(
                predicate: #Predicate { $0.feedURL == feedURL }
            )).first
        )
        XCTAssertTrue(subscription.usesGlobalAutomaticDownloads)
        XCTAssertTrue(subscription.usesGlobalEpisodeLimit)

        var transferCount = 0
        var downloadedFiles: [URL] = []
        defer {
            for file in downloadedFiles {
                try? FileManager.default.removeItem(at: file)
            }
        }
        try await PodcastLibraryService.runAutomaticDownloads(for: feedURL, in: context) { _ in
            transferCount += 1
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("poddy-global-limit-\(UUID().uuidString).mp3")
            XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data([1, 2, 3])))
            downloadedFiles.append(file)
            return file
        }

        XCTAssertEqual(transferCount, 2, "A new subscription must obey the global numeric cap.")
        let stored = try context.fetch(FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL }
        ))
        XCTAssertEqual(stored.filter { $0.downloadedAudioPath != nil }.count, 2)
    }

    func testInitialArchiveAutomaticDownloadsRespectGlobalZeroLimit() async throws {
        let defaults = UserDefaults.standard
        let keys = [
            "poddy.defaultAutomaticDownloadsEnabled",
            "poddy.defaultEpisodeLimit",
            "poddy.defaultDeleteAfterListening"
        ]
        let previousValues = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            for (key, value) in previousValues {
                if let value {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }

        defaults.set(true, forKey: "poddy.defaultAutomaticDownloadsEnabled")
        defaults.set(0, forKey: "poddy.defaultEpisodeLimit")
        defaults.set(false, forKey: "poddy.defaultDeleteAfterListening")

        let context = try makeContext()
        let feedURL = "https://example.com/archive-global-zero.xml"
        let episodes = (1...5).map { index in
            ParsedPodcastEpisode(
                id: "episode-\\(index)",
                title: "Avsnitt \\(index)",
                summary: "",
                audioURL: URL(string: "https://example.com/global-zero/\\(index).mp3"),
                chapterURL: nil,
                publishedAt: Date(timeIntervalSince1970: TimeInterval(index * 86_400)),
                duration: nil
            )
        }
        try await PodcastLibraryService.save(
            ParsedPodcastFeed(id: feedURL, title: "Global nollgräns", summary: "", artworkURL: nil, episodes: episodes),
            in: context
        )

        let subscription = try XCTUnwrap(
            context.fetch(FetchDescriptor<PodcastSubscription>(
                predicate: #Predicate { $0.feedURL == feedURL }
            )).first
        )
        XCTAssertTrue(subscription.usesGlobalAutomaticDownloads)
        XCTAssertTrue(subscription.usesGlobalEpisodeLimit)

        var transferCount = 0
        try await PodcastLibraryService.runAutomaticDownloads(for: feedURL, in: context) { _ in
            transferCount += 1
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("poddy-global-zero-\\(UUID().uuidString).mp3")
            XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data([1, 2, 3])))
            return file
        }

        XCTAssertEqual(transferCount, 0, "A global limit of zero must prevent automatic transfers.")
        let stored = try context.fetch(FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.podcastFeedURL == feedURL }
        ))
        XCTAssertTrue(stored.allSatisfy { $0.downloadedAudioPath == nil })
        XCTAssertTrue(stored.allSatisfy { $0.downloadedAt == nil })
    }

    func testNewReleasesEnterInboxAndCurrentAutomatically() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/archive-selection.xml"
        let subscription = PodcastSubscription(feedURL: feedURL, title: "Arkivet", lastRefreshedAt: Date(timeIntervalSince1970: 10_000))
        context.insert(subscription)
        let items = (1...4).map { index in
            ParsedPodcastEpisode(
                id: "episode-\(index)", title: "Avsnitt \(index)", summary: "",
                audioURL: URL(string: "https://example.com/episode-\(index).mp3"),
                chapterURL: nil, publishedAt: Date(timeIntervalSince1970: TimeInterval(20_000 + index)), duration: nil
            )
        }
        try await PodcastLibraryService.save(
            ParsedPodcastFeed(id: feedURL, title: "Arkivet", summary: "", artworkURL: nil, episodes: items),
            in: context
        )
        let stored = try context.fetch(FetchDescriptor<StoredEpisode>())
        XCTAssertEqual(stored.count, 4)
        XCTAssertTrue(stored.allSatisfy { $0.isInInbox && $0.isInCurrent && $0.isAutomaticInboxEpisode })
        let selected = try XCTUnwrap(stored.first)
        try PodcastLibraryService.addToCurrent(selected, in: context)
        XCTAssertTrue(selected.isInInbox)
        XCTAssertTrue(selected.isInCurrent)
        XCTAssertFalse(selected.isAutomaticInboxEpisode)
        XCTAssertEqual(stored.filter { $0.isInInbox }.count, 4)
    }

    func testCurrentSelectionSurvivesRemovalFromInbox() async throws {
        let context = try makeContext()
        let episode = StoredEpisode(
            stableID: "https://example.com/feed.xml#selected",
            podcastFeedURL: "https://example.com/feed.xml",
            podcastTitle: "Testpodden",
            title: "Valt avsnitt",
            isInInbox: true,
            isInCurrent: true
        )
        context.insert(episode)
        episode.isInInbox = false
        try context.save()
        XCTAssertFalse(episode.isInInbox)
        XCTAssertTrue(episode.isInCurrent)
    }

    func testRefreshPromotesExistingAutomaticInboxAndPreservesManualSelection() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/legacy.xml"
        context.insert(PodcastSubscription(feedURL: feedURL, title: "Migrering"))
        let legacyAutomatic = StoredEpisode(
            stableID: "\(feedURL)#legacy-auto", podcastFeedURL: feedURL,
            podcastTitle: "Migrering", title: "Gammalt autoavsnitt",
            audioURL: "https://example.com/legacy-auto.mp3",
            isInInbox: true, isAutomaticInboxEpisode: true
        )
        let manual = StoredEpisode(
            stableID: "\(feedURL)#manual", podcastFeedURL: feedURL,
            podcastTitle: "Migrering", title: "Manuellt valt",
            isInInbox: true, isAutomaticInboxEpisode: false
        )
        context.insert(legacyAutomatic)
        context.insert(manual)
        let feed = ParsedPodcastFeed(
            id: feedURL, title: "Migrering", summary: "", artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(id: "legacy-auto", title: "Gammalt autoavsnitt", summary: "",
                                     audioURL: URL(string: "https://example.com/legacy-auto.mp3"),
                                     chapterURL: nil, publishedAt: nil, duration: nil)
            ]
        )
        try await PodcastLibraryService.save(feed, in: context)
        XCTAssertTrue(legacyAutomatic.isInInbox)
        XCTAssertTrue(legacyAutomatic.isInCurrent)
        XCTAssertTrue(legacyAutomatic.isAutomaticInboxEpisode)
        XCTAssertTrue(manual.isInInbox)
        XCTAssertTrue(manual.isInCurrent)
        XCTAssertFalse(manual.isAutomaticInboxEpisode)
    }

    func testUndatedEpisodeDiscoveredAfterSubscriptionEntersInboxAndCurrent() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/undated.xml"
        context.insert(PodcastSubscription(
            feedURL: feedURL,
            title: "Utan datum",
            lastRefreshedAt: Date(timeIntervalSince1970: 10_000)
        ))
        context.insert(StoredEpisode(
            stableID: "\(feedURL)#known-old",
            podcastFeedURL: feedURL,
            podcastTitle: "Utan datum",
            title: "Tidigare känt avsnitt",
            publishedAt: Date(timeIntervalSince1970: 9_000),
            isInInbox: false,
            isInCurrent: false
        ))
        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Utan datum",
            summary: "",
            artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(
                    id: "unknown-date",
                    title: "Datum saknas",
                    summary: "",
                    audioURL: URL(string: "https://example.com/unknown.mp3"),
                    chapterURL: nil,
                    publishedAt: nil,
                    duration: nil
                ),
                ParsedPodcastEpisode(
                    id: "known-old",
                    title: "Tidigare känt avsnitt",
                    summary: "",
                    audioURL: URL(string: "https://example.com/old.mp3"),
                    chapterURL: nil,
                    publishedAt: Date(timeIntervalSince1970: 9_000),
                    duration: nil
                )
            ]
        )

        try await PodcastLibraryService.save(feed, in: context)

        let stableID = "\(feedURL)#unknown-date"
        let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == stableID })
        let stored = try XCTUnwrap(context.fetch(descriptor).first)
        XCTAssertTrue(stored.isInInbox)
        XCTAssertTrue(stored.isInCurrent)
        XCTAssertTrue(stored.isAutomaticInboxEpisode)
    }

    func testUndatedReleaseAtEndOfOldestFirstFeedEntersInbox() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/oldest-first.xml"
        let lastRefresh = Date(timeIntervalSince1970: 1_800_000_000)
        context.insert(PodcastSubscription(feedURL: feedURL, title: "Äldst först", lastRefreshedAt: lastRefresh))
        let oldDate = lastRefresh.addingTimeInterval(-90 * 86_400)
        let newerDate = lastRefresh.addingTimeInterval(-30 * 86_400)
        for (id, title, date) in [
            ("known-old", "Äldsta kända", oldDate),
            ("known-new", "Nyare kända", newerDate)
        ] {
            context.insert(StoredEpisode(
                stableID: "\(feedURL)#\(id)",
                podcastFeedURL: feedURL,
                podcastTitle: "Äldst först",
                title: title,
                publishedAt: date
            ))
        }

        let feed = ParsedPodcastFeed(
            id: feedURL, title: "Äldst först", summary: "", artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(id: "known-old", title: "Äldsta kända", summary: "",
                                     audioURL: nil, chapterURL: nil, publishedAt: oldDate, duration: nil),
                ParsedPodcastEpisode(id: "known-new", title: "Nyare kända", summary: "",
                                     audioURL: nil, chapterURL: nil, publishedAt: newerDate, duration: nil),
                ParsedPodcastEpisode(id: "new-undated", title: "Nytt utan datum", summary: "",
                                     audioURL: nil, chapterURL: nil, publishedAt: nil, duration: nil)
            ]
        )

        try await PodcastLibraryService.save(feed, in: context)

        let stableID = "\(feedURL)#new-undated"
        let descriptor = FetchDescriptor<StoredEpisode>(predicate: #Predicate { $0.stableID == stableID })
        let stored = try XCTUnwrap(context.fetch(descriptor).first)
        XCTAssertTrue(stored.isInInbox)
        XCTAssertTrue(stored.isInCurrent)
        XCTAssertTrue(stored.isAutomaticInboxEpisode)
    }

    func testOlderArchiveItemsAppendedAfterKnownEpisodesDoNotBecomeNewReleases() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/expanded-archive.xml"
        let lastRefresh = Date(timeIntervalSince1970: 1_800_000_000)
        context.insert(PodcastSubscription(feedURL: feedURL, title: "Arkiv", lastRefreshedAt: lastRefresh))
        context.insert(StoredEpisode(
            stableID: "\(feedURL)#known-newest",
            podcastFeedURL: feedURL,
            podcastTitle: "Arkiv",
            title: "Känt avsnitt",
            publishedAt: lastRefresh.addingTimeInterval(-60),
            isInInbox: false,
            isInCurrent: false
        ))
        let feed = ParsedPodcastFeed(
            id: feedURL, title: "Arkiv", summary: "", artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(id: "known-newest", title: "Känt avsnitt", summary: "",
                                     audioURL: URL(string: "https://example.com/known.mp3"),
                                     chapterURL: nil, publishedAt: lastRefresh.addingTimeInterval(-60), duration: nil),
                ParsedPodcastEpisode(id: "old-appended", title: "Äldre arkivavsnitt", summary: "",
                                     audioURL: URL(string: "https://example.com/old.mp3"),
                                     chapterURL: nil, publishedAt: lastRefresh.addingTimeInterval(-90 * 86_400), duration: nil)
            ]
        )

        try await PodcastLibraryService.save(feed, in: context)

        let old = try XCTUnwrap(context.fetch(FetchDescriptor<StoredEpisode>()).first { $0.stableID == "\(feedURL)#old-appended" })
        XCTAssertFalse(old.isInInbox)
        XCTAssertFalse(old.isInCurrent)
        XCTAssertFalse(old.isAutomaticInboxEpisode)
    }

    func testRemovingDownloadDeletesLocalFileAndClearsMetadata() async throws {
        let context = try makeContext()
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-download-\(UUID().uuidString).mp3")
        try Data("test audio".utf8).write(to: fileURL)

        let stored = StoredEpisode(
            stableID: "https://example.com/feed.xml#download-test",
            podcastFeedURL: "https://example.com/feed.xml",
            podcastTitle: "Testpodden",
            title: "Nedladdat avsnitt",
            downloadedAudioPath: fileURL.path,
            downloadedAt: .now
        )
        context.insert(stored)

        EpisodeDownloadService.removeDownload(for: stored)

        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertNil(stored.downloadedAudioPath)
        XCTAssertNil(stored.downloadedAt)
    }

    func testExplicitSelectionActivatesEpisodeEvenIfAlreadyInInbox() async throws {
        let context = try makeContext()
        let episode = StoredEpisode(
            stableID: "https://example.com/feed.xml#legacy-inbox",
            podcastFeedURL: "https://example.com/feed.xml",
            podcastTitle: "Testpodden",
            title: "Äldre inkorgsavsnitt",
            isInInbox: true,
            isInCurrent: false
        )
        context.insert(episode)

        try PodcastLibraryService.addToCurrent(episode, in: context)

        XCTAssertTrue(episode.isInInbox)
        XCTAssertTrue(episode.isInCurrent)
        XCTAssertFalse(episode.isAutomaticInboxEpisode)
    }


    func testRefreshPreservesActiveEpisodeOutsideInbox() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/active.xml"
        let active = StoredEpisode(
            stableID: "\(feedURL)#active",
            podcastFeedURL: feedURL,
            podcastTitle: "Aktiv podd",
            title: "Pågående avsnitt",
            isInInbox: false,
            isInCurrent: true
        )
        context.insert(active)

        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Aktiv podd",
            summary: "",
            artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(
                    id: "active",
                    title: "Pågående avsnitt",
                    summary: "",
                    audioURL: URL(string: "https://example.com/active.mp3"),
                    chapterURL: nil,
                    publishedAt: nil,
                    duration: nil
                )
            ]
        )

        try await PodcastLibraryService.save(feed, in: context)

        XCTAssertTrue(active.isInCurrent)
        XCTAssertFalse(active.isInInbox)
        XCTAssertFalse(active.isPlayed)
    }



    func testDuplicateEpisodeIDsInFeedCreateOnlyOneStoredEpisodeAndRelease() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/duplicate-items.xml"
        context.insert(PodcastSubscription(
            feedURL: feedURL,
            title: "Dubblettpodden",
            lastRefreshedAt: Date(timeIntervalSince1970: 1_700_000_000)
        ))
        let publishedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let duplicateItems = [
            ParsedPodcastEpisode(
                id: "same-id", title: "Första förekomsten", summary: "",
                audioURL: URL(string: "https://example.com/first.mp3"),
                chapterURL: nil, publishedAt: publishedAt, duration: nil
            ),
            ParsedPodcastEpisode(
                id: "same-id", title: "Dubblett från utgivaren", summary: "",
                audioURL: URL(string: "https://example.com/duplicate.mp3"),
                chapterURL: nil, publishedAt: publishedAt, duration: nil
            )
        ]
        let newReleaseIDs = try await PodcastLibraryService.save(
            ParsedPodcastFeed(
                id: feedURL, title: "Dubblettpodden", summary: "",
                artworkURL: nil, episodes: duplicateItems
            ),
            in: context
        )

        let stored = try context.fetch(FetchDescriptor<StoredEpisode>())
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored.first?.title, "Första förekomsten")
        XCTAssertEqual(newReleaseIDs, ["\(feedURL)#same-id"])
    }

    func testRefreshPreservesExistingOptionalMetadataWhenPublisherOmitsIt() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/partial-metadata.xml"
        let subscription = PodcastSubscription(feedURL: feedURL, title: "Testpodden")
        subscription.summary = "Tidigare poddbeskrivning"
        subscription.artworkURL = "https://example.com/cover.jpg"
        context.insert(subscription)

        let stored = StoredEpisode(
            stableID: "\(feedURL)#episode-1",
            podcastFeedURL: feedURL,
            podcastTitle: "Testpodden",
            artworkURL: "https://example.com/cover.jpg",
            title: "Avsnittet",
            summary: "Tidigare avsnittsbeskrivning"
        )
        stored.audioURL = "https://example.com/audio.mp3"
        stored.chapterURL = "https://example.com/chapters.json"
        stored.publishedAt = Date(timeIntervalSince1970: 1_700_000_000)
        stored.duration = 1_200
        context.insert(stored)

        let incompleteFeed = ParsedPodcastFeed(
            id: feedURL,
            title: "Testpodden",
            summary: "",
            artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(
                    id: "episode-1",
                    title: "Avsnittet uppdaterat",
                    summary: "",
                    audioURL: nil,
                    chapterURL: nil,
                    publishedAt: nil,
                    duration: nil
                )
            ]
        )

        try await PodcastLibraryService.save(incompleteFeed, in: context)

        XCTAssertEqual(subscription.summary, "Tidigare poddbeskrivning")
        XCTAssertEqual(subscription.artworkURL, "https://example.com/cover.jpg")
        XCTAssertEqual(stored.title, "Avsnittet uppdaterat")
        XCTAssertEqual(stored.summary, "Tidigare avsnittsbeskrivning")
        XCTAssertEqual(stored.artworkURL, "https://example.com/cover.jpg")
        XCTAssertEqual(stored.audioURL, "https://example.com/audio.mp3")
        XCTAssertEqual(stored.chapterURL, "https://example.com/chapters.json")
        XCTAssertEqual(stored.publishedAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(stored.duration, 1_200)
    }


    func testNewSubscriptionUsesSharedDefaultsWithoutForcingLegacyOverrides() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/shared-defaults.xml"
        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Standardpodden",
            summary: "",
            artworkURL: nil,
            episodes: []
        )

        try await PodcastLibraryService.save(feed, in: context)

        let subscription = try XCTUnwrap(
            context.fetch(FetchDescriptor<PodcastSubscription>()).first
        )
        XCTAssertTrue(subscription.usesGlobalNotifications)
        XCTAssertTrue(subscription.usesGlobalAutomaticDownloads)
        XCTAssertTrue(subscription.usesGlobalIntroSkip)
        XCTAssertTrue(subscription.usesGlobalOutroSkip)
        XCTAssertTrue(subscription.usesGlobalDeleteAfterListening)
        XCTAssertTrue(subscription.usesGlobalEpisodeLimit)
    }

    func testExistingPodcastOverridesSurviveFeedRefresh() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/keep-overrides.xml"
        let subscription = PodcastSubscription(
            feedURL: feedURL,
            title: "Egna val",
            lastRefreshedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        subscription.notificationsEnabled = true
        subscription.automaticDownloadsEnabled = true
        subscription.introSkipSeconds = 12
        subscription.outroSkipSeconds = 18
        subscription.podcastPlaybackRate = 1.8
        subscription.podcastVoiceBoostEnabled = true
        subscription.usesGlobalPlaybackRate = false
        subscription.usesGlobalVoiceBoost = false
        subscription.deleteAfterListening = true
        subscription.episodeLimit = 10
        subscription.usesGlobalDeleteAfterListening = false
        subscription.usesGlobalEpisodeLimit = false
        subscription.usesGlobalNotifications = false
        subscription.usesGlobalAutomaticDownloads = false
        subscription.usesGlobalIntroSkip = false
        subscription.usesGlobalOutroSkip = false
        context.insert(subscription)

        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Egna val",
            summary: "",
            artworkURL: nil,
            episodes: []
        )
        try await PodcastLibraryService.save(feed, in: context)

        XCTAssertTrue(subscription.notificationsEnabled)
        XCTAssertTrue(subscription.automaticDownloadsEnabled)
        XCTAssertEqual(subscription.introSkipSeconds, 12)
        XCTAssertEqual(subscription.outroSkipSeconds, 18)
        XCTAssertEqual(subscription.podcastPlaybackRate, 1.8)
        XCTAssertTrue(subscription.podcastVoiceBoostEnabled)
        XCTAssertFalse(subscription.usesGlobalPlaybackRate)
        XCTAssertFalse(subscription.usesGlobalVoiceBoost)
        XCTAssertTrue(subscription.deleteAfterListening)
        XCTAssertEqual(subscription.episodeLimit, 10)
        XCTAssertFalse(subscription.usesGlobalDeleteAfterListening)
        XCTAssertFalse(subscription.usesGlobalEpisodeLimit)
        XCTAssertFalse(subscription.usesGlobalNotifications)
        XCTAssertFalse(subscription.usesGlobalAutomaticDownloads)
        XCTAssertFalse(subscription.usesGlobalIntroSkip)
        XCTAssertFalse(subscription.usesGlobalOutroSkip)
    }

    func testEffectiveDeleteAfterListeningRespectsGlobalAndPodcastOverrides() {
        let subscription = PodcastSubscription(
            feedURL: "https://example.com/delete-preference.xml",
            title: "Inställningstest"
        )

        subscription.usesGlobalDeleteAfterListening = true
        subscription.deleteAfterListening = false
        XCTAssertTrue(subscription.effectiveDeleteAfterListening(globalDefault: true))
        XCTAssertFalse(subscription.effectiveDeleteAfterListening(globalDefault: false))

        subscription.usesGlobalDeleteAfterListening = false
        subscription.deleteAfterListening = true
        XCTAssertTrue(subscription.effectiveDeleteAfterListening(globalDefault: false))

        subscription.deleteAfterListening = false
        XCTAssertFalse(subscription.effectiveDeleteAfterListening(globalDefault: true))
    }

    func testArchivedAutomaticEpisodeUsesManualRecoveryPolicy() {
        let archivedAutomatic = StoredEpisode(
            stableID: "https://example.com/archive-recovery.xml#episode",
            podcastFeedURL: "https://example.com/archive-recovery.xml",
            podcastTitle: "Arkivpodden",
            title: "Arkiverat avsnitt",
            isInInbox: false,
            isAutomaticInboxEpisode: true
        )
        XCTAssertFalse(PodcastLibraryService.requiresAutomaticDownloadPolicy(for: archivedAutomatic))

        archivedAutomatic.isInInbox = true
        XCTAssertTrue(PodcastLibraryService.requiresAutomaticDownloadPolicy(for: archivedAutomatic))

        archivedAutomatic.isAutomaticInboxEpisode = false
        XCTAssertFalse(PodcastLibraryService.requiresAutomaticDownloadPolicy(for: archivedAutomatic))
    }

}
