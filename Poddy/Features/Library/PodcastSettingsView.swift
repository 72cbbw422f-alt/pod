import SwiftUI
import SwiftData

struct PodcastSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Bindable var subscription: PodcastSubscription

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("PODDINSTÄLLNINGAR")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(PoddyTheme.accent)
                        Text(subscription.title)
                            .font(PoddyTheme.titleFont(27))
                            .foregroundStyle(PoddyTheme.ink)
                        Text("Anpassa hur podden visas och sorteras.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(.top, 10)

                    VStack(alignment: .leading, spacing: 10) {
                        settingsHeading("BIBLIOTEK")
                        VStack(spacing: 0) {
                            Toggle(isOn: $subscription.isPinned) {
                                settingsLabel(
                                    symbol: "pin",
                                    title: "Fäst podcast högst upp",
                                    subtitle: "Visa podden före övriga i biblioteket"
                                )
                            }
                            .tint(PoddyTheme.accent)
                            .padding(15)
                        }
                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 0.8))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        settingsHeading("AKTIVA AVSNITT")
                        sortCard(selection: $subscription.currentSortOrder)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        settingsHeading("ALLA AVSNITT")
                        sortCard(selection: $subscription.allSortOrder)
                        Text("Alla avsnitt visar podcastens hela tillgängliga arkiv. Ett avsnitt blir aktivt först när du trycker på plus.")
                            .font(.system(size: 12))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 3)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
            .background(PoddyTheme.canvas.ignoresSafeArea())
            .navigationTitle("Inställningar")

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

    private func settingsHeading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(PoddyTheme.secondaryInk)
            .padding(.horizontal, 3)
    }

    private func settingsLabel(symbol: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PoddyTheme.accent)
                .frame(width: 40, height: 40)
                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(PoddyTheme.ink)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(PoddyTheme.secondaryInk)
            }
        }
    }

    private func sortCard(selection: Binding<String>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(PoddyTheme.accent)
                    .frame(width: 40, height: 40)
                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 13))
                Text("Sorteringsordning")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(PoddyTheme.ink)
                Spacer()
                Picker("Sortering", selection: selection) {
                    Text("Nyaste först").tag("newest")
                    Text("Äldsta först").tag("oldest")
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(PoddyTheme.accent)
            }
            .padding(15)
        }
        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 0.8))
    }
}
