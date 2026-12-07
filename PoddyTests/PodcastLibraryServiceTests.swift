import XCTest
import SwiftData
@testable import Poddy

@MainActor
final class PodcastLibraryServiceTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([PodcastSubscription.self, StoredEpisode.self, QueuedEpisode.self])
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return ModelContext(container)
    }

    func testNewSubscriptionsEnableAutomaticDownloadsByDefault() {
        let subscription = PodcastSubscription(
            feedURL: "https://example.com/automatic-default.xml",
            title: "Automatiktest"
        )
        XCTAssertTrue(subscription.automaticDownloadsEnabled)
    }

    func testStaleTemporaryDownloadCleanupOnlyRemovesOldPoddyFiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("poddy-cleanup-test-\\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let oldFile = directory.appendingPathComponent("poddy-download-old.tmp")
        let recentFile = directory.appendingPathComponent("poddy-download-recent.tmp")
        let unrelatedFile = directory.appendingPathComponent("other-download-old.tmp")
        for url in [oldFile, recentFile, unrelatedFile] {
            try Data("temporary".utf8).write(to: url)
        }

        let now = Date()
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-48 * 60 * 60)],
            ofItemAtPath: oldFile.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-60)],
            ofItemAtPath: recentFile.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-48 * 60 * 60)],
            ofItemAtPath: unrelatedFile.path
        )

        EpisodeDownloadService.cleanStaleTemporaryDownloads(
            in: directory,
            olderThan: now.addingTimeInterval(-24 * 60 * 60)
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedFile.path))
    }

    func testAudioDownloadRejectsClearlyNonAudioMIMEAndAllowsGenericAudioHosts() {
        XCTAssertTrue(EpisodeDownloadService.isClearlyNotAudio("text/html"))
        XCTAssertTrue(EpisodeDownloadService.isClearlyNotAudio("application/json"))
        XCTAssertTrue(EpisodeDownloadService.isClearlyNotAudio("image/jpeg"))
        XCTAssertFalse(EpisodeDownloadService.isClearlyNotAudio("audio/mpeg"))
        XCTAssertFalse(EpisodeDownloadService.isClearlyNotAudio("application/octet-stream"))
        XCTAssertFalse(EpisodeDownloadService.isClearlyNotAudio("application/ogg"))
    }

    func testAudioDownloadPayloadSizeValidation() {
        let maximum: Int64 = 2 * 1_024 * 1_024 * 1_024
        XCTAssertTrue(EpisodeDownloadService.isValidDownloadPayloadSize(actual: 100, expected: 100, maximum: maximum))
        XCTAssertTrue(EpisodeDownloadService.isValidDownloadPayloadSize(actual: 100, expected: -1, maximum: maximum))
        XCTAssertFalse(EpisodeDownloadService.isValidDownloadPayloadSize(actual: 0, expected: -1, maximum: maximum))
        XCTAssertFalse(EpisodeDownloadService.isValidDownloadPayloadSize(actual: maximum + 1, expected: -1, maximum: maximum))
        XCTAssertFalse(EpisodeDownloadService.isValidDownloadPayloadSize(actual: 99, expected: 100, maximum: maximum))
    }

    func testAudioDownloadRedirectRejectsHTTPSDowngradeAndCredentials() throws {
        let https = try XCTUnwrap(URL(string: "https://example.com/audio.mp3"))
        let http = try XCTUnwrap(URL(string: "http://cdn.example.com/audio.mp3"))
        let secureCDN = try XCTUnwrap(URL(string: "https://cdn.example.com/audio.mp3"))
        let credentials = try XCTUnwrap(URL(string: "https://user:pass@example.com/audio.mp3"))
        XCTAssertTrue(EpisodeDownloadService.isSafeDownloadRedirect(from: https, to: secureCDN))
        XCTAssertFalse(EpisodeDownloadService.isSafeDownloadRedirect(from: https, to: http))
        XCTAssertFalse(EpisodeDownloadService.isSafeDownloadRedirect(from: https, to: credentials))
    }

    func testValidatedFeedURLAcceptsOnlyPublicHTTPURLsWithoutCredentials() {
        XCTAssertEqual(
            PodcastLibraryService.validatedFeedURL(from: "  HTTPS://example.com/feed.xml  ")?.absoluteString,
            "HTTPS://example.com/feed.xml"
        )
        XCTAssertNil(PodcastLibraryService.validatedFeedURL(from: "file:///tmp/feed.xml"))
        XCTAssertNil(PodcastLibraryService.validatedFeedURL(from: "https:///feed.xml"))
        XCTAssertNil(PodcastLibraryService.validatedFeedURL(from: "https://user@example.com/feed.xml"))
        XCTAssertNil(PodcastLibraryService.validatedFeedURL(from: "https://user:pass@example.com/feed.xml"))
        XCTAssertNil(PodcastLibraryService.validatedFeedURL(from: "javascript:alert(1)"))
        XCTAssertNil(PodcastLibraryService.validatedFeedURL(from: "   "))
    }

    func testFeedRedirectCannotDowngradeHTTPSOrIntroduceCredentials() throws {
        let secureURL = try XCTUnwrap(URL(string: "https://example.com/feed.xml"))
        let httpURL = try XCTUnwrap(URL(string: "http://example.com/feed.xml"))
        let secureDestination = try XCTUnwrap(URL(string: "https://cdn.example.com/feed.xml"))
        let credentialURL = try XCTUnwrap(URL(string: "https://user:pass@example.com/feed.xml"))

        XCTAssertTrue(PodcastLibraryService.isSafeFeedRedirect(from: secureURL, to: secureDestination))
        XCTAssertFalse(PodcastLibraryService.isSafeFeedRedirect(from: secureURL, to: httpURL))
        XCTAssertFalse(PodcastLibraryService.isSafeFeedRedirect(from: secureURL, to: credentialURL))
        XCTAssertTrue(PodcastLibraryService.isSafeFeedRedirect(from: httpURL, to: secureDestination))
    }

    func testFeedPayloadSizeRejectsEmptyOversizedAndTruncatedBodies() {
        let maximum = 20 * 1_024 * 1_024
        XCTAssertTrue(PodcastLibraryService.isValidFeedPayloadSize(actual: 120, expected: 120, maximum: maximum))
        XCTAssertTrue(PodcastLibraryService.isValidFeedPayloadSize(actual: 120, expected: -1, maximum: maximum))
        XCTAssertFalse(PodcastLibraryService.isValidFeedPayloadSize(actual: 0, expected: -1, maximum: maximum))
        XCTAssertFalse(PodcastLibraryService.isValidFeedPayloadSize(actual: 119, expected: 120, maximum: maximum))
        XCTAssertFalse(PodcastLibraryService.isValidFeedPayloadSize(actual: maximum + 1, expected: -1, maximum: maximum))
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
            downloadedAt: Date(timeIntervalSince1970: 100),
            lastListenedAt: Date(timeIntervalSince1970: 150)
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
        XCTAssertEqual(result.lastListenedAt, Date(timeIntervalSince1970: 150))
    }

    func testLastListenedAtSurvivesModelContextSaveAndFetch() throws {
        let context = try makeContext()
        let listenedAt = Date(timeIntervalSince1970: 1_735_689_600)
        let episode = StoredEpisode(
            stableID: "https://example.com/persistence.xml#episode-1",
            podcastFeedURL: "https://example.com/persistence.xml",
            podcastTitle: "Persistenstestet",
            title: "Ett faktiskt lyssnat avsnitt",
            playbackPosition: 180,
            lastListenedAt: listenedAt
        )
        context.insert(episode)
        try context.save()

        let descriptor = FetchDescriptor<StoredEpisode>(
            predicate: #Predicate { $0.stableID == "https://example.com/persistence.xml#episode-1" }
        )
        let restored = try XCTUnwrap(context.fetch(descriptor).first)
        XCTAssertEqual(restored.lastListenedAt, listenedAt)
        XCTAssertEqual(restored.playbackPosition, 180)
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

    func testNewReleaseAutomaticallyEntersInboxButNotCurrent() async throws {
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

        // The first subscription establishes a baseline, not a backlog of inbox items.
        try await PodcastLibraryService.save(initialFeed, in: context)
        let initialEpisode = try XCTUnwrap(
            context.fetch(FetchDescriptor<StoredEpisode>()).first
        )
        XCTAssertFalse(initialEpisode.isInInbox)
        // Importing an RSS item is not evidence that the listener played it.
        XCTAssertNil(initialEpisode.lastListenedAt)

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
        XCTAssertFalse(stored.isInCurrent)
        XCTAssertFalse(stored.isPlayed)
        XCTAssertFalse(stored.isSaved)
        XCTAssertEqual(stored.playbackPosition, 0)
        XCTAssertNil(stored.lastListenedAt)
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
        XCTAssertFalse(stored.isInCurrent)
    }

    func testInitialImportKeepsEntireBackCatalogueOutOfInbox() async throws {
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
        XCTAssertTrue(stored.allSatisfy { !$0.isInInbox })
        XCTAssertTrue(stored.allSatisfy { !$0.isAutomaticInboxEpisode })
    }

    func testNewReleasesEnterInboxButRequireSelectionForCurrent() async throws {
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
        XCTAssertTrue(stored.allSatisfy { $0.isInInbox && !$0.isInCurrent && $0.isAutomaticInboxEpisode })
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

    func testRefreshPreservesAutomaticInboxAndManualSelection() async throws {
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
        XCTAssertFalse(legacyAutomatic.isInCurrent)
        XCTAssertTrue(legacyAutomatic.isAutomaticInboxEpisode)
        XCTAssertTrue(manual.isInInbox)
        XCTAssertTrue(manual.isInCurrent)
        XCTAssertFalse(manual.isAutomaticInboxEpisode)
    }

    func testUndatedEpisodeAtNewestEdgeOfOrderedFeedEntersInboxWithoutBacklog() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/undated.xml"
        let newestKnownDate = Date(timeIntervalSince1970: 20_000)
        let olderKnownDate = Date(timeIntervalSince1970: 10_000)
        context.insert(PodcastSubscription(
            feedURL: feedURL,
            title: "Utan datum",
            lastRefreshedAt: Date(timeIntervalSince1970: 15_000)
        ))
        let newestKnown = StoredEpisode(
            stableID: "\(feedURL)#known-newest",
            podcastFeedURL: feedURL,
            podcastTitle: "Utan datum",
            title: "Känt nyare avsnitt",
            publishedAt: newestKnownDate
        )
        let olderKnown = StoredEpisode(
            stableID: "\(feedURL)#known-older",
            podcastFeedURL: feedURL,
            podcastTitle: "Utan datum",
            title: "Känt äldre avsnitt",
            publishedAt: olderKnownDate
        )
        context.insert(newestKnown)
        context.insert(olderKnown)

        let lateArchiveDate = Date(timeIntervalSince1970: 1_000)
        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Utan datum",
            summary: "",
            artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(
                    id: "unknown-new",
                    title: "Nytt avsnitt utan datum",
                    summary: "",
                    audioURL: URL(string: "https://example.com/new-unknown.mp3"),
                    chapterURL: nil,
                    publishedAt: nil,
                    duration: nil
                ),
                ParsedPodcastEpisode(
                    id: "known-newest",
                    title: "Känt nyare avsnitt",
                    summary: "",
                    audioURL: nil,
                    chapterURL: nil,
                    publishedAt: nil,
                    duration: nil
                ),
                ParsedPodcastEpisode(
                    id: "known-older",
                    title: "Känt äldre avsnitt",
                    summary: "",
                    audioURL: nil,
                    chapterURL: nil,
                    publishedAt: nil,
                    duration: nil
                ),
                ParsedPodcastEpisode(
                    id: "late-archive",
                    title: "Gammalt arkivavsnitt",
                    summary: "",
                    audioURL: URL(string: "https://example.com/archive.mp3"),
                    chapterURL: nil,
                    publishedAt: lateArchiveDate,
                    duration: nil
                )
            ]
        )

        try await PodcastLibraryService.save(feed, in: context)

        let episodes = try context.fetch(FetchDescriptor<StoredEpisode>())
        let newEpisode = try XCTUnwrap(episodes.first { $0.stableID == "\(feedURL)#unknown-new" })
        let lateArchive = try XCTUnwrap(episodes.first { $0.stableID == "\(feedURL)#late-archive" })
        XCTAssertTrue(newEpisode.isInInbox)
        XCTAssertTrue(newEpisode.isAutomaticInboxEpisode)
        XCTAssertFalse(lateArchive.isInInbox)
        XCTAssertFalse(lateArchive.isAutomaticInboxEpisode)
        XCTAssertEqual(newestKnown.publishedAt, newestKnownDate)
        XCTAssertEqual(olderKnown.publishedAt, olderKnownDate)
    }

    func testAtomUpdatedTimestampAloneDoesNotCreateNewRelease() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/atom-updated-only.xml"
        let lastRefresh = Date(timeIntervalSince1970: 10_000)
        context.insert(PodcastSubscription(
            feedURL: feedURL,
            title: "Atom med uppdateringar",
            lastRefreshedAt: lastRefresh
        ))
        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Atom med uppdateringar",
            summary: "",
            artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(
                    id: "old-updated",
                    title: "Äldre avsnitt som uppdaterats",
                    summary: "",
                    audioURL: URL(string: "https://example.com/old.mp3"),
                    chapterURL: nil,
                    publishedAt: Date(timeIntervalSince1970: 20_000),
                    duration: nil,
                    hasExplicitPublicationDate: false
                )
            ]
        )

        try await PodcastLibraryService.save(feed, in: context)

        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<StoredEpisode>()).first)
        XCTAssertFalse(stored.isInInbox)
        XCTAssertFalse(stored.isAutomaticInboxEpisode)
    }

    func testUndatedUnknownEpisodeWithoutReliableFeedOrderStaysOutOfInbox() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/no-order.xml"
        context.insert(PodcastSubscription(
            feedURL: feedURL,
            title: "Saknar ordningsstöd",
            lastRefreshedAt: Date(timeIntervalSince1970: 10_000)
        ))
        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Saknar ordningsstöd",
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
                )
            ]
        )

        try await PodcastLibraryService.save(feed, in: context)

        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<StoredEpisode>()).first)
        XCTAssertFalse(stored.isInInbox)
        XCTAssertFalse(stored.isAutomaticInboxEpisode)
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


    func testImportBatchDoesNotSaveUntilCallerCommits() async throws {
        let context = try makeContext()
        let feedURL = "https://example.com/batch-import.xml"
        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Batchpodden",
            summary: "",
            artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(
                    id: "batch-1",
                    title: "Batchavsnitt",
                    summary: "",
                    audioURL: URL(string: "https://example.com/batch-1.mp3"),
                    chapterURL: nil,
                    publishedAt: nil,
                    duration: nil
                )
            ]
        )

        try await PodcastLibraryService.save(feed, in: context, saveChanges: false)

        XCTAssertTrue(context.hasChanges)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PodcastSubscription>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredEpisode>()).count, 1)

        try context.save()
        XCTAssertFalse(context.hasChanges)
    }

}
