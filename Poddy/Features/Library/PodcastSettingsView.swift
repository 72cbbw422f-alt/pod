import SwiftUI
import SwiftData
import UserNotifications
import UIKit

struct PodcastSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @State private var showingNotificationSettingsAlert = false
    @State private var persistenceError: String?
    @AppStorage("poddy.defaultNotificationsEnabled") private var defaultNotificationsEnabled = false
    @AppStorage("poddy.defaultAutomaticDownloadsEnabled") private var defaultAutomaticDownloadsEnabled = false
    @AppStorage("poddy.defaultIntroSkipSeconds") private var defaultIntroSkipSeconds = 0.0
    @AppStorage("poddy.defaultOutroSkipSeconds") private var defaultOutroSkipSeconds = 0.0
    @AppStorage("poddy.defaultDeleteAfterListening") private var defaultDeleteAfterListening = false
    @AppStorage("poddy.defaultEpisodeLimit") private var defaultEpisodeLimit = 0
    @AppStorage("poddy.playbackRate") private var defaultPlaybackRate = 1.0
    @AppStorage("poddy.voiceBoostEnabled") private var defaultVoiceBoostEnabled = false
    @Bindable var subscription: PodcastSubscription

    private var playbackRateBinding: Binding<Double> {
        Binding(get: { subscription.effectivePlaybackRate(globalDefault: defaultPlaybackRate) }, set: { subscription.usesGlobalPlaybackRate = false; subscription.podcastPlaybackRate = $0; saveChanges() })
    }

    private var voiceBoostBinding: Binding<Bool> {
        Binding(get: { subscription.effectiveVoiceBoostEnabled(globalDefault: defaultVoiceBoostEnabled) }, set: { subscription.usesGlobalVoiceBoost = false; subscription.podcastVoiceBoostEnabled = $0; saveChanges() })
    }

    private var notificationsBinding: Binding<Bool> {
        Binding(
            get: { subscription.effectiveNotificationsEnabled(globalDefault: defaultNotificationsEnabled) },
            set: { enabled in
                Task { await setNotificationsEnabled(enabled) }
            }
        )
    }

    private var introSkipBinding: Binding<Double> {
        Binding(
            get: { subscription.effectiveIntroSkipSeconds(globalDefault: defaultIntroSkipSeconds) },
            set: { value in
                subscription.usesGlobalIntroSkip = false
                subscription.introSkipSeconds = value
                saveChanges()
            }
        )
    }

    private var outroSkipBinding: Binding<Double> {
        Binding(
            get: { subscription.effectiveOutroSkipSeconds(globalDefault: defaultOutroSkipSeconds) },
            set: { value in
                subscription.usesGlobalOutroSkip = false
                subscription.outroSkipSeconds = value
                saveChanges()
            }
        )
    }

    private var deleteAfterListeningBinding: Binding<Bool> {
        Binding(
            get: { subscription.effectiveDeleteAfterListening(globalDefault: defaultDeleteAfterListening) },
            set: { value in
                subscription.usesGlobalDeleteAfterListening = false
                subscription.deleteAfterListening = value
                saveChanges()
            }
        )
    }

    private var episodeLimitBinding: Binding<Int> {
        Binding(
            get: { subscription.effectiveEpisodeLimit(globalDefault: defaultEpisodeLimit) },
            set: { value in
                subscription.usesGlobalEpisodeLimit = false
                subscription.episodeLimit = max(0, value)
                saveChanges()
            }
        )
    }

    private var automaticDownloadsBinding: Binding<Bool> {
        Binding(
            get: { subscription.effectiveAutomaticDownloadsEnabled(globalDefault: defaultAutomaticDownloadsEnabled) },
            set: { enabled in
                subscription.usesGlobalAutomaticDownloads = false
                subscription.automaticDownloadsEnabled = enabled
                saveChanges()
            }
        )
    }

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
                            VStack(alignment: .leading, spacing: 2) {
                                preferenceToggle(
                                    notificationsBinding,
                                    symbol: "bell",
                                    title: "Avsnittsnotiser",
                                    subtitle: subscription.usesGlobalNotifications ? "Följer gemensam standard" : "Egen inställning för denna podd"
                                )
                                if !subscription.usesGlobalNotifications {
                                    Button("Återställ till gemensam standard") {
                                        subscription.usesGlobalNotifications = true
                                        saveChanges()
                                    }
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .padding(.leading, 52)
                                    .padding(.bottom, 10)
                                }
                            }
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
                            VStack(alignment: .leading, spacing: 2) {
                                preferenceToggle(automaticDownloadsBinding, symbol: "arrow.down.circle", title: "Automatisk nedladdning", subtitle: subscription.usesGlobalAutomaticDownloads ? "Följer gemensam standard" : "Egen inställning för denna podd")
                                if !subscription.usesGlobalAutomaticDownloads {
                                    Button("Återställ till gemensam standard") {
                                        subscription.usesGlobalAutomaticDownloads = true
                                        saveChanges()
                                    }
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .padding(.leading, 52)
                                    .padding(.bottom, 10)
                                }
                            }
                            Divider().overlay(PoddyTheme.separator)
                            VStack(alignment: .leading, spacing: 2) {
                                preferenceToggle(deleteAfterListeningBinding, symbol: "trash", title: "Radera efter lyssning", subtitle: subscription.usesGlobalDeleteAfterListening ? "Följer gemensam standard" : "Egen inställning för denna podd")
                                inheritanceButton(isGlobal: subscription.usesGlobalDeleteAfterListening) {
                                    subscription.usesGlobalDeleteAfterListening = true
                                    saveChanges()
                                }
                            }
                            Divider().overlay(PoddyTheme.separator)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    settingsLabel(symbol: "number", title: "Avsnittsgräns", subtitle: subscription.usesGlobalEpisodeLimit ? "Följer gemensam standard" : "Egen inställning för denna podd")
                                    Spacer()
                                    TextField("0", value: episodeLimitBinding, format: .number)
                                        .keyboardType(.numberPad)
                                        .multilineTextAlignment(.trailing)
                                        .frame(width: 76)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(PoddyTheme.separator, lineWidth: 0.8))
                                    Text("0 = obegränsat")
                                        .font(.system(size: 10))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                                .padding(.vertical, 12)
                                inheritanceButton(isGlobal: subscription.usesGlobalEpisodeLimit) {
                                    subscription.usesGlobalEpisodeLimit = true
                                    saveChanges()
                                }
                            }
                        }
                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(PoddyTheme.separator, lineWidth: 0.8))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        settingsHeading("UPPSPELNING")
                        VStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .center, spacing: 10) {
                                    settingsLabel(symbol: "speedometer", title: "Uppspelningshastighet", subtitle: subscription.usesGlobalPlaybackRate ? "Följer global standard" : "Egen inställning för denna podd")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .layoutPriority(1)
                                    Picker("Uppspelningshastighet", selection: playbackRateBinding) {
                                        ForEach([0.5, 0.8, 1.0, 1.2, 1.5, 1.8, 2.0, 2.5, 3.0], id: \.self) { rate in
                                            Text("\(rate.formatted(.number.precision(.fractionLength(0...2))) )×").tag(rate)
                                        }
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.menu)
                                    .fixedSize()
                                    .tint(PoddyTheme.accent)
                                }
                                .padding(.vertical, 12)
                                inheritanceButton(isGlobal: subscription.usesGlobalPlaybackRate) { subscription.usesGlobalPlaybackRate = true; saveChanges() }
                            }
                            Divider().overlay(PoddyTheme.separator)
                            VStack(alignment: .leading, spacing: 2) {
                                preferenceToggle(voiceBoostBinding, symbol: "waveform", title: "Voice Boost", subtitle: subscription.usesGlobalVoiceBoost ? "Följer global standard" : "Egen inställning för denna podd")
                                inheritanceButton(isGlobal: subscription.usesGlobalVoiceBoost) { subscription.usesGlobalVoiceBoost = true; saveChanges() }
                            }
                            Divider().overlay(PoddyTheme.separator)
                            VStack(alignment: .leading, spacing: 2) {
                                secondsPicker(title: "Hoppa över intro", value: introSkipBinding)
                                if !subscription.usesGlobalIntroSkip {
                                    Button("Återställ till gemensam standard") {
                                        subscription.usesGlobalIntroSkip = true
                                        saveChanges()
                                    }
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .padding(.leading, 52)
                                    .padding(.bottom, 10)
                                }
                            }
                            Divider().overlay(PoddyTheme.separator)
                            VStack(alignment: .leading, spacing: 2) {
                                secondsPicker(title: "Hoppa över outro", value: outroSkipBinding)
                                if !subscription.usesGlobalOutroSkip {
                                    Button("Återställ till gemensam standard") {
                                        subscription.usesGlobalOutroSkip = true
                                        saveChanges()
                                    }
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .padding(.leading, 52)
                                    .padding(.bottom, 10)
                                }
                            }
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
                        saveChanges()
                        dismiss()
                    }
                }
            }
        }
        .tint(PoddyTheme.accent)
        .alert("Ändringen kunde inte sparas", isPresented: Binding(
            get: { persistenceError != nil },
            set: { if !$0 { persistenceError = nil } }
        )) {
            Button("OK", role: .cancel) { persistenceError = nil }
        } message: {
            Text(persistenceError ?? "Försök igen.")
        }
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

    @ViewBuilder
    private func inheritanceButton(isGlobal: Bool, action: @escaping () -> Void) -> some View {
        if !isGlobal {
            Button("Använd global inställning") { action() }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PoddyTheme.accent)
                .padding(.leading, 52)
                .padding(.bottom, 10)
        }
    }

    @discardableResult
    private func saveChanges() -> Bool {
        do {
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback()
            persistenceError = error.localizedDescription
            return false
        }
    }

    private func setNotificationsEnabled(_ enabled: Bool) async {
        guard enabled else {
            subscription.notificationsEnabled = false
            subscription.usesGlobalNotifications = false
            saveChanges()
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

        guard granted else {
            // Keep the previous value and global-inheritance setting when iOS
            // denies permission; a failed enable attempt must not change policy.
            showingNotificationSettingsAlert = true
            return
        }

        subscription.notificationsEnabled = true
        subscription.usesGlobalNotifications = false
        saveChanges()
    }

    private func preferenceToggle(_ binding: Binding<Bool>, symbol: String, title: String, subtitle: String) -> some View {
        Toggle(isOn: binding) {
            settingsLabel(symbol: symbol, title: title, subtitle: subtitle)
        }
        .tint(PoddyTheme.accent)
        .padding(.vertical, 12)
    }

    private func secondsPicker(title: String, value: Binding<Double>) -> some View {
        HStack(alignment: .center, spacing: 10) {
            settingsLabel(symbol: "timer", title: title, subtitle: "Sekunder")
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            Picker(title, selection: value) {
                ForEach([0.0, 5.0, 10.0, 15.0, 20.0, 30.0, 45.0, 60.0], id: \.self) { seconds in
                    Text("\(Int(seconds)) s").tag(seconds)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .tint(PoddyTheme.accent)
        }
        .padding(.vertical, 12)
    }

    private func settingsHeading(_ title: String) -> some View {
        Text(LocalizedStringKey(title))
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
                Text(LocalizedStringKey(title))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(PoddyTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(LocalizedStringKey(subtitle))
                    .font(.system(size: 11))
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
