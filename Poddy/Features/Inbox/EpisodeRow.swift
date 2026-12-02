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
                    size: 58
                )

                Button(action: onToggle) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.title)
                            .font(.system(size: 14, weight: .semibold))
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
                        .frame(width: 38, height: 38)
                        .background(PoddyTheme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Spela \(episode.title)")

                Menu {
                    if canQueue {
                        Button(action: onQueue) {
                            Label("Lägg i kön", systemImage: "text.line.first.and.arrowtriangle.forward")
                        }
                    }

                    Button(action: onSave) {
                        Label(isSaved ? "Ta bort från sparade" : "Spara avsnitt",
                              systemImage: isSaved ? "bookmark.slash" : "bookmark")
                    }

                    if canAddToPlaylist {
                        Button(action: onAddToPlaylist) {
                            Label("Lägg i lista", systemImage: "text.badge.plus")
                        }
                    }
                    if canDownload {
                        Button(action: onDownload) {
                            Label(isDownloading ? "Hämtar…" : (isDownloaded ? "Redan nedladdat" : "Hämta avsnitt"),
                                  systemImage: "arrow.down.to.line")
                        }
                        .disabled(isDownloading || isDownloaded)
                    }
                    if canMarkPlayed {
                        Button(action: onMarkPlayed) {
                            Label(episode.isPlayed ? "Markera som olyssnat" : "Markera som lyssnat",
                                  systemImage: "checkmark.circle")
                        }
                    }
                    if canRemove {
                        Button(role: .destructive, action: onRemove) {
                            Label(removeActionTitle, systemImage: "tray.and.arrow.down")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .frame(width: 32, height: 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Fler åtgärder för \(episode.title)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 13)

            if isExpanded {
                HStack(spacing: 0) {
                    if canQueue {
                        actionButton("text.line.first.and.arrowtriangle.forward", title: "Kö", action: onQueue)
                    }
                    if canDownload {
                        actionButton("arrow.down.to.line", title: isDownloading ? "Hämtar" : (isDownloaded ? "Nedladdad" : "Hämta"), action: onDownload)
                            .disabled(isDownloading || isDownloaded)
                    }
                    actionButton(isSaved ? "bookmark.fill" : "bookmark", title: isSaved ? "Sparat" : "Spara", action: onSave)
                    if canAddToPlaylist {
                        actionButton("text.badge.plus", title: "Spellista", action: onAddToPlaylist)
                    }
                    if canMarkPlayed {
                        actionButton("checkmark.circle", title: "Lyssnat", action: onMarkPlayed)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 11)
                .padding(.bottom, 12)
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
        .if(canMarkPlayed) { view in
            view.accessibilityAction(named: Text("Markera som lyssnat"), onMarkPlayed)
        }
        .if(canRemove) { view in
            view.accessibilityAction(named: Text(removeActionTitle), onRemove)
        }
        .animation(.easeInOut(duration: 0.18), value: isExpanded)
    }

    private func actionButton(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PoddyTheme.accent)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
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
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(PoddyTheme.separator, lineWidth: 0.8)
        }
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
