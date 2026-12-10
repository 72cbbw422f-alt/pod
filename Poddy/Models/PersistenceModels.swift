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
    var automaticDownloadsEnabled: Bool = false
    // Existing subscriptions keep their saved values unless the listener
    // explicitly chooses the shared defaults. New subscriptions opt in.
    var usesGlobalNotifications: Bool = false
    var usesGlobalAutomaticDownloads: Bool = false
    var usesGlobalIntroSkip: Bool = false
    var usesGlobalOutroSkip: Bool = false
    var deleteAfterListening: Bool = false
    var usesGlobalDeleteAfterListening: Bool = false
    var episodeLimit: Int = 0
    var usesGlobalEpisodeLimit: Bool = false
    var introSkipSeconds: Double = 0
    var outroSkipSeconds: Double = 0
    var podcastPlaybackRate: Double = 1.0
    var podcastVoiceBoostEnabled: Bool = false
    var usesGlobalPlaybackRate: Bool = true
    var usesGlobalVoiceBoost: Bool = true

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

    init(stableID: String, podcastFeedURL: String, podcastTitle: String, artworkURL: String? = nil, title: String, summary: String = "", audioURL: String? = nil, chapterURL: String? = nil, publishedAt: Date? = nil, duration: Double? = nil, isPlayed: Bool = false, isSaved: Bool = false, isInInbox: Bool = true, isInCurrent: Bool = false, isAutomaticInboxEpisode: Bool = false, playbackPosition: Double = 0, downloadedAudioPath: String? = nil, downloadedAt: Date? = nil, firstSeenAt: Date = .now) {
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


extension PodcastSubscription {
    /// Resolves shared defaults without changing the saved per-podcast override.
    /// These helpers are the single source of truth for settings UI and runtime behavior.
    func effectiveNotificationsEnabled(globalDefault: Bool) -> Bool {
        usesGlobalNotifications ? globalDefault : notificationsEnabled
    }

    func effectiveAutomaticDownloadsEnabled(globalDefault: Bool) -> Bool {
        usesGlobalAutomaticDownloads ? globalDefault : automaticDownloadsEnabled
    }

    func effectiveDeleteAfterListening(globalDefault: Bool) -> Bool {
        usesGlobalDeleteAfterListening ? globalDefault : deleteAfterListening
    }

    func effectiveEpisodeLimit(globalDefault: Int) -> Int {
        usesGlobalEpisodeLimit ? globalDefault : episodeLimit
    }

    func effectiveIntroSkipSeconds(globalDefault: Double) -> Double {
        usesGlobalIntroSkip ? globalDefault : introSkipSeconds
    }

    func effectiveOutroSkipSeconds(globalDefault: Double) -> Double {
        usesGlobalOutroSkip ? globalDefault : outroSkipSeconds
    }

    func effectivePlaybackRate(globalDefault: Double) -> Double {
        usesGlobalPlaybackRate ? globalDefault : podcastPlaybackRate
    }

    func effectiveVoiceBoostEnabled(globalDefault: Bool) -> Bool {
        usesGlobalVoiceBoost ? globalDefault : podcastVoiceBoostEnabled
    }
}
