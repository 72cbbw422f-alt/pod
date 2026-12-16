import Foundation

/// Shared Podcasting 2.0 chapter decoder used by the player and episode information sheet.
struct PodcastChapter: Decodable, Equatable {
    let start: TimeInterval
    let title: String

    private enum CodingKeys: String, CodingKey {
        case startTime
        case start
        case title
    }

    private struct Document: Decodable {
        let chapters: [PodcastChapter]
    }

    static func decode(data: Data) throws -> [PodcastChapter] {
        let document = try JSONDecoder().decode(Document.self, from: data)
        return document.chapters
            .filter { $0.start.isFinite && $0.start >= 0 && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.start < $1.start }
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? values.decode(Double.self, forKey: .startTime) {
            start = value
        } else if let value = try? values.decode(String.self, forKey: .startTime),
                  let parsed = Double(value) {
            start = parsed
        } else if let value = try? values.decode(Double.self, forKey: .start) {
            start = value
        } else if let value = try? values.decode(String.self, forKey: .start),
                  let parsed = Double(value) {
            start = parsed
        } else {
            throw DecodingError.keyNotFound(CodingKeys.startTime,
                DecodingError.Context(codingPath: decoder.codingPath,
                                      debugDescription: "Chapter requires a numeric startTime or start value."))
        }
        title = try values.decode(String.self, forKey: .title)
    }
}
