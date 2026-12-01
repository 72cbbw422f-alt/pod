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

    func testRefreshPreservesListenerStateAndUpdatesFeedMetadata() throws {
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

        try PodcastLibraryService.save(refreshed, in: context)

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
        XCTAssertEqual(result.playbackPosition, 245)
        XCTAssertEqual(result.downloadedAudioPath, "/tmp/episode.mp3")
        XCTAssertEqual(result.downloadedAt, Date(timeIntervalSince1970: 100))
    }

    func testImportingSameFeedTwiceDoesNotCreateDuplicateRecords() throws {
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

        try PodcastLibraryService.save(feed, in: context)
        try PodcastLibraryService.save(feed, in: context)

        XCTAssertEqual(try context.fetch(FetchDescriptor<PodcastSubscription>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredEpisode>()).count, 1)
    }

    func testNewEpisodeIsAddedToInboxOnSubsequentRefresh() throws {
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
        try PodcastLibraryService.save(initialFeed, in: context)
        let initialEpisode = try XCTUnwrap(
            context.fetch(FetchDescriptor<StoredEpisode>()).first
        )
        XCTAssertFalse(initialEpisode.isInInbox)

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

        try PodcastLibraryService.save(refreshedFeed, in: context)

        let episodes = try context.fetch(FetchDescriptor<StoredEpisode>())
        let stored = try XCTUnwrap(episodes.first { $0.stableID == "\(feedURL)#new-episode" })
        XCTAssertTrue(stored.isInInbox)
        XCTAssertFalse(stored.isPlayed)
        XCTAssertFalse(stored.isSaved)
        XCTAssertEqual(stored.playbackPosition, 0)
    }


    func testInitialImportKeepsEntireBackCatalogueOutOfInbox() throws {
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

        try PodcastLibraryService.save(feed, in: context)

        let stored = try context.fetch(FetchDescriptor<StoredEpisode>())
        XCTAssertEqual(stored.count, 427)
        XCTAssertTrue(stored.allSatisfy { !$0.isInInbox })
        XCTAssertTrue(stored.allSatisfy { !$0.isAutomaticInboxEpisode })
    }

    func testAllNewAutomaticEpisodesRemainInInboxAndManualSelectionIsPreserved() throws {
        let context = try makeContext()
        let feedURL = "https://example.com/three.xml"
        let subscription = PodcastSubscription(
            feedURL: feedURL,
            title: "Tre senaste",
            addedAt: Date(timeIntervalSince1970: 1_000),
            lastRefreshedAt: Date(timeIntervalSince1970: 10_000)
        )
        context.insert(subscription)

        let manuallySelected = StoredEpisode(
            stableID: "\(feedURL)#manual",
            podcastFeedURL: feedURL,
            podcastTitle: "Tre senaste",
            title: "Manuellt valt äldre avsnitt",
            publishedAt: Date(timeIntervalSince1970: 2_000),
            isInInbox: true,
            isAutomaticInboxEpisode: false
        )
        context.insert(manuallySelected)

        let newEpisodes = (1...4).map { index in
            ParsedPodcastEpisode(
                id: "new-\(index)",
                title: "Nytt \(index)",
                summary: "",
                audioURL: URL(string: "https://example.com/new-\(index).mp3"),
                chapterURL: nil,
                publishedAt: Date(timeIntervalSince1970: TimeInterval(20_000 + index)),
                duration: nil
            )
        }
        let feed = ParsedPodcastFeed(
            id: feedURL, title: "Tre senaste", summary: "", artworkURL: nil, episodes: newEpisodes
        )

        let automaticIDs = try PodcastLibraryService.save(feed, in: context)
        let stored = try context.fetch(FetchDescriptor<StoredEpisode>())
        let automaticInbox = stored.filter { $0.isAutomaticInboxEpisode && $0.isInInbox }

        XCTAssertEqual(automaticInbox.count, 4)
        XCTAssertEqual(automaticIDs.count, 4)
        XCTAssertTrue(manuallySelected.isInInbox)
        XCTAssertTrue(newEpisodes.allSatisfy { episode in stored.first { $0.stableID == "\(feedURL)#\(episode.id)" }?.isInInbox == true })
    }


    func testPodcastEpisodeLimitControlsAutomaticInboxRetention() throws {
        let context = try makeContext()
        let feedURL = "https://example.com/limit.xml"
        let subscription = PodcastSubscription(feedURL: feedURL, title: "Begränsad", lastRefreshedAt: Date(timeIntervalSince1970: 10_000))
        subscription.episodeLimit = 2
        context.insert(subscription)
        let items = (1...4).map { index in
            ParsedPodcastEpisode(id: "limit-\\(index)", title: "Avsnitt \\(index)", summary: "",
                                 audioURL: URL(string: "https://example.com/\\(index).mp3"), chapterURL: nil,
                                 publishedAt: Date(timeIntervalSince1970: TimeInterval(20_000 + index)), duration: nil)
        }
        try PodcastLibraryService.save(ParsedPodcastFeed(id: feedURL, title: "Begränsad", summary: "", artworkURL: nil, episodes: items), in: context)
        let automatic = try context.fetch(FetchDescriptor<StoredEpisode>()).filter { $0.isAutomaticInboxEpisode }
        XCTAssertEqual(automatic.filter { $0.isInInbox }.count, 2)
        XCTAssertEqual(automatic.filter { !$0.isInInbox }.count, 2)
    }

    func testDisabledFollowDoesNotPutNewEpisodesInInbox() throws {
        let context = try makeContext()
        let feedURL = "https://example.com/unfollowed.xml"
        let subscription = PodcastSubscription(feedURL: feedURL, title: "Pausad", lastRefreshedAt: Date(timeIntervalSince1970: 10_000))
        subscription.followsNewEpisodes = false
        context.insert(subscription)
        let episode = ParsedPodcastEpisode(id: "new", title: "Nytt", summary: "", audioURL: URL(string: "https://example.com/new.mp3"), chapterURL: nil, publishedAt: Date(timeIntervalSince1970: 20_000), duration: nil)
        try PodcastLibraryService.save(ParsedPodcastFeed(id: feedURL, title: "Pausad", summary: "", artworkURL: nil, episodes: [episode]), in: context)
        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<StoredEpisode>()).first)
        XCTAssertFalse(stored.isInInbox)
        XCTAssertFalse(stored.isAutomaticInboxEpisode)
    }
    func testUndatedEpisodeDiscoveredAfterSubscriptionDoesNotAutoEnterInbox() throws {
        let context = try makeContext()
        let feedURL = "https://example.com/undated.xml"
        context.insert(PodcastSubscription(
            feedURL: feedURL,
            title: "Utan datum",
            lastRefreshedAt: Date(timeIntervalSince1970: 10_000)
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
                )
            ]
        )

        try PodcastLibraryService.save(feed, in: context)

        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<StoredEpisode>()).first)
        XCTAssertFalse(stored.isInInbox)
        XCTAssertFalse(stored.isAutomaticInboxEpisode)
    }

    func testRemovingDownloadDeletesLocalFileAndClearsMetadata() throws {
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

}
