import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit
import UserNotifications

struct OPMLDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.xml, UTType(filenameExtension: "opml") ?? .xml] }
    static var writableContentTypes: [UTType] { [.xml, UTType(filenameExtension: "opml") ?? .xml] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw OPMLTransferError.invalidDocument
        }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct GlobalSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Query(sort: \PodcastSubscription.addedAt, order: .forward)
    private var subscriptions: [PodcastSubscription]

    @AppStorage(PoddyLanguage.preferenceKey) private var languagePreference = PoddyLanguage.system
    @AppStorage("poddy.skipBackwardSeconds") private var skipBackwardSeconds = 15
    @AppStorage("poddy.skipForwardSeconds") private var skipForwardSeconds = 30
    @AppStorage("poddy.playbackRate") private var playbackRate: Double = 1.0
    @AppStorage("poddy.voiceBoostEnabled") private var voiceBoostEnabled = false
    @AppStorage("poddy.defaultIntroSkipSeconds") private var defaultIntroSkipSeconds = 0.0
    @AppStorage("poddy.defaultOutroSkipSeconds") private var defaultOutroSkipSeconds = 0.0
    @AppStorage("poddy.downloadsOverCellular") private var downloadsOverCellular = false
    @AppStorage("poddy.defaultAutomaticDownloadsEnabled") private var defaultAutomaticDownloadsEnabled = false
    @AppStorage("poddy.defaultNotificationsEnabled") private var defaultNotificationsEnabled = false
    @AppStorage("poddy.defaultDeleteAfterListening") private var defaultDeleteAfterListening = false
    @AppStorage("poddy.defaultEpisodeLimit") private var defaultEpisodeLimit = 0

    @State private var showingImporter = false
    @State private var showingExporter = false
    @State private var exportDocument = OPMLDocument(data: Data())
    @State private var isImporting = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var importProgress = ""
    @State private var showingNotificationSettingsAlert = false
    @State private var notificationPermissionSummary = "Kontrollerar iOS-tillstånd…"

    private var defaultNotificationsBinding: Binding<Bool> {
        Binding(
            get: { defaultNotificationsEnabled },
            set: { enabled in Task { await setDefaultNotificationsEnabled(enabled) } }
        )
    }

    private var opmlType: UTType { UTType(filenameExtension: "opml") ?? .xml }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    PoddyMascotView(pose: .settings, size: 68)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("PODDY")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.3)
                            .foregroundStyle(PoddyTheme.accent)
                        Text("Inställningar")
                            .font(PoddyTheme.titleFont(30))
                            .foregroundStyle(PoddyTheme.ink)
                        Text("Anpassa Poddy efter hur du lyssnar.")
                            .font(.system(size: 14))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)

                VStack(alignment: .leading, spacing: 13) {
                    Text("SPRÅK")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    HStack(spacing: 13) {
                        Image(systemName: "globe")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(PoddyTheme.accent)
                            .frame(width: 42, height: 42)
                            .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Appens språk")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(PoddyTheme.ink)
                            Text("Välj språk eller följ iPhones inställning")
                                .font(.system(size: 11))
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        Spacer(minLength: 4)
                        Picker("Appens språk", selection: $languagePreference) {
                            Text("Följ iPhone").tag(PoddyLanguage.system)
                            Text("Svenska").tag(PoddyLanguage.swedish)
                            Text("English").tag(PoddyLanguage.english)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .tint(PoddyTheme.accent)
                    }
                    .padding(15)
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))
                }

                VStack(alignment: .leading, spacing: 13) {
                    Text("BIBLIOTEK")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)

                    VStack(spacing: 0) {
                        Button {
                            showingImporter = true
                        } label: {
                            settingsRow(
                                symbol: "square.and.arrow.down",
                                title: "Importera prenumerationer",
                                subtitle: "Flytta in poddar från en annan app"
                            )
                        }
                        .disabled(isImporting)

                        Rectangle().fill(PoddyTheme.separator).frame(height: 1)
                            .padding(.leading, 58)

                        Button {
                            prepareExport()
                        } label: {
                            settingsRow(
                                symbol: "square.and.arrow.up",
                                title: "Exportera prenumerationer",
                                subtitle: "Spara biblioteket som en OPML-fil"
                            )
                        }
                        .disabled(subscriptions.isEmpty || isImporting)
                    }
                    .padding(.horizontal, 15)
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))

                    HStack {
                        Text("\(subscriptions.count) prenumerationer i ditt bibliotek")
                        Spacer()
                        if isImporting { ProgressView().tint(PoddyTheme.accent) }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PoddyTheme.secondaryInk)
                    .padding(.horizontal, 3)

                    if let statusMessage {
                        HStack(alignment: .top, spacing: 9) {
                            if isImporting {
                                ProgressView().tint(PoddyTheme.accent)
                            } else {
                                Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                    .foregroundStyle(statusIsError ? .red : PoddyTheme.turquoise)
                            }
                            Text(statusMessage)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(statusIsError ? .red : PoddyTheme.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PoddyTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }

                VStack(alignment: .leading, spacing: 13) {
                    Text("FELSÖKNING")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    NavigationLink {
                        PersistenceDiagnosticsView()
                    } label: {
                        settingsRow(
                            symbol: "externaldrive",
                            title: "Lagringsdiagnostik",
                            subtitle: "Kontrollera databasens plats och innehåll"
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 15)
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))
                }

                VStack(alignment: .leading, spacing: 13) {
                    Text("SÄKERHET")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    NavigationLink {
                        BackupManagementView()
                    } label: {
                        settingsRow(
                            symbol: "clock.arrow.circlepath",
                            title: "Säkerhetskopior",
                            subtitle: "Skapa, kontrollera och återställ biblioteket"
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 15)
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))
                }

                VStack(alignment: .leading, spacing: 13) {
                    Text("UPPSPELNING")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    VStack(spacing: 0) {
                        HStack(spacing: 13) {
                            Image(systemName: "gobackward")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(PoddyTheme.accent)
                                .frame(width: 42, height: 42)
                                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Hoppa bakåt")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("Sekunder per tryck i spelaren")
                                    .font(.system(size: 11))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            Spacer(minLength: 4)
                            Picker("Hoppa bakåt", selection: $skipBackwardSeconds) {
                                ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { value in
                                    Text("\(value) sek").tag(value)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .tint(PoddyTheme.accent)
                        }
                        .padding(15)
                        Rectangle().fill(PoddyTheme.separator).frame(height: 1).padding(.leading, 70)
                        HStack(spacing: 13) {
                            Image(systemName: "goforward")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(PoddyTheme.accent)
                                .frame(width: 42, height: 42)
                                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Hoppa framåt")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("Sekunder per tryck i spelaren")
                                    .font(.system(size: 11))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            Spacer(minLength: 4)
                            Picker("Hoppa framåt", selection: $skipForwardSeconds) {
                                ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { value in
                                    Text("\(value) sek").tag(value)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .tint(PoddyTheme.accent)
                        }
                        .padding(15)
                    }
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))
                }

                VStack(alignment: .leading, spacing: 13) {
                    Text("NEDLADDNINGAR")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)

                    VStack(spacing: 0) {
                        Toggle(isOn: $downloadsOverCellular) {
                            HStack(spacing: 13) {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .frame(width: 42, height: 42)
                                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Tillåt mobildata")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text("Annars hämtas avsnitt endast via Wi-Fi")
                                        .font(.system(size: 11))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                        }
                        .tint(PoddyTheme.accent)
                        .padding(15)
                    }
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))

                    VStack(spacing: 0) {
                        Toggle(isOn: $defaultAutomaticDownloadsEnabled) {
                            HStack(spacing: 13) {
                                Image(systemName: "arrow.down.circle")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .frame(width: 42, height: 42)
                                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Automatisk nedladdning")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text("Gäller poddar som följer den globala inställningen")
                                        .font(.system(size: 11))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                        }
                        .tint(PoddyTheme.accent)
                        .padding(15)

                        Rectangle().fill(PoddyTheme.separator).frame(height: 1).padding(.leading, 70)

                        Toggle(isOn: $defaultDeleteAfterListening) {
                            HStack(spacing: 13) {
                                Image(systemName: "trash")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .frame(width: 42, height: 42)
                                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Radera efter lyssning")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text("Global standard för poddar som följer gemensamma val")
                                        .font(.system(size: 11))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                        }
                        .tint(PoddyTheme.accent)
                        .padding(15)

                        Rectangle().fill(PoddyTheme.separator).frame(height: 1).padding(.leading, 70)

                        HStack(spacing: 13) {
                            Image(systemName: "number")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(PoddyTheme.accent)
                                .frame(width: 42, height: 42)
                                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Avsnittsgräns")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("Max antal automatiska nedladdningar per podd")
                                    .font(.system(size: 11))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            Spacer(minLength: 4)
                            Picker("Avsnittsgräns", selection: $defaultEpisodeLimit) {
                                Text("Obegränsat").tag(0)
                                ForEach([5, 10, 20, 50], id: \.self) { count in Text("\(count)").tag(count) }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .tint(PoddyTheme.accent)
                        }
                        .padding(15)

                        Rectangle().fill(PoddyTheme.separator).frame(height: 1).padding(.leading, 70)

                        Toggle(isOn: defaultNotificationsBinding) {
                            HStack(spacing: 13) {
                                Image(systemName: "bell")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .frame(width: 42, height: 42)
                                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Avsnittsnotiser")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text("Standard för nya prenumerationer och poddar som följer gemensamma val")
                                        .font(.system(size: 11))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                        }
                        .tint(PoddyTheme.accent)
                        .padding(15)

                        Text(notificationPermissionSummary)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(PoddyTheme.secondaryInk)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 70)
                            .padding(.bottom, 13)
                    }
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))
                }

                VStack(alignment: .leading, spacing: 13) {
                    Text("UPPSPELNING")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)

                    VStack(spacing: 0) {
                        HStack(spacing: 13) {
                            Image(systemName: "speedometer")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(PoddyTheme.accent)
                                .frame(width: 42, height: 42)
                                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Standardhastighet")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Text("Används när ett nytt avsnitt startar")
                                    .font(.system(size: 11))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                            Spacer(minLength: 4)
                            Picker("Hastighet", selection: $playbackRate) {
                                ForEach([0.5, 0.8, 1.0, 1.2, 1.5, 1.8, 2.0, 2.5, 3.0], id: \.self) { rate in
                                    Text("\(rate.formatted(.number.precision(.fractionLength(0...2))) )×").tag(rate)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .tint(PoddyTheme.accent)
                        }
                        .padding(15)

                        Rectangle().fill(PoddyTheme.separator).frame(height: 1)
                            .padding(.leading, 70)

                        Toggle(isOn: $voiceBoostEnabled) {
                            HStack(spacing: 13) {
                                Image(systemName: "waveform")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .frame(width: 42, height: 42)
                                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Voice Boost som standard")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text("Jämnar ut tal och ljudnivå")
                                        .font(.system(size: 11))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                        }
                        .tint(PoddyTheme.accent)
                        .padding(15)

                        Rectangle().fill(PoddyTheme.separator).frame(height: 1)
                            .padding(.leading, 70)

                        defaultSkipPicker(
                            title: "Hoppa över intro som standard",
                            subtitle: "Används när podden saknar egen inställning",
                            value: $defaultIntroSkipSeconds
                        )
                        .padding(.horizontal, 15)
                        .padding(.vertical, 11)

                        Rectangle().fill(PoddyTheme.separator).frame(height: 1)
                            .padding(.leading, 70)

                        defaultSkipPicker(
                            title: "Hoppa över outro som standard",
                            subtitle: "Används när podden saknar egen inställning",
                            value: $defaultOutroSkipSeconds
                        )
                        .padding(.horizontal, 15)
                        .padding(.vertical, 11)
                    }
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))
                }

            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 30)
        }
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .tint(PoddyTheme.accent)
        .navigationTitle("Inställningar")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshNotificationPermissionSummary() }
        .sheet(isPresented: $showingImporter) {
            OPMLDocumentPicker { result in
                showingImporter = false
                if let result { handleImport(result) }
            }
            .ignoresSafeArea()
        }
        .alert("Notiser är avstängda", isPresented: $showingNotificationSettingsAlert) {
            Button("Öppna Inställningar") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Poddy behöver tillstånd från iOS för att visa notiser om nya avsnitt. Aktivera notiser under Inställningar för Poddy.")
        }
        .fileExporter(
            isPresented: $showingExporter,
            document: exportDocument,
            contentType: opmlType,
            defaultFilename: "Poddy-prenumerationer",
            onCompletion: handleExport
        )
    }

    private func defaultSkipPicker(title: String, subtitle: String, value: Binding<Double>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "forward.end")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PoddyTheme.accent)
                .frame(width: 42, height: 42)
                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(title))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PoddyTheme.ink)
                Text(LocalizedStringKey(subtitle))
                    .font(.system(size: 10))
                    .foregroundStyle(PoddyTheme.secondaryInk)
            }
            Spacer(minLength: 4)
            Picker(title, selection: value) {
                ForEach([0.0, 5.0, 10.0, 15.0, 20.0, 30.0, 45.0, 60.0], id: \.self) { seconds in
                    Text("\(Int(seconds)) s").tag(seconds)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(PoddyTheme.accent)
        }
    }

    private func settingsRow(symbol: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(PoddyTheme.accent)
                .frame(width: 42, height: 42)
                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(title))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(PoddyTheme.ink)
                Text(LocalizedStringKey(subtitle))
                    .font(.system(size: 11))
                    .foregroundStyle(PoddyTheme.secondaryInk)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PoddyTheme.secondaryInk.opacity(0.7))
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private func prepareExport() {
        do {
            exportDocument = OPMLDocument(data: try OPMLExporter.data(from: subscriptions))
            statusMessage = nil
            showingExporter = true
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else {
                showStatus("Ingen fil valdes.", isError: true)
                return
            }
            // Keep the security-scoped URL alive for the complete read/import operation.
            let hasAccess = url.startAccessingSecurityScopedResource()
            isImporting = true
            showStatus("Filen valdes. Läser innehållet…", isError: false)
            Task { @MainActor in
                defer {
                    if hasAccess { url.stopAccessingSecurityScopedResource() }
                    isImporting = false
                }
                do {
                    let data = try Self.readImportedFile(at: url)
                    let feeds = try OPMLParser.parse(data: data)
                    var imported = 0
                    var failures: [String] = []
                    var parsedFeeds = Array<ParsedPodcastFeed?>(repeating: nil, count: feeds.count)
                    var completedFeedCount = 0
                    importProgress = "Kontrollerar podcastflöden 0 av \(feeds.count)…"
                    showStatus(importProgress, isError: false)

                    // Download and parse a small bounded number of feeds at once.
                    // SwiftData writes remain sequential on this view context.
                    await withTaskGroup(of: (Int, ParsedPodcastFeed?, String?).self) { group in
                        var nextIndex = 0
                        let initialCount = min(3, feeds.count)
                        for _ in 0..<initialCount {
                            let index = nextIndex
                            nextIndex += 1
                            let feed = feeds[index]
                            group.addTask {
                                let result = await Self.previewImportedFeedWithRetry(feed)
                                return (index, result.feed, result.error)
                            }
                        }

                        while let (index, parsed, errorMessage) = await group.next() {
                            parsedFeeds[index] = parsed
                            completedFeedCount += 1
                            let successfulCount = parsedFeeds.compactMap { $0 }.count
                            importProgress = "Kontrollerar podcastflöden \(completedFeedCount) av \(feeds.count)… \(successfulCount) klara"
                            showStatus(importProgress, isError: false)
                            if let errorMessage {
                                failures.append("\(feeds[index].title): \(errorMessage)")
                            }
                            if nextIndex < feeds.count {
                                let next = nextIndex
                                nextIndex += 1
                                let feed = feeds[next]
                                group.addTask {
                                    let result = await Self.previewImportedFeedWithRetry(feed)
                                    return (next, result.feed, result.error)
                                }
                            }
                        }
                    }

                    // Do not commit a partial import if the parent operation was cancelled.
                    try Task.checkCancellation()

                    // Use a dedicated context so a failed batch rollback cannot discard
                    // unrelated pending edits in the settings or playback context.
                    let importContext = ModelContext(modelContext.container)
                    // Commit the prepared feeds together with one durable save.
                    let readyFeeds = parsedFeeds.compactMap { $0 }
                    if !readyFeeds.isEmpty {
                        importProgress = "Sparar \(readyFeeds.count) poddar i biblioteket…"
                        showStatus(importProgress, isError: false)
                        do {
                            try await PodcastLibraryService.saveBatch(readyFeeds, in: importContext)
                            imported = readyFeeds.count
                        } catch {
                            failures.append("Importen kunde inte sparas: \(error.localizedDescription)")
                        }
                    }
                    if failures.isEmpty {
                        showStatus("Klart! \(imported) prenumerationer importerades.", isError: false)
                    } else {
                        showStatus("\(imported) importerades. Misslyckades: \(failures.joined(separator: ", ")).", isError: true)
                    }
                } catch {
                    showStatus("Importen misslyckades: \(error.localizedDescription)", isError: true)
                }
            }
        case .failure(let error):
            showStatus(error.localizedDescription, isError: true)
        }
    }

    /// Retry a failed feed preview once for transient publisher/network errors.
    /// Cancellation is never retried, and failures remain isolated to that feed.
    private static func previewImportedFeedWithRetry(
        _ feed: OPMLSubscription
    ) async -> (feed: ParsedPodcastFeed?, error: String?) {
        for attempt in 0..<2 {
            do {
                try Task.checkCancellation()
                let parsed = try await PodcastLibraryService.preview(
                    from: feed.feedURL.absoluteString
                )
                try Task.checkCancellation()
                return (parsed, nil)
            } catch is CancellationError {
                return (nil, "Importen avbröts.")
            } catch {
                guard attempt == 0, isRetryableImportError(error) else {
                    return (nil, error.localizedDescription)
                }
                do {
                    try await Task.sleep(nanoseconds: 600_000_000)
                } catch {
                    return (nil, "Importen avbröts.")
                }
            }
        }
        return (nil, "Podcastflödet kunde inte hämtas.")
    }

    private static func isRetryableImportError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut,
             .badServerResponse,
             .cannotFindHost,
             .cannotConnectToHost,
             .networkConnectionLost,
             .notConnectedToInternet,
             .dnsLookupFailed,
             .dataNotAllowed,
             .internationalRoamingOff,
             .resourceUnavailable:
            return true
        default:
            return false
        }
    }

    private static func readImportedFile(at url: URL) throws -> Data {
        var coordinationError: NSError?
        var readError: Error?
        var fileData: Data?

        NSFileCoordinator().coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                fileData = try Data(contentsOf: coordinatedURL)
            } catch {
                readError = error
            }
        }

        if let fileData { return fileData }
        // Some Files providers expose a readable security-scoped URL but fail coordinated reads.
        // Retry directly while the caller still holds the security scope.
        if let directData = try? Data(contentsOf: url), !directData.isEmpty { return directData }
        if let coordinationError { throw coordinationError }
        if let readError { throw readError }
        throw OPMLTransferError.invalidDocument
    }

    private func handleExport(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            showStatus("OPML-filen har exporterats.", isError: false)
        case .failure(let error):
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func refreshNotificationPermissionSummary() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized:
            if settings.alertSetting == .enabled && settings.soundSetting == .enabled {
                notificationPermissionSummary = "iOS tillåter notiser med banner och ljud."
            } else if settings.alertSetting == .enabled {
                notificationPermissionSummary = "Banners är tillåtna, men ljud är avstängt i iOS."
            } else {
                notificationPermissionSummary = "Notiser är tillåtna, men visning är begränsad i iOS."
            }
        case .provisional:
            notificationPermissionSummary = "Tillfälliga notiser är aktiverade. De kan levereras tyst i Notiscenter."
        case .ephemeral:
            notificationPermissionSummary = "Tillfälligt notistillstånd är aktivt."
        case .denied:
            notificationPermissionSummary = "Notiser är blockerade i iOS. Aktivera dem under Inställningar."
        case .notDetermined:
            notificationPermissionSummary = "Notistillstånd har inte begärts ännu."
        @unknown default:
            notificationPermissionSummary = "Kunde inte läsa iOS-inställningen för notiser."
        }
    }

    private func setDefaultNotificationsEnabled(_ enabled: Bool) async {
        guard enabled else {
            defaultNotificationsEnabled = false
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

        defaultNotificationsEnabled = granted
        if !granted { showingNotificationSettingsAlert = true }
    }

    private func showStatus(_ message: String, isError: Bool) {
        statusMessage = message
        statusIsError = isError
    }
}

/// Uses the system document picker in copy mode so the selected file is handed
/// to the app as a local copy rather than a provider security-scoped URL.
private struct OPMLDocumentPicker: UIViewControllerRepresentable {
    let onCompletion: (Result<[URL], Error>?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCompletion: onCompletion) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // OPML exporters do not all assign the same type identifier.
        // Accept data files and validate their XML/OPML contents in-app.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onCompletion: (Result<[URL], Error>?) -> Void
        init(onCompletion: @escaping (Result<[URL], Error>?) -> Void) { self.onCompletion = onCompletion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onCompletion(.success(urls))
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onCompletion(nil) }
    }
}
