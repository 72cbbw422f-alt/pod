import SwiftUI

private enum MoreDestination: String, Identifiable {
    case queue, saved, history, downloads, playlists, settings
    var id: String { rawValue }
}

struct MoreView: View {
    let onPlay: (Episode) -> Void
    @State private var destination: MoreDestination?

    var body: some View {
        NavigationStack {
            List {
                Section("Lyssna") {
                    destinationButton(.queue, title: "Spelkön", symbol: "text.line.first.and.arrowtriangle.forward")
                    destinationButton(.saved, title: "Sparade avsnitt", symbol: "bookmark")
                    destinationButton(.history, title: "Lyssningshistorik", symbol: "clock.arrow.circlepath")
                    destinationButton(.downloads, title: "Nedladdningar", symbol: "arrow.down.circle")
                    destinationButton(.playlists, title: "Spellistor", symbol: "music.note.list")
                }

                Section("Poddy") {
                    destinationButton(.settings, title: "Inställningar", symbol: "slider.horizontal.3")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .tint(PoddyTheme.accent)
            .navigationTitle("Mer")
            .sheet(item: $destination) { route in
                switch route {
                case .queue:
                    QueueView(onPlay: onPlay)
                case .saved:
                    SavedEpisodesView(onPlay: onPlay)
                case .history:
                    PlayedEpisodesView(onPlay: onPlay)
                case .downloads:
                    DownloadsView(onPlay: onPlay)
                case .playlists:
                    PlaylistsView(onPlay: onPlay)
                case .settings:
                    NavigationStack {
                        GlobalSettingsView()
                    }
                }
            }
        }
    }

    private func destinationButton(_ route: MoreDestination, title: String, symbol: String) -> some View {
        Button {
            destination = route
        } label: {
            Label(title, systemImage: symbol)
                .foregroundStyle(PoddyTheme.ink)
        }
    }
}
