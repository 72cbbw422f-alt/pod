import SwiftUI
import SwiftData

struct PodcastSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Bindable var subscription: PodcastSubscription

    var body: some View {
        NavigationStack {
            Form {
                Section("Bibliotek") {
                    Toggle("Fäst podcast högst upp", isOn: $subscription.isPinned)
                }
                Section("Aktiva avsnitt") {
                    Picker("Sortering", selection: $subscription.currentSortOrder) {
                        Text("Nyaste först").tag("newest")
                        Text("Äldsta först").tag("oldest")
                    }
                }
                Section("Alla avsnitt") {
                    Picker("Sortering", selection: $subscription.allSortOrder) {
                        Text("Nyaste först").tag("newest")
                        Text("Äldsta först").tag("oldest")
                    }
                }
                Section {
                    Text("Alla avsnitt visar podcastens hela tillgängliga arkiv. Ett avsnitt blir aktivt först när du trycker på plus.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("\(subscription.title) – inställningar")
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
