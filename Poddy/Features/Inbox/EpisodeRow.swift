import SwiftUI
import UIKit
import Foundation
import ImageIO
import CryptoKit

struct EpisodeRow: View {
    let episode: Episode
    let isExpanded: Bool
    let isSaved: Bool
    let isDownloaded: Bool
    let isDownloading: Bool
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
                        Text(episode.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(PoddyTheme.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(episode.podcast)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Text(episode.subtitle)
                            if episode.duration > 0 {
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

                Button(action: onPlay) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(PoddyTheme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Spela \(episode.title)")

                Button(action: onToggle) {
                    Image(systemName: isExpanded ? "chevron.up" : "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .frame(width: 32, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Dölj åtgärder" : "Visa åtgärder för \(episode.title)")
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
        .background(PoddyTheme.canvas)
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
    }

    private func actionButton(_ symbol: String, title: String, action: @escaping () -> Void, destructive: Bool = false) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(destructive ? Color.red : PoddyTheme.accent)
                Text(title)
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

    func data(for url: URL) -> Data? {
        try? Data(contentsOf: fileURL(for: url))
    }

    func store(_ data: Data, for url: URL) {
        try? data.write(to: fileURL(for: url), options: .atomic)
    }
}

struct PodcastArtwork: View {
    private static let imageCache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 300
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()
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
        .task(id: artworkURL) {
            // Keep the current image during a same-URL task restart. A changed URL
            // is hidden by the loadedArtworkURL check in body, without flashing the
            // placeholder while a valid cached copy is restored.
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

            // NSCache may be purged by iOS; disk cache survives view recreation
            // and memory pressure, avoiding repeated artwork downloads.
            if let data = await PodcastArtworkDiskCache.shared.data(for: url),
               let image = Self.decodeArtwork(data) {
                Self.imageCache.setObject(image, forKey: key)
                guard !Task.isCancelled else { return }
                cachedImage = image
                loadedArtworkURL = artworkURL
                return
            }
            do {
                var request = URLRequest(url: url)
                request.cachePolicy = .returnCacheDataElseLoad
                request.timeoutInterval = 15
                request.networkServiceType = .responsiveData
                request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                let maximumArtworkSize = 8 * 1_024 * 1_024
                let expectedSize = response.expectedContentLength
                guard !Task.isCancelled,
                      (response as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) == true,
                      response.mimeType?.lowercased() != "text/html",
                      expectedSize <= 0 || expectedSize <= Int64(maximumArtworkSize) else { return }
                var data = Data()
                data.reserveCapacity(expectedSize > 0 ? Int(expectedSize) : 128 * 1_024)
                for try await byte in bytes {
                    try Task.checkCancellation()
                    guard data.count < maximumArtworkSize else { return }
                    data.append(byte)
                }
                guard !data.isEmpty,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let cgImage = CGImageSourceCreateThumbnailAtIndex(
                        source,
                        0,
                        [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceShouldCacheImmediately: true,
                            kCGImageSourceThumbnailMaxPixelSize: 512
                        ] as CFDictionary
                      ) else { return }
                let image = UIImage(cgImage: cgImage)
                let cost = cgImage.bytesPerRow * cgImage.height
                Self.imageCache.setObject(image, forKey: key, cost: cost)
                await PodcastArtworkDiskCache.shared.store(data, for: url)
                guard !Task.isCancelled else { return }
                cachedImage = image
                loadedArtworkURL = artworkURL
            } catch {
                // Keep the lightweight placeholder; a later appearance can retry.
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
