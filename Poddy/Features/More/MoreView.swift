import SwiftUI

struct MoreView: View {
    let onPlay: (Episode) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("Lyssna") {
                    NavigationLink {
                        QueueView(onPlay: onPlay)
                    } label: {
                        Label("Spelkön", systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    NavigationLink {
                        SavedEpisodesView(onPlay: onPlay)
                    } label: {
                        Label("Sparade avsnitt", systemImage: "bookmark")
                    }
                    NavigationLink {
                        PlayedEpisodesView(onPlay: onPlay)
                    } label: {
                        Label("Lyssningshistorik", systemImage: "clock.arrow.circlepath")
                    }
                    NavigationLink {
                        DownloadsView(onPlay: onPlay)
                    } label: {
                        Label("Nedladdningar", systemImage: "arrow.down.circle")
                    }
                    NavigationLink {
                        PlaylistsView(onPlay: onPlay)
                    } label: {
                        Label("Spellistor", systemImage: "music.note.list")
                    }
                }

                Section("Poddy") {
                    NavigationLink {
                        GlobalSettingsView()
                    } label: {
                        Label("Inställningar", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .tint(PoddyTheme.accent)
            .navigationTitle("Mer")
        }
    }
}
