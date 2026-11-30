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
            HStack(spacing: 14) {
                PodcastArtwork(symbol: episode.artworkSymbol, tint: episode.artworkTint, artworkURL: episode.artworkURL, size: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button(action: onToggle) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(episode.podcast.uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.0)
                            .foregroundStyle(PoddyTheme.accent)
                            .lineLimit(1)
                        Text(episode.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(PoddyTheme.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("\(episode.subtitle)  ·  \(episode.durationLabel)")
                            .font(.system(size: 12))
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
                        .frame(width: 42, height: 42)
                        .background(PoddyTheme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Spela \(episode.title)")
            }
            .padding(.vertical, 13)

            if isExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 18) {
                        actionButton("text.line.first.and.arrowtriangle.forward", title: "Lägg i kö", action: onQueue)
                        actionButton("arrow.down.to.line", title: isDownloading ? "Laddar…" : (isDownloaded ? "Nedladdad" : "Ladda ner"), action: onDownload)
                            .disabled(isDownloading || isDownloaded)
                        actionButton("play.fill", title: "Spela", action: onPlay)
                        actionButton(isSaved ? "bookmark.fill" : "bookmark", title: isSaved ? "Sparat" : "Spara", action: onSave)
                        actionButton("text.badge.plus", title: "Lägg i lista", action: onAddToPlaylist)
                        actionButton("checkmark.circle", title: "Lyssnat", action: onMarkPlayed)
                        actionButton("tray.and.arrow.down", title: "Ta bort", action: onRemove)
                    }
                    .padding(.vertical, 12)
                }
                .overlay(alignment: .top) { Rectangle().fill(PoddyTheme.separator).frame(height: 1) }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(PoddyTheme.separator).frame(height: 1) }
        .contentShape(Rectangle())
        .animation(.snappy(duration: 0.22), value: isExpanded)
    }

    private func actionButton(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(PoddyTheme.secondaryInk)
            .frame(minWidth: 48)
            .contentShape(Rectangle())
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
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { placeholder }
                }
            } else { placeholder }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.gradient)
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
        }
    }
}
