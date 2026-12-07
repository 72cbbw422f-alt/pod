import SwiftUI
import SwiftData
import UserNotifications
import UIKit

struct PodcastSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @State private var showingNotificationSettingsAlert = false
    @Bindable var subscription: PodcastSubscription

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .center, spacing: 12) {
                    PoddyMascotView(pose: .settings, size: 72)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("PODDINSTÄLLNINGAR")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(PoddyTheme.accent)
                        Text(subscription.title)
                            .font(PoddyTheme.titleFont(27))
                            .foregroundStyle(PoddyTheme.ink)
                        Text("Styr nya avsnitt, nedladdningar och uppspelning.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    .padding(.top, 10)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        settingsHeading("NYA AVSNITT")
                        VStack(spacing: 0) {
                            preferenceToggle($subscription.followsNewEpisodes, symbol: "tray.and.arrow.down", title: "Följ nya avsnitt", subtitle: "Lägg nya publiceringar i inkorgen")
                            Divider().overlay(PoddyTheme.separator)
                            Toggle(isOn: Binding(
                                get: { subscription.usesGlobalNotifications },
                                set: { followsGlobal in
                                    subscription.usesGlobalNotifications = followsGlobal
                                    try? modelContext.save()
                                }
                            )) {
                                settingsLabel(
                                    symbol: "slider.horizontal.3",
                                    title: "Följ global standard",
                                    subtitle: subscription.usesGlobalNotifications ? "Ändras från huvudinställningarna" : "Eget undantag för den här podden"
                                )
                            }
                            .tint(PoddyTheme.accent)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 14)

                            Divider().overlay(PoddyTheme.separator)
                            preferenceToggle(
                                Binding(
                                    get: { subscription.notificationsEnabled },
                                    set: { enabled in
                                        subscription.usesGlobalNotifications = false
                                        Task { await setNotificationsEnabled(enabled) }
                                    }
                                ),
                                symbol: "bell",
                                title: "Avsnittsnotiser",
                                subtitle: subscription.usesGlobalNotifications ? "Ärvd från global standard" : "Egen inställning för den här podden"
                            )
                            .disabled(subscription.usesGlobalNotifications)
                            .opacity(subscription.usesGlobalNotifications ? 0.55 : 1)
                            Divider().overlay(PoddyTheme.separator)
                            preferenceToggle($subscription.isPinned, symbol: "pin", title: "Fäst överst", subtitle: "Prioritera podden i biblioteket")
                        }
                        .padding(.horizontal, 15)
                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 0.8))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        settingsHeading("NEDLADDNING OCH LAGRING")
                        VStack(spacing: 0) {
                            Toggle(isOn: Binding(
                                get: { subscription.usesGlobalAutomaticDownloads },
                                set: { followsGlobal in
                                    subscription.usesGlobalAutomaticDownloads = followsGlobal
                                    try? modelContext.save()
                                    if followsGlobal ? (UserDefaults.standard.object(forKey: "poddy.defaultAutomaticDownloadsEnabled") as? Bool ?? true) : subscription.automaticDownloadsEnabled {
                                        Task {
                                            await PodcastLibraryService.downloadPendingAutomaticEpisodes(
                                                for: subscription,
                                                in: modelContext
                                            )
                                        }
                                    }
                                }
                            )) {
                                settingsLabel(
                                    symbol: "slider.horizontal.3",
                                    title: "Följ global standard",
                                    subtitle: subscription.usesGlobalAutomaticDownloads ? "Ändras från huvudinställningarna" : "Eget undantag för den här podden"
                                )
                            }
                            .tint(PoddyTheme.accent)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 14)

                            Divider().overlay(PoddyTheme.separator)
                            preferenceToggle(
                                Binding(
                                    get: { subscription.automaticDownloadsEnabled },
                                    set: { enabled in
                                        subscription.usesGlobalAutomaticDownloads = false
                                        subscription.automaticDownloadsEnabled = enabled
                                        try? modelContext.save()
                                        if enabled {
                                            Task {
                                                await PodcastLibraryService.downloadPendingAutomaticEpisodes(
                                                    for: subscription,
                                                    in: modelContext
                                                )
                                            }
                                        }
                                    }
                                ),
                                symbol: "arrow.down.circle",
                                title: "Automatisk nedladdning",
                                subtitle: subscription.usesGlobalAutomaticDownloads ? "Ärvd från global standard" : "Egen inställning för den här podden"
                            )
                            .disabled(subscription.usesGlobalAutomaticDownloads)
                            .opacity(subscription.usesGlobalAutomaticDownloads ? 0.55 : 1)
                            Divider().overlay(PoddyTheme.separator)
                            Toggle(isOn: $subscription.usesGlobalDeleteAfterListening) {
                                settingsLabel(
                                    symbol: "slider.horizontal.3",
                                    title: "Följ global standard",
                                    subtitle: subscription.usesGlobalDeleteAfterListening ? "Ändras från huvudinställningarna" : "Eget undantag för den här podden"
                                )
                            }
                            .tint(PoddyTheme.accent)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 14)
                            Divider().overlay(PoddyTheme.separator)
                            preferenceToggle(
                                $subscription.deleteAfterListening,
                                symbol: "trash",
                                title: "Radera efter lyssning",
                                subtitle: subscription.usesGlobalDeleteAfterListening ? "Ärvd från global standard" : "Ta bort automatisk nedladdning när avsnittet är klart"
                            )
                            .disabled(subscription.usesGlobalDeleteAfterListening)
                            .opacity(subscription.usesGlobalDeleteAfterListening ? 0.55 : 1)
                            Divider().overlay(PoddyTheme.separator)
                            Toggle(isOn: $subscription.usesGlobalEpisodeLimit) {
                                settingsLabel(
                                    symbol: "slider.horizontal.3",
                                    title: "Följ global standard",
                                    subtitle: subscription.usesGlobalEpisodeLimit ? "Ändras från huvudinställningarna" : "Egen avsnittsgräns för den här podden"
                                )
                            }
                            .tint(PoddyTheme.accent)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 14)
                            Divider().overlay(PoddyTheme.separator)
                            HStack {
                                settingsLabel(symbol: "number", title: "Avsnittsgräns", subtitle: "0 betyder obegränsat")
                                Spacer()
                                Picker("Avsnittsgräns", selection: $subscription.episodeLimit) {
                                    Text("Obegränsat").tag(0)
                                    ForEach([5, 10, 20, 50], id: \.self) { count in Text("\(count)").tag(count) }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .tint(PoddyTheme.accent)
                                .disabled(subscription.usesGlobalEpisodeLimit)
                            }
                            .padding(15)
                            .opacity(subscription.usesGlobalEpisodeLimit ? 0.55 : 1)
                        }
                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 0.8))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        settingsHeading("UPPSPELNING")
                        VStack(spacing: 0) {
                            Toggle(isOn: $subscription.usesGlobalPlaybackSkips) {
                                settingsLabel(
                                    symbol: "slider.horizontal.3",
                                    title: "Följ global standard",
                                    subtitle: subscription.usesGlobalPlaybackSkips ? "Ändras från huvudinställningarna" : "Egna intro- och outrovärden"
                                )
                            }
                            .tint(PoddyTheme.accent)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 14)

                            Divider().overlay(PoddyTheme.separator)
                            secondsPicker(title: "Hoppa över intro", value: $subscription.introSkipSeconds)
                                .disabled(subscription.usesGlobalPlaybackSkips)
                                .opacity(subscription.usesGlobalPlaybackSkips ? 0.55 : 1)
                            Divider().overlay(PoddyTheme.separator)
                            secondsPicker(title: "Hoppa över outro", value: $subscription.outroSkipSeconds)
                                .disabled(subscription.usesGlobalPlaybackSkips)
                                .opacity(subscription.usesGlobalPlaybackSkips ? 0.55 : 1)
                        }
                        .padding(.horizontal, 15)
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
        .alert("Notiser är avstängda", isPresented: $showingNotificationSettingsAlert) {
            Button("Öppna Inställningar") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Poddy behöver tillstånd från iOS för att kunna visa notiser om nya avsnitt. Aktivera notiser under Inställningar för Poddy.")
        }
    }

    private func setNotificationsEnabled(_ enabled: Bool) async {
        guard enabled else {
            subscription.notificationsEnabled = false
            try? modelContext.save()
            return
        }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let granted: Bool

        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            granted = true
        case .notDetermined:
            granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        case .denied:
            granted = false
        @unknown default:
            granted = false
        }

        subscription.notificationsEnabled = granted
        try? modelContext.save()
        if !granted {
            showingNotificationSettingsAlert = true
        }
    }

    private func preferenceToggle(_ binding: Binding<Bool>, symbol: String, title: String, subtitle: String) -> some View {
        Toggle(isOn: binding) {
            settingsLabel(symbol: symbol, title: title, subtitle: subtitle)
        }
        .tint(PoddyTheme.accent)
        .padding(.horizontal, 15)
        .padding(.vertical, 16)
    }

    private func secondsPicker(title: String, value: Binding<Double>) -> some View {
        HStack {
            settingsLabel(symbol: "timer", title: title, subtitle: "Sekunder")
            Spacer()
            Picker(title, selection: value) {
                ForEach([0.0, 5.0, 10.0, 15.0, 20.0, 30.0, 45.0, 60.0], id: \.self) { seconds in
                    Text("\(Int(seconds)) s").tag(seconds)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(PoddyTheme.accent)
        }
        .padding(.vertical, 12)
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
