import SwiftUI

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
    let onRemove: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                PodcastArtwork(symbol: episode.artworkSymbol, tint: episode.artworkTint, artworkURL: episode.artworkURL, size: 62)

                Button(action: onToggle) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.podcast)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PoddyTheme.ink)
                        Text(episode.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(PoddyTheme.ink)
                            .lineLimit(2)
                        Text("\(episode.subtitle) · \(episode.durationLabel)")
                            .font(.caption)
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
            }
            .padding(10)

            if isExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 9) {
                        actionButton("text.line.first.and.arrowtriangle.forward", title: "Lägg i kö", action: onQueue)
                        actionButton(isDownloading ? "arrow.down.circle" : "arrow.down.to.line", title: isDownloading ? "Laddar…" : (isDownloaded ? "Nedladdad" : "Ladda ner"), action: onDownload)
                            .disabled(isDownloading || isDownloaded)
                        actionButton("play.fill", title: "Spela", action: onPlay)
                        actionButton(isSaved ? "bookmark.fill" : "bookmark", title: isSaved ? "Sparat" : "Spara", action: onSave)
                        actionButton("text.badge.plus", title: "Lägg i lista", action: onAddToPlaylist, tint: PoddyTheme.turquoise)
                        actionButton("checkmark.circle", title: "Lyssnat", action: onMarkPlayed)
                        actionButton("trash", title: "Ta bort", action: onRemove, tint: .red)
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.vertical, 11)
                .background(PoddyTheme.subtleSurface.opacity(0.8))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .poddyCard()
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isExpanded ? PoddyTheme.accent.opacity(0.28) : .clear, lineWidth: 1)
        }
        .animation(.snappy(duration: 0.22), value: isExpanded)
    }

    private func actionButton(_ symbol: String, title: String, action: @escaping () -> Void, tint: Color = PoddyTheme.ink) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(height: 20)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(PoddyTheme.elevatedSurface, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct PodcastArtwork: View {
    let symbol: String
    let tint: String
    var artworkURL: String? = nil
    let size: CGFloat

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
            if let artworkURL, let url = URL(string: artworkURL) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(color.gradient)
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
        }
    }
}
