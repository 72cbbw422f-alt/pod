import SwiftUI
import SwiftData

struct PodcastSettingsView: View {
    @Environment(\\.dismiss) private var dismiss
    @Environment(\\.modelContext) private var modelContext
    @Bindable var subscription: PodcastSubscription

    var body: some View {
        NavigationStack {
            Form {
                Section("Nya avsnitt") {
                    Toggle("Följ nya avsnitt", isOn: $subscription.followsNewEpisodes)
                    Toggle("Notiser om nya avsnitt", isOn: $subscription.notifiesNewEpisodes)
                    Toggle("Lägg nya avsnitt i Inkorgen", isOn: $subscription.includeInInbox)
                    Toggle("Ladda ner automatiskt", isOn: $subscription.automaticDownloadsEnabled)
                        .disabled(!subscription.followsNewEpisodes || !subscription.includeInInbox)
                    Toggle("Fäst podcast högst upp", isOn: $subscription.isPinned)
                }

                Section("Avsnittslistor") {
                    Picker("Current – sortering", selection: $subscription.currentSortOrder) {
                        Text("Nyaste först").tag("newest")
                        Text("Äldsta först").tag("oldest")
                    }
                    Picker("All – sortering", selection: $subscription.allSortOrder) {
                        Text("Nyaste först").tag("newest")
                        Text("Äldsta först").tag("oldest")
                    }
                    Picker("Avsnittsgräns", selection: $subscription.episodeLimit) {
                        Text("Obegränsat").tag(0)
                        Text("Senaste 10").tag(10)
                        Text("Senaste 25").tag(25)
                        Text("Senaste 50").tag(50)
                        Text("Senaste 100").tag(100)
                    }
                    Toggle("Inkorgen", isOn: $subscription.includeInInbox)
                    Toggle("Queue", isOn: $subscription.includeInQueue)
                    Toggle("Ej påbörjade", isOn: $subscription.includeInUnplayed)
                }

                Section("Rensning") {
                    Toggle("Radera automatiskt efter lyssning", isOn: $subscription.autoDeletePlayed)
                    if subscription.autoDeletePlayed {
                        Stepper("Efter \\(subscription.autoDeleteAfterHours) timmar", value: $subscription.autoDeleteAfterHours, in: 1...168)
                    }
                }

                Section("Filtrera innehåll") {
                    Toggle("Hoppa över promos och repriser", isOn: $subscription.skipPromos)
                }

                Section("Intro och outro") {
                    Toggle("Hoppa över intro", isOn: $subscription.skipIntro)
                    if subscription.skipIntro {
                        Stepper("Hoppa över \\(Int(subscription.introSkipSeconds)) sekunder",
                                value: $subscription.introSkipSeconds, in: 0...180, step: 5)
                    }
                    Toggle("Hoppa över outro", isOn: $subscription.skipOutro)
                    if subscription.skipOutro {
                        Stepper("Hoppa över \\(Int(subscription.outroSkipSeconds)) sekunder",
                                value: $subscription.outroSkipSeconds, in: 0...180, step: 5)
                    }
                }
            }
            .navigationTitle("\\(subscription.title) – inställningar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klar") {
                        try? modelContext.save()
                        dismiss()
                    }
                }
            }
        }
        .tint(PoddyTheme.accent)
    }
}
