import SwiftUI
import UIKit
import Foundation
import ImageIO
import CryptoKit

struct EpisodeRow: View {
    let episode: Episode
    let isExpanded: Bool
    var isCurrentEpisode: Bool = false
    var isPlaying: Bool = false
    let isSaved: Bool
    let isDownloaded: Bool
    let isDownloading: Bool
    @State private var showingInformation = false
    @State private var informationChapters: [EpisodeInfoChapter] = []
    let onToggle: () -> Void
    let onPlay: () -> Void
    let onQueue: () -> Void
    let onDownload: () -> Void
    let onMarkPlayed: () -> Void
    let onSave: () -> Void
    var onAddToPlaylist: () -> Void = {}
    var removeActionTitle: String = "Arkivera avsnitt"
    var canQueue: Bool = true
    var canDownload: Bool = true
    var canMarkPlayed: Bool = true
    var canAddToPlaylist: Bool = true
    var canRemove: Bool = true
    let onRemove: () -> Void

    private var remainingLabel: String? {
        guard episode.duration.isFinite,
              episode.duration > 0,
              episode.progress.isFinite,
              episode.progress > 0.01,
              episode.progress < 0.995 else { return nil }
        let remainingSeconds = episode.duration * (1 - min(max(episode.progress, 0), 1))
        let remainingMinutes = max(1, Int(ceil(remainingSeconds / 60)))
        return String.localizedStringWithFormat(NSLocalizedString("%d min kvar", comment: "Remaining listening time in an episode row"), remainingMinutes)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                PodcastArtwork(
                    symbol: episode.artworkSymbol,
                    tint: episode.artworkTint,
                    artworkURL: episode.artworkURL,
                    size: 66
                )

                Button(action: onToggle) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(episode.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(PoddyTheme.ink)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if isCurrentEpisode {
                                Image(systemName: isPlaying ? "waveform" : "play.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .accessibilityLabel(Text(LocalizedStringKey(isPlaying ? "Spelas nu" : "Pausat avsnitt")))
                            }
                        }
                        Text(episode.podcast)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Text(episode.subtitle)
                            if let remainingLabel {
                                Text("·")
                                Text(remainingLabel)
                            } else if episode.duration > 0 {
                                Text("·")
                                Text(episode.durationLabel)
                            }
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    showingInformation = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .frame(width: 30, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Avsnittsinformation för \\(episode.title)")
                .accessibilityHint("Visar avsnittets beskrivning och detaljer")

                Button(action: onPlay) {
                    Image(systemName: isCurrentEpisode && isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(PoddyTheme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(LocalizedStringKey(isCurrentEpisode && isPlaying ? "Pausa \(episode.title)" : "Spela \(episode.title)")))

                Button(action: onToggle) {
                    Image(systemName: isExpanded ? "chevron.up" : "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .frame(width: 32, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(LocalizedStringKey(isExpanded ? "Dölj åtgärder" : "Visa åtgärder för \(episode.title)")))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 15)

            if isExpanded {
                HStack(spacing: 0) {
                    actionButton("play.fill", title: "Spela", action: onPlay)
                    if canQueue {
                        actionButton("text.line.first.and.arrowtriangle.forward", title: "Kö", action: onQueue)
                    }
                    if canDownload {
                        actionButton(isDownloaded ? "checkmark.circle.fill" : "arrow.down.to.line",
                                     title: isDownloading ? "Hämtar…" : (isDownloaded ? "Nedladdad" : "Hämta"),
                                     action: onDownload)
                            .disabled(isDownloading || isDownloaded)
                    }
                    actionButton(isSaved ? "bookmark.fill" : "bookmark",
                                 title: isSaved ? "Sparat" : "Spara", action: onSave)
                    if canAddToPlaylist {
                        actionButton("text.badge.plus", title: "Spellista", action: onAddToPlaylist)
                    }
                    if canMarkPlayed {
                        actionButton("checkmark.circle", title: episode.isPlayed ? "Olyssnat" : "Lyssnat", action: onMarkPlayed)
                    }
                    if canRemove {
                        actionButton("archivebox", title: "Arkivera", action: onRemove, destructive: true)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.top, 12)
                .padding(.bottom, 13)
                .overlay(alignment: .top) {
                    Rectangle().fill(PoddyTheme.separator).frame(height: 1)
                        .padding(.horizontal, 12)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(isCurrentEpisode ? PoddyTheme.accentSoft.opacity(0.42) : PoddyTheme.canvas)
        .overlay(alignment: .leading) {
            if isCurrentEpisode {
                Capsule()
                    .fill(PoddyTheme.accent)
                    .frame(width: 3)
                    .padding(.vertical, 9)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(PoddyTheme.separator)
                .frame(height: 1)
                .padding(.horizontal, 12)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    let horizontal = value.translation.width
                    let vertical = value.translation.height
                    guard abs(horizontal) > 72, abs(horizontal) > abs(vertical) * 1.3 else { return }
                    if horizontal > 0, canMarkPlayed {
                        onMarkPlayed()
                    } else if horizontal < 0, canRemove {
                        onRemove()
                    }
                }
        )
        .animation(.easeInOut(duration: 0.18), value: isExpanded)
        .sheet(isPresented: $showingInformation) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(episode.title)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(PoddyTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(episode.podcast)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                        HStack(spacing: 12) {
                            Label(episode.subtitle, systemImage: "calendar")
                            if episode.duration > 0 {
                                Label(episode.durationLabel, systemImage: "clock")
                            }
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        Rectangle()
                            .fill(PoddyTheme.separator)
                            .frame(height: 1)
                        Text("Beskrivning")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(PoddyTheme.ink)
                        Text(episode.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                             ? "Ingen beskrivning finns tillgänglig för det här avsnittet."
                             : episode.description)
                            .font(.system(size: 15))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !informationChapters.isEmpty {
                            Rectangle()
                                .fill(PoddyTheme.separator)
                                .frame(height: 1)
                            HStack {
                                Text("Kapitel")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Spacer()
                                Text("\(informationChapters.count)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            ForEach(Array(informationChapters.enumerated()), id: \.offset) { _, chapter in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(infoChapterTime(chapter.start))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(PoddyTheme.accent)
                                        .frame(width: 48, alignment: .leading)
                                    Text(chapter.title)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(22)
                }
                .background(PoddyTheme.canvas.ignoresSafeArea())
                .navigationTitle("Avsnittsinformation")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Klart") { showingInformation = false }
                    }
                }
            }
            .task(id: episode.chapterURL) { await loadInformationChapters() }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func loadInformationChapters() async {
        informationChapters = []
        guard let url = episode.chapterURL else { return }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            let (data, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else { return }
            let document = try JSONDecoder().decode(EpisodeInfoChapterDocument.self, from: data)
            informationChapters = document.chapters
                .filter { $0.start.isFinite && $0.start >= 0 && !$0.title.isEmpty }
                .sorted { $0.start < $1.start }
        } catch {
            if !Task.isCancelled { informationChapters = [] }
        }
    }

    private func infoChapterTime(_ value: TimeInterval) -> String {
        let seconds = max(0, Int(value))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func actionButton(_ symbol: String, title: String, action: @escaping () -> Void, destructive: Bool = false) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(destructive ? Color.red : PoddyTheme.accent)
                Text(LocalizedStringKey(title))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(destructive ? Color.red : PoddyTheme.secondaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 43)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private actor PodcastArtworkDiskCache {
    static let shared = PodcastArtworkDiskCache()
    private let directory: URL
    private var inFlight: [String: Task<Data, Error>] = [:]

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        directory = caches.appendingPathComponent("PoddyPodcastArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func fileURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest).appendingPathExtension("image")
    }

    /// A source object alone does not prove that the image can be decoded.
    /// Force thumbnail decoding before accepting bytes into the persistent cache.
    private static func isDecodableImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 512
                ] as CFDictionary
              ) else {
            return false
        }
        return thumbnail.width > 0 && thumbnail.height > 0
    }

    /// Shares one network request between every visible artwork view using the
    /// same URL. Successful responses are persisted for later view recreation.
    func data(for url: URL) async throws -> Data {
        let cachedURL = fileURL(for: url)
        if let cached = try? Data(contentsOf: cachedURL), !cached.isEmpty {
            if Self.isDecodableImage(cached) {
                return cached
            }
            // Discard damaged cache entries instead of showing a permanent
            // placeholder on every subsequent appearance.
            try? FileManager.default.removeItem(at: cachedURL)
        }

        let key = url.absoluteString
        if let existing = inFlight[key] {
            return try await existing.value
        }

        var request = URLRequest(url: url)
        // The validated disk cache above is the source of truth. Bypass URLCache
        // here so a previously cached error or partial CDN response cannot keep
        // a missing cover stuck on its placeholder after a retry.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 30
        request.setValue("image/*", forHTTPHeaderField: "Accept")

        let task = Task.detached(priority: .utility) {
            let (data, response) = try await URLSession.shared.data(for: request)
            let maximumArtworkSize = 8 * 1_024 * 1_024
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  response.mimeType?.lowercased() != "text/html",
                  !data.isEmpty,
                  data.count <= maximumArtworkSize,
                  Self.isDecodableImage(data) else {
                throw URLError(.cannotDecodeContentData)
            }
            return data
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }

        let data = try await task.value
        try? data.write(to: fileURL(for: url), options: .atomic)
        return data
    }
}
private struct PodcastArtworkLoadingEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var podcastArtworkLoadingEnabled: Bool {
        get { self[PodcastArtworkLoadingEnabledKey.self] }
        set { self[PodcastArtworkLoadingEnabledKey.self] = newValue }
    }
}

struct PodcastArtwork: View {
    private struct LoadingTaskKey: Hashable {
        let artworkURL: String?
        let isEnabled: Bool
    }

    private static let imageCache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 300
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()
    @Environment(\.podcastArtworkLoadingEnabled) private var artworkLoadingEnabled
    let symbol: String
    let tint: String
    var artworkURL: String? = nil
    let size: CGFloat
    var cornerRadius: CGFloat = 12
    @State private var cachedImage: UIImage?
    @State private var loadedArtworkURL: String?

    private var color: Color {
        switch tint {
        case "teal": return Color(red: 0.02, green: 0.48, blue: 0.46)
        case "blue": return Color(red: 0.08, green: 0.28, blue: 0.72)
        case "orange": return Color(red: 0.91, green: 0.37, blue: 0.13)
        case "charcoal": return Color(red: 0.12, green: 0.12, blue: 0.13)
        default: return Color(red: 0.20, green: 0.20, blue: 0.21)
        }
    }

    var body: some View {
        Group {
            if let cachedImage, loadedArtworkURL == artworkURL {
                Image(uiImage: cachedImage)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(PoddyTheme.separator, lineWidth: 0.8)
        }
        .accessibilityHidden(true)
        .task(id: LoadingTaskKey(artworkURL: artworkURL, isEnabled: artworkLoadingEnabled)) {
            // Hidden, pre-mounted tabs retain their current artwork but do not
            // start additional network or disk work until the tab becomes active.
            guard artworkLoadingEnabled else { return }
            guard let artworkURL, let url = URL(string: artworkURL),
                  let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
                loadedArtworkURL = nil
                return
            }
            let key = url as NSURL
            if let image = Self.imageCache.object(forKey: key) {
                cachedImage = image
                loadedArtworkURL = artworkURL
                return
            }

            do {
                let data = try await PodcastArtworkDiskCache.shared.data(for: url)
                // ImageIO thumbnail creation is CPU-intensive. Decode away from
                // the main actor so a burst of newly downloaded podcast covers
                // cannot stall scrolling, tab changes, or episode navigation.
                let cgImage = await Task.detached(priority: .utility) {
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                        return nil as CGImage?
                    }
                    return CGImageSourceCreateThumbnailAtIndex(
                        source,
                        0,
                        [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceShouldCacheImmediately: true,
                            kCGImageSourceThumbnailMaxPixelSize: 512
                        ] as CFDictionary
                    )
                }.value
                guard !Task.isCancelled, let cgImage else { return }
                let image = UIImage(cgImage: cgImage)
                let cost = cgImage.bytesPerRow * cgImage.height
                Self.imageCache.setObject(image, forKey: key, cost: cost)
                cachedImage = image
                loadedArtworkURL = artworkURL
            } catch {
                // Keep the placeholder. A later activation can retry.
            }
        }
    }

    private static func decodeArtwork(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 512
                ] as CFDictionary
              ) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(color.gradient)
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
        }
    }
}


private struct EpisodeInfoChapterDocument: Decodable {
    let chapters: [EpisodeInfoChapter]
}

private struct EpisodeInfoChapter: Decodable {
    let start: TimeInterval
    let title: String

    private enum CodingKeys: String, CodingKey {
        case startTime
        case start
        case title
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
        } else {
            start = 0
        }
        title = try values.decode(String.self, forKey: .title)
    }
}
