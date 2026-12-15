import Foundation

struct Episode: Identifiable, Equatable {
    let id: UUID
    let persistentID: String?
    let podcast: String
    let title: String
    let subtitle: String
    let duration: TimeInterval
    let artworkSymbol: String
    let artworkTint: String
    let artworkURL: String?
    let audioURL: URL?
    let chapterURL: URL?
    let description: String
    var isPlayed: Bool
    var isSaved: Bool
    var isInInbox: Bool
    var progress: Double

    init(
        id: UUID = UUID(),
        persistentID: String? = nil,
        podcast: String,
        title: String,
        subtitle: String,
        duration: TimeInterval,
        artworkSymbol: String,
        artworkTint: String,
        artworkURL: String? = nil,
        audioURL: URL? = nil,
        chapterURL: URL? = nil,
        description: String = "",
        isPlayed: Bool = false,
        isSaved: Bool = false,
        isInInbox: Bool = true,
        progress: Double = 0
    ) {
        self.id = id
        self.persistentID = persistentID
        self.podcast = podcast
        self.title = title
        self.subtitle = subtitle
        self.duration = duration
        self.artworkSymbol = artworkSymbol
        self.artworkTint = artworkTint
        self.artworkURL = artworkURL
        self.audioURL = audioURL
        self.chapterURL = chapterURL
        self.description = description
        self.isPlayed = isPlayed
        self.isSaved = isSaved
        self.isInInbox = isInInbox
        self.progress = progress
    }

    var durationLabel: String {
        let minutes = Int(duration / 60)
        return "\(minutes) min"
    }
}
