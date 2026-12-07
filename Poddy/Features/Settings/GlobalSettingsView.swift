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
    let onPlay: (Episode) -> Void
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PodcastSubscription.addedAt, order: .forward)
    private var subscriptions: [PodcastSubscription]

    @AppStorage("poddy.playbackRate") private var playbackRate: Double = 1.0
    @AppStorage("poddy.voiceBoostEnabled") private var voiceBoostEnabled = false
    @AppStorage("poddy.defaultIntroSkipSeconds") private var defaultIntroSkipSeconds = 0.0
    @AppStorage("poddy.defaultOutroSkipSeconds") private var defaultOutroSkipSeconds = 0.0
    @AppStorage("poddy.downloadsOverCellular") private var downloadsOverCellular = false
    @AppStorage("poddy.defaultAutomaticDownloadsEnabled") private var defaultAutomaticDownloadsEnabled = true
    @AppStorage("poddy.defaultNotificationsEnabled") private var defaultNotificationsEnabled = false
    @AppStorage("poddy.defaultEpisodeLimit") private var defaultEpisodeLimit = 0
    @AppStorage("poddy.defaultDeleteAfterListening") private var defaultDeleteAfterListening = false

    @State private var showingImporter = false
    @State private var showingNotificationPermissionAlert = false
    @State private var showingExporter = false
    @State private var exportDocument = OPMLDocument(data: Data())
    @State private var isImporting = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var importProgress = ""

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
                    Text("LAGRING")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)

                    NavigationLink {
                        DownloadsView(onPlay: onPlay)
                    } label: {
                        settingsRow(
                            symbol: "externaldrive",
                            title: "Hantera nedladdningar",
                            subtitle: "Visa lagrat utrymme och rensa ljudfiler"
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 7)
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))
                }

                VStack(alignment: .leading, spacing: 13) {
                    Text("NEDLADDNINGAR OCH NOTISER")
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
                                    Text(downloadsOverCellular ? "Nedladdningar får använda mobildata" : "Nedladdningar sker endast via Wi-Fi")
                                        .font(.system(size: 11))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                        }
                        .tint(PoddyTheme.accent)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 16)

                        Toggle(isOn: Binding(
                            get: { defaultNotificationsEnabled },
                            set: { enabled in
                                guard enabled else {
                                    defaultNotificationsEnabled = false
                                    return
                                }
                                Task { await enableDefaultNotifications() }
                            }
                        )) {
                            HStack(spacing: 13) {
                                Image(systemName: "bell.badge")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .frame(width: 42, height: 42)
                                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Avsnittsnotiser som standard")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text(defaultNotificationsEnabled ? "På för poddar som följer standarden" : "Av för poddar som följer standarden")
                                        .font(.system(size: 11))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                        }
                        .tint(PoddyTheme.accent)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 16)

                        Rectangle().fill(PoddyTheme.separator).frame(height: 1)
                            .padding(.leading, 70)

                        Toggle(isOn: $defaultAutomaticDownloadsEnabled) {
                            HStack(spacing: 13) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .frame(width: 42, height: 42)
                                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Automatisk nedladdning som standard")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text(defaultAutomaticDownloadsEnabled ? "På för poddar som följer standarden" : "Av för poddar som följer standarden")
                                        .font(.system(size: 11))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                        }
                        .tint(PoddyTheme.accent)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 16)

                        Rectangle().fill(PoddyTheme.separator).frame(height: 1)
                            .padding(.leading, 70)

                        HStack(spacing: 13) {
                            Image(systemName: "number")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(PoddyTheme.accent)
                                .frame(width: 42, height: 42)
                                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Avsnittsgräns som standard")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                Text(defaultEpisodeLimit == 0 ? "Obegränsat för poddar som följer standarden" : "Max \(defaultEpisodeLimit) avsnitt för poddar som följer standarden")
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
                        .padding(.horizontal, 15)
                        .padding(.vertical, 14)

                        Rectangle().fill(PoddyTheme.separator).frame(height: 1)
                            .padding(.leading, 70)

                        Toggle(isOn: $defaultDeleteAfterListening) {
                            HStack(spacing: 13) {
                                Image(systemName: "trash")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.accent)
                                    .frame(width: 42, height: 42)
                                    .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Radera efter lyssning som standard")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(PoddyTheme.ink)
                                    Text(defaultDeleteAfterListening ? "Automatiska nedladdningar tas bort när avsnitt är färdiglyssnade" : "Nedladdningar behålls efter lyssning")
                                        .font(.system(size: 11))
                                        .foregroundStyle(PoddyTheme.secondaryInk)
                                }
                            }
                        }
                        .tint(PoddyTheme.accent)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 16)

                        NavigationLink {
                            SubscriptionPreferencesView()
                        } label: {
                            settingsRow(
                                symbol: "slider.horizontal.3",
                                title: "Inställningar per podd",
                                subtitle: "Notiser, automatisk nedladdning och avsnittsgränser"
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 15)
                    }
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))
                }

                VStack(alignment: .leading, spacing: 13) {
                    Text("FELSÖKNING")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    NavigationLink {
                        BackupManagementView()
                    } label: {
                        settingsRow(
                            symbol: "clock.arrow.circlepath",
                            title: "Säkerhetskopior",
                            subtitle: "Visa och återställ tidigare bibliotek"
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 15)
                    .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(PoddyTheme.separator, lineWidth: 0.8))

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
                                ForEach([0.8, 1.0, 1.1, 1.2, 1.25, 1.5, 1.75, 2.0], id: \.self) { rate in
                                    Text(String(format: "%.2g×", rate)).tag(rate)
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
        .alert("Notiser är inte tillåtna", isPresented: $showingNotificationPermissionAlert) {
            Button("Öppna Inställningar") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Poddy behöver tillstånd från iOS för att visa notiser om nya avsnitt. Aktivera notiser under Inställningar för Poddy.")
        }
        .sheet(isPresented: $showingImporter) {
            OPMLDocumentPicker { result in
                showingImporter = false
                if let result { handleImport(result) }
            }
            .ignoresSafeArea()
        }
        .fileExporter(
            isPresented: $showingExporter,
            document: exportDocument,
            contentType: opmlType,
            defaultFilename: "Poddy-prenumerationer",
            onCompletion: handleExport
        )
    }

    @MainActor
    private func enableDefaultNotifications() async {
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
        if !granted {
            showingNotificationPermissionAlert = true
        }
    }

    private func defaultSkipPicker(title: String, subtitle: String, value: Binding<Double>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "forward.end")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PoddyTheme.accent)
                .frame(width: 42, height: 42)
                .background(PoddyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PoddyTheme.ink)
                Text(subtitle)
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
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(PoddyTheme.ink)
                Text(subtitle)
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
                    // Snapshot the current library before a potentially large OPML import.
                    if let storeURL = modelContext.container.configurations.first?.url {
                        try await Task.detached(priority: .utility) {
                            try PodcastStoreBackup.createSnapshot(storeURL: storeURL)
                        }.value
                    }
                    let data = try Self.readImportedFile(at: url)
                    showStatus("Filen kunde läsas. Kontrollerar podcastflöden…", isError: false)
                    let feeds = try OPMLParser.parse(data: data)
                    var imported = 0
                    var failures: [String] = []
                    for (index, feed) in feeds.enumerated() {
                        importProgress = "Importerar \(index + 1) av \(feeds.count): \(feed.title)"
                        showStatus(importProgress, isError: false)
                        do {
                            try await PodcastLibraryService.importArchive(
                                from: feed.feedURL.absoluteString,
                                in: modelContext,
                                saveChanges: false
                            )
                            imported += 1
                        } catch {
                            failures.append("\(feed.title): \(error.localizedDescription)")
                        }
                    }
                    // Commit the entire OPML batch once. Saving after every feed
                    // repeatedly invalidates large SwiftUI queries and makes the app
                    // progressively slower as thousands of episodes are inserted.
                    try modelContext.save()
                    // The import is already saved. A failed post-import snapshot must not
                    // incorrectly report the completed import as failed.
                    var backupWarning: String?
                    if let storeURL = modelContext.container.configurations.first?.url {
                        do {
                            try await Task.detached(priority: .utility) {
                                try PodcastStoreBackup.createSnapshot(storeURL: storeURL)
                            }.value
                        } catch {
                            backupWarning = " Säkerhetskopian efter importen kunde inte skapas: \(error.localizedDescription)"
                        }
                    }
                    if failures.isEmpty {
                        showStatus("Klart! \(imported) prenumerationer importerades.\(backupWarning ?? "")", isError: backupWarning != nil)
                    } else {
                        showStatus("\(imported) importerades. Misslyckades: \(failures.joined(separator: ", ")).\(backupWarning ?? "")", isError: true)
                    }
                } catch {
                    showStatus("Importen misslyckades: \(error.localizedDescription)", isError: true)
                }
            }
        case .failure(let error):
            showStatus(error.localizedDescription, isError: true)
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
                fileData = try Self.readBoundedOPMLData(at: coordinatedURL)
            } catch {
                readError = error
            }
        }

        if let fileData { return fileData }
        // Some Files providers expose a readable security-scoped URL but fail coordinated reads.
        // Retry directly while the caller still holds the security scope.
        if let directData = try? Self.readBoundedOPMLData(at: url) { return directData }
        if let coordinationError { throw coordinationError }
        if let readError { throw readError }
        throw OPMLTransferError.invalidDocument
    }


    private static func readBoundedOPMLData(at url: URL) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        if let fileSize = attributes[.size] as? NSNumber,
           fileSize.int64Value > Int64(OPMLParser.maximumDocumentSize) {
            throw OPMLTransferError.documentTooLarge
        }
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { throw OPMLTransferError.invalidDocument }
        guard data.count <= OPMLParser.maximumDocumentSize else {
            throw OPMLTransferError.documentTooLarge
        }
        return data
    }

    private func handleExport(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            showStatus("OPML-filen har exporterats.", isError: false)
        case .failure(let error):
            showStatus(error.localizedDescription, isError: true)
        }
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


