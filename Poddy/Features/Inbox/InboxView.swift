import SwiftUI

struct InboxView: View {
    let episodes: [Episode]
    let onPlay: (Episode) -> Void
    let onMarkPlayed: (Episode) -> Void
    let onRemove: (Episode) -> Void
    let onSave: (Episode) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if episodes.isEmpty {
                    VStack(spacing: 16) {
                        PoddyMascotView(size: 104)
                        Text("Inkorgen är tom")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(PoddyTheme.ink)
                        Text("Nya avsnitt dyker upp här när du följer poddar.")
                            .font(.subheadline)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .multilineTextAlignment(.center)
                    }
                    .padding(32)
                } else {
                    List {
                        ForEach(episodes) { episode in
                            EpisodeRow(episode: episode, onPlay: { onPlay(episode) })
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button {
                                        onMarkPlayed(episode)
                                    } label: {
                                        Label("Lyssnat", systemImage: "checkmark")
                                    }
                                    .tint(.green)

                                    Button {
                                        onSave(episode)
                                    } label: {
                                        Label("Spara", systemImage: "bookmark")
                                    }
                                    .tint(PoddyTheme.accent)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        onRemove(episode)
                                    } label: {
                                        Label("Ta bort", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(PoddyTheme.canvas)
            .navigationTitle("Inkorg")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {} label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .foregroundStyle(PoddyTheme.ink)
                    }
                }
            }
        }
    }
}

private struct PoddyMascotView: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(PoddyTheme.accent.opacity(0.12))
            Image(systemName: "headphones")
                .font(.system(size: size * 0.43, weight: .medium))
                .foregroundStyle(PoddyTheme.accent)
            Image(systemName: "play.fill")
                .font(.system(size: size * 0.18, weight: .bold))
                .foregroundStyle(.white)
                .padding(size * 0.12)
                .background(PoddyTheme.accent, in: Circle())
                .offset(y: size * 0.28)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Poddy")
    }
}
