import SwiftUI

private enum MoreDestination: String, Identifiable {
    case queue, saved, history, downloads, playlists, settings
    var id: String { rawValue }
}

struct MoreView: View {
    let onPlay: (Episode) -> Void
    @State private var destination: MoreDestination?

    var body: some View {
        ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Mer")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .tracking(-1)
                            .foregroundStyle(PoddyTheme.ink)
                        Text("Ditt lyssnande, samlat på ett ställe.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(.top, 18)

                    VStack(alignment: .leading, spacing: 11) {
                        sectionHeading("Ditt lyssnande", detail: "5 genvägar")
                        VStack(spacing: 0) {
                            destinationRow(.queue, title: "Spelkön", subtitle: "Det som väntar på att spelas", symbol: "text.line.first.and.arrowtriangle.forward")
                            rowDivider
                            destinationRow(.saved, title: "Sparade avsnitt", subtitle: "Avsnitt du vill behålla", symbol: "bookmark")
                            rowDivider
                            destinationRow(.history, title: "Lyssningshistorik", subtitle: "Tidigare färdiglyssnat", symbol: "clock.arrow.circlepath")
                            rowDivider
                            destinationRow(.downloads, title: "Nedladdningar", subtitle: "Lyssna även utan internet", symbol: "arrow.down.circle")
                            rowDivider
                            destinationRow(.playlists, title: "Spellistor", subtitle: "Dina egna samlingar", symbol: "music.note.list")
                        }
                        .padding(.horizontal, 15)
                        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 11) {
                        sectionHeading("Poddy", detail: nil)
                        destinationRow(.settings, title: "Inställningar", subtitle: "Import, export och uppspelning", symbol: "slider.horizontal.3")
                            .padding(.horizontal, 15)
                            .padding(.vertical, 13)
                            .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 1))
                    }

                    HStack(spacing: 8) {
                        PoddyMascotView(pose: .settings, size: 34)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 34, height: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Poddy")
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(PoddyTheme.ink)
                            Text("Lite mer plats för det du gillar att lyssna på.")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                    }
                    .padding(.top, 1)
                    .padding(.bottom, 28)
                }
                .padding(.horizontal, 20)
            }
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $destination) { route in
                switch route {
                case .queue:
                    QueueView(onPlay: onPlay)
                case .saved:
                    SavedEpisodesView(onPlay: onPlay)
                case .history:
                    PlayedEpisodesView(onPlay: onPlay)
                case .downloads:
                    NavigationStack {
                        DownloadsView(onPlay: onPlay)
                    }
                case .playlists:
                    PlaylistsView(onPlay: onPlay)
                case .settings:
                    NavigationStack {
                        GlobalSettingsView()
                    }
                }
            }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(PoddyTheme.separator)
            .frame(height: 1)
            .padding(.leading, 57)
    }

    private func sectionHeading(_ title: String, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(PoddyTheme.sectionFont())
                .foregroundStyle(PoddyTheme.ink)
            Spacer()
            if let detail {
                Text(detail.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(PoddyTheme.secondaryInk)
            }
        }
        .padding(.horizontal, 2)
    }

    private func destinationRow(_ route: MoreDestination, title: String, subtitle: String, symbol: String) -> some View {
        Button {
            destination = route
        } label: {
            HStack(spacing: 13) {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(PoddyTheme.accentSoft)
                    .frame(width: 43, height: 43)
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(PoddyTheme.accent)
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PoddyTheme.ink)
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(PoddyTheme.secondaryInk.opacity(0.75))
            }
            .contentShape(Rectangle())
            .padding(.vertical, 11)
        }
        .buttonStyle(.plain)
    }
}
