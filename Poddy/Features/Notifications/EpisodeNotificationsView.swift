import SwiftUI
import SwiftData

struct EpisodeNotificationsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \StoredEpisode.firstSeenAt, order: .reverse) private var allEpisodes: [StoredEpisode]
    let onPlay: (Episode) -> Void
    let isPlayingEpisode: (Episode) -> Bool
    let onTogglePlayback: (Episode) -> Void
    @AppStorage("poddy.notifications.lastViewedAt") private var lastViewedAt = 0.0

    private var notifications: [StoredEpisode] {
        let unreadInboxEpisodes = allEpisodes.filter { episode in
            episode.isInInbox && !episode.isPlayed
        }
        return unreadInboxEpisodes.sorted { lhs, rhs in
            notificationDate(for: lhs) > notificationDate(for: rhs)
        }
    }

    private func notificationDate(for episode: StoredEpisode) -> Date {
        episode.publishedAt ?? episode.firstSeenAt
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center, spacing: 12) {
                    PoddyMascotView(pose: .newPodcasts, size: 78)
                    VStack(alignment: .leading, spacing: 6) {
                    Text("Nya avsnitt")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .tracking(-0.9)
                        .foregroundStyle(PoddyTheme.ink)
                    Text("Här visas nya avsnitt som Poddy har upptäckt och meddelat dig om.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                }
                .padding(.top, 3)
                    }

                if unreadCount > 0 {
                    HStack {
                        Text("Du har \(unreadCount) olästa notiser")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                        Spacer()
                        Button("Markera alla som lästa") { markAllAsRead() }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(PoddyTheme.accent)
                    }
                }

                if notifications.isEmpty {
                    PoddyEmptyState(
                        symbol: "bell",
                        title: "Inkorgen är tom",
                        message: "Nya avsnitt från dina poddar visas här när de upptäcks."
                    )
                    .padding(.top, 36)
                } else {
                    HStack(spacing: 7) {
                        Text("I INKORGEN")
                            .font(.system(size: 9, weight: .heavy))
                            .tracking(1)
                            .foregroundStyle(PoddyTheme.secondaryInk)
                        Text("\(notifications.count)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(PoddyTheme.accent, in: Capsule())
                    }

                    LazyVStack(spacing: 0) {
                        ForEach(notifications, id: \.stableID) { stored in
                            let episode = makeEpisode(stored)
                            let currentlyPlaying = isPlayingEpisode(episode)
                            HStack(spacing: 12) {
                                PodcastArtwork(
                                    symbol: "waveform",
                                    tint: "orange",
                                    artworkURL: stored.artworkURL,
                                    size: 58
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                                Button {
                                    stored.isNotificationRead = true
                                    try? modelContext.save()
                                    onPlay(episode)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(stored.podcastTitle.uppercased())
                                            .font(.system(size: 9, weight: .bold))
                                            .tracking(0.8)
                                            .foregroundStyle(PoddyTheme.accent)
                                            .lineLimit(1)
                                        Text(stored.title)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(PoddyTheme.ink)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Text(stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Nytt avsnitt")
                                            .font(.caption)
                                            .foregroundStyle(PoddyTheme.secondaryInk)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if !stored.isNotificationRead { Circle().fill(PoddyTheme.accent).frame(width: 8, height: 8) }
                                Button {
                                    stored.isNotificationRead = true
                                    try? modelContext.save()
                                    onTogglePlayback(episode)
                                } label: {
                                    Image(systemName: currentlyPlaying ? "pause.circle.fill" : "play.circle.fill")
                                        .font(.system(size: 27))
                                        .foregroundStyle(PoddyTheme.accent)
                                        .frame(width: 36, height: 42)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(currentlyPlaying ? "Pausa \(stored.title)" : "Spela \(stored.title)")
                            }
                            .padding(.vertical, 13)
                            .padding(.horizontal, 8)
                            .background(stored.isNotificationRead ? Color.clear : PoddyTheme.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                            Divider().overlay(PoddyTheme.separator)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 32)
        }
        .background(PoddyTheme.canvas.ignoresSafeArea())
    }

    private var unreadCount: Int {
        notifications.filter { !$0.isNotificationRead }.count
    }

    private func markAllAsRead() {
        for episode in notifications where !episode.isNotificationRead {
            episode.isNotificationRead = true
        }
        lastViewedAt = Date().timeIntervalSince1970
        try? modelContext.save()
    }

    private func makeEpisode(_ stored: StoredEpisode) -> Episode {
        let localURL: URL? = {
            guard let path = stored.downloadedAudioPath,
                  FileManager.default.fileExists(atPath: path) else { return nil }
            return URL(fileURLWithPath: path)
        }()
        return Episode(
            persistentID: stored.stableID,
            podcast: stored.podcastTitle,
            title: stored.title,
            subtitle: stored.publishedAt?.formatted(date: .abbreviated, time: .omitted) ?? "Avsnitt",
            duration: stored.duration ?? 0,
            artworkSymbol: "waveform",
            artworkTint: "orange",
            artworkURL: stored.artworkURL,
            audioURL: localURL ?? stored.audioURL.flatMap(URL.init(string:)),
            chapterURL: stored.chapterURL.flatMap(URL.init(string:)),
            isPlayed: stored.isPlayed,
            isSaved: stored.isSaved,
            isInInbox: stored.isInInbox,
            progress: stored.duration.map { $0 > 0 ? stored.playbackPosition / $0 : 0 } ?? 0
        )
    }
}
