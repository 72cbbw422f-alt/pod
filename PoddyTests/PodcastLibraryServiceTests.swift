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

    func testNewEpisodeIsAddedToInbox() throws {
        let context = try makeContext()
        let feedURL = "https://example.com/feed.xml"
        let feed = ParsedPodcastFeed(
            id: feedURL,
            title: "Testpodden",
            summary: "",
            artworkURL: nil,
            episodes: [
                ParsedPodcastEpisode(
                    id: "new-episode",
                    title: "Nytt avsnitt",
                    summary: "",
                    audioURL: URL(string: "https://example.com/new.mp3"),
                    chapterURL: nil,
                    publishedAt: nil,
                    duration: nil
                )
            ]
        )

        try PodcastLibraryService.save(feed, in: context)

        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<StoredEpisode>()).first)
        XCTAssertTrue(stored.isInInbox)
        XCTAssertFalse(stored.isPlayed)
        XCTAssertFalse(stored.isSaved)
        XCTAssertEqual(stored.playbackPosition, 0)
    }
}
