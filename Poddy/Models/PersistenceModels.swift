import Foundation
import SwiftData

@Model
final class PodcastSubscription {
    @Attribute(.unique) var feedURL: String
    var title: String
    var summary: String
    var artworkURL: String?
    var addedAt: Date
    var lastRefreshedAt: Date?
    var isPinned: Bool = false
    var currentSortOrder: String = "newest"
    var allSortOrder: String = "newest"
    var followsNewEpisodes: Bool = true
    var notificationsEnabled: Bool = false
    var usesGlobalNotifications: Bool = true
    var automaticDownloadsEnabled: Bool = true
    /// When true, automatic downloads follow the library-wide default.
    var usesGlobalAutomaticDownloads: Bool = true
    var usesGlobalPlaybackSkips: Bool = true

    var effectiveNotificationsEnabled: Bool {
        usesGlobalNotifications
            ? UserDefaults.standard.bool(forKey: "poddy.defaultNotificationsEnabled")
            : notificationsEnabled
    }

    var effectiveAutomaticDownloadsEnabled: Bool {
        usesGlobalAutomaticDownloads
            ? UserDefaults.standard.object(forKey: "poddy.defaultAutomaticDownloadsEnabled") as? Bool ?? true
            : automaticDownloadsEnabled
    }
    var deleteAfterListening: Bool = false
    var usesGlobalDeleteAfterListening: Bool = true

    var effectiveDeleteAfterListening: Bool {
        usesGlobalDeleteAfterListening
            ? UserDefaults.standard.bool(forKey: "poddy.defaultDeleteAfterListening")
            : deleteAfterListening
    }
    var episodeLimit: Int = 0
    var usesGlobalEpisodeLimit: Bool = true

    var effectiveEpisodeLimit: Int {
        usesGlobalEpisodeLimit
            ? UserDefaults.standard.integer(forKey: "poddy.defaultEpisodeLimit")
            : episodeLimit
    }
    var introSkipSeconds: Double = 0
    var outroSkipSeconds: Double = 0

    init(feedURL: String, title: String, summary: String = "", artworkURL: String? = nil, addedAt: Date = .now, lastRefreshedAt: Date? = nil) {
        self.feedURL = feedURL
        self.title = title
        self.summary = summary
        self.artworkURL = artworkURL
        self.addedAt = addedAt
        self.lastRefreshedAt = lastRefreshedAt
    }
}

@Model
final class StoredEpisode {
    @Attribute(.unique) var stableID: String
    var podcastFeedURL: String
    var podcastTitle: String
    var artworkURL: String?
    var title: String
    var summary: String
    var audioURL: String?
    var chapterURL: String?
    var publishedAt: Date?
    var duration: Double?
    var isPlayed: Bool
    var isSaved: Bool
    var isInInbox: Bool
    var isInCurrent: Bool = false
    var isAutomaticInboxEpisode: Bool = false
    var isNotificationRead: Bool = false
    var playbackPosition: Double
    var downloadedAudioPath: String?
    var downloadedAt: Date?
    var firstSeenAt: Date
    /// Updated during actual playback; distinct from the date an RSS item was imported.
    var lastListenedAt: Date?

    init(stableID: String, podcastFeedURL: String, podcastTitle: String, artworkURL: String? = nil, title: String, summary: String = "", audioURL: String? = nil, chapterURL: String? = nil, publishedAt: Date? = nil, duration: Double? = nil, isPlayed: Bool = false, isSaved: Bool = false, isInInbox: Bool = true, isInCurrent: Bool = false, isAutomaticInboxEpisode: Bool = false, playbackPosition: Double = 0, downloadedAudioPath: String? = nil, downloadedAt: Date? = nil, firstSeenAt: Date = .now, lastListenedAt: Date? = nil) {
        self.stableID = stableID
        self.podcastFeedURL = podcastFeedURL
        self.podcastTitle = podcastTitle
        self.artworkURL = artworkURL
        self.title = title
        self.summary = summary
        self.audioURL = audioURL
        self.chapterURL = chapterURL
        self.publishedAt = publishedAt
        self.duration = duration
        self.isPlayed = isPlayed
        self.isSaved = isSaved
        self.isInInbox = isInInbox
        self.isInCurrent = isInCurrent
        self.isAutomaticInboxEpisode = isAutomaticInboxEpisode
        self.playbackPosition = playbackPosition
        self.downloadedAudioPath = downloadedAudioPath
        self.downloadedAt = downloadedAt
        self.firstSeenAt = firstSeenAt
        self.lastListenedAt = lastListenedAt
    }
}


@Model
final class QueuedEpisode {
    @Attribute(.unique) var episodeID: String
    var position: Int
    var addedAt: Date

    init(episodeID: String, position: Int, addedAt: Date = .now) {
        self.episodeID = episodeID
        self.position = position
        self.addedAt = addedAt
    }
}


@Model
final class PodcastPlaylist {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var symbol: String
    var sortOrder: Int

    init(id: UUID = UUID(), name: String, createdAt: Date = .now, symbol: String = "music.note.list", sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.symbol = symbol
        self.sortOrder = sortOrder
    }
}

@Model
final class PlaylistEpisode {
    @Attribute(.unique) var id: UUID
    var playlistID: UUID
    var episodeID: String
    var addedAt: Date

    init(id: UUID = UUID(), playlistID: UUID, episodeID: String, addedAt: Date = .now) {
        self.id = id
        self.playlistID = playlistID
        self.episodeID = episodeID
        self.addedAt = addedAt
    }
}