private struct SubscriptionPreferencesView: View {
    @Query(sort: \PodcastSubscription.title, order: .forward)
    private var subscriptions: [PodcastSubscription]

    var body: some View {
        List {
            if subscriptions.isEmpty {
                ContentUnavailableView(
                    "Inga prenumerationer",
                    systemImage: "mic",
                    description: Text("Lägg till poddar i biblioteket för att hantera deras inställningar här.")
                )
            } else {
                ForEach(subscriptions, id: \.persistentModelID) { subscription in
                    NavigationLink {
                        PodcastSettingsView(subscription: subscription)
                    } label: {
                        HStack(spacing: 12) {
                            PodcastArtwork(
                                symbol: "waveform",
                                tint: "orange",
                                artworkURL: subscription.artworkURL,
                                size: 48
                            )
                            VStack(alignment: .leading, spacing: 4) {
                                Text(subscription.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(PoddyTheme.ink)
                                    .lineLimit(1)
                                Text(subscription.notificationsEnabled ? "Notiser på" : "Hantera poddinställningar")
                                    .font(.system(size: 11))
                                    .foregroundStyle(PoddyTheme.secondaryInk)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .navigationTitle("Inställningar per podd")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Backup browser. Restores are queued and executed on the next cold launch,
/// before the app creates its SwiftData ModelContainer.
private struct BackupManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var snapshots: [PodcastStoreBackup.Snapshot] = []
    @State private var selectedSnapshot: PodcastStoreBackup.Snapshot?
    @State private var showingRestoreConfirmation = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var isWorking = false
    @State private var isLoadingSnapshots = false
    @State private var restoreQueued = false

    private var storeURL: URL? {
        modelContext.container.configurations.first?.url
    }

    var body: some View {
        List {
            Section {
                Text("Poddy skapar verifierade säkerhetskopior av biblioteket. En återställning förbereds här och genomförs först när appen startas om, så att databasen aldrig byts medan SwiftData använder den.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Section("Tillgängliga säkerhetskopior") {
                if isLoadingSnapshots {
                    HStack {
                        ProgressView()
                        Text("Kontrollerar säkerhetskopior…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else if snapshots.isEmpty {
                    ContentUnavailableView(
                        "Inga verifierade kopior",
                        systemImage: "externaldrive.badge.questionmark",
                        description: Text("Det finns inga användbara säkerhetskopior i Poddy ännu.")
                    )
                } else {
                    ForEach(snapshots) { snapshot in
                        Button {
                            selectedSnapshot = snapshot
                            showingRestoreConfirmation = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "externaldrive")
                                    .font(.title3)
                                    .foregroundStyle(PoddyTheme.accent)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(snapshot.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(snapshot.url.lastPathComponent)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                        .disabled(isWorking)
                    }
                }
            }

            Section {
                Button {
                    createSnapshot()
                } label: {
                    HStack {
                        Label("Skapa säkerhetskopia nu", systemImage: "plus.circle")
                        Spacer()
                        if isWorking { ProgressView() }
                    }
                }
                .disabled(isWorking || storeURL == nil)

                Button {
                    refreshSnapshots()
                } label: {
                    Label("Uppdatera listan", systemImage: "arrow.clockwise")
                }
                .disabled(isWorking)
            }

            if let statusMessage {
                Section("Status") {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(statusIsError ? .red : .secondary)
                        .textSelection(.enabled)
                    if restoreQueued {
                        Text("Stäng Poddy helt och öppna appen igen för att genomföra återställningen.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button("Avbryt planerad återställning", role: .cancel) {
                            cancelQueuedRestore()
                        }
                        .font(.footnote.weight(.semibold))
                    }
                }
            }
        }
        .navigationTitle("Säkerhetskopior")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            refreshSnapshots()
            restoreQueued = storeURL.map(PodcastStoreBackup.hasPendingRestore(storeURL:)) ?? false
            if restoreQueued {
                statusMessage = "En återställning väntar på att genomföras vid nästa appstart."
                statusIsError = false
            }
        }
        .confirmationDialog(
            "Återställa biblioteket?",
            isPresented: $showingRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button("Förbered återställning", role: .destructive) {
                queueSelectedRestore()
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Poddy ersätter biblioteket med den valda säkerhetskopian vid nästa appstart. En separat kopia av det nuvarande biblioteket sparas först.")
        }
    }

    private func refreshSnapshots() {
        guard let storeURL else { snapshots = []; return }
        isLoadingSnapshots = true
        Task { @MainActor in
            defer { isLoadingSnapshots = false }
            snapshots = await Task.detached(priority: .utility) {
                PodcastStoreBackup.availableSnapshots(storeURL: storeURL)
            }.value
        }
    }

    private func createSnapshot() {
        guard let storeURL else { return }
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                try await Task.detached(priority: .utility) {
                    try PodcastStoreBackup.createSnapshot(storeURL: storeURL)
                }.value
                statusMessage = "En ny säkerhetskopia har skapats och verifierats."
                statusIsError = false
                restoreQueued = false
                refreshSnapshots()
            } catch {
                statusMessage = "Kunde inte skapa säkerhetskopia: \(error.localizedDescription)"
                statusIsError = true
                restoreQueued = false
            }
        }
    }

    private func cancelQueuedRestore() {
        guard let storeURL else { return }
        do {
            try PodcastStoreBackup.cancelPendingRestore(storeURL: storeURL)
            restoreQueued = false
            statusMessage = "Den planerade återställningen har avbrutits. Ditt nuvarande bibliotek är oförändrat."
            statusIsError = false
        } catch {
            statusMessage = "Kunde inte avbryta återställningen: \(error.localizedDescription)"
            statusIsError = true
        }
    }

    private func queueSelectedRestore() {
        guard let storeURL, let selectedSnapshot else { return }
        do {
            try PodcastStoreBackup.scheduleRestore(
                snapshotURL: selectedSnapshot.url,
                storeURL: storeURL
            )
            statusMessage = "Återställningen är förberedd från \(selectedSnapshot.date.formatted(date: .abbreviated, time: .shortened))."
            statusIsError = false
            restoreQueued = true
        } catch {
            statusMessage = "Kunde inte förbereda återställningen: \(error.localizedDescription)"
            statusIsError = true
            restoreQueued = false
        }
    }
}
