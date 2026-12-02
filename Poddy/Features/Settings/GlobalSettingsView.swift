import SwiftUI
import SwiftData
import UniformTypeIdentifiers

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
    @Query(sort: \PodcastSubscription.addedAt, order: .forward)
    private var subscriptions: [PodcastSubscription]

    @AppStorage("poddy.playbackRate") private var playbackRate: Float = 1.0
    @AppStorage("poddy.voiceBoostEnabled") private var voiceBoostEnabled = false

    @State private var showingImporter = false
    @State private var showingExporter = false
    @State private var exportDocument = OPMLDocument(data: Data())
    @State private var isImporting = false
    @State private var statusMessage: String?
    @State private var statusIsError = false

    private var opmlType: UTType { UTType(filenameExtension: "opml") ?? .xml }

    var body: some View {
        Form {
            Section {
                Button {
                    showingImporter = true
                } label: {
                    Label("Importera prenumerationer", systemImage: "square.and.arrow.down")
                }
                .disabled(isImporting)

                Button {
                    prepareExport()
                } label: {
                    Label("Exportera prenumerationer", systemImage: "square.and.arrow.up")
                }
                .disabled(subscriptions.isEmpty || isImporting)

                if isImporting {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Importerar poddar…")
                            .foregroundStyle(.secondary)
                    }
                }

                Text("Flytta dina prenumerationer mellan Poddy och andra podcastappar. OPML fungerar bland annat med Overcast.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Import och export")
            } footer: {
                Text("\(subscriptions.count) prenumerationer i ditt bibliotek")
            }

            Section("Uppspelning – standard") {
                Picker("Hastighet", selection: $playbackRate) {
                    ForEach([0.8, 1.0, 1.1, 1.2, 1.25, 1.5, 1.75, 2.0] as [Float], id: \.self) { rate in
                        Text(String(format: "%.2g×", rate)).tag(rate)
                    }
                }
                Toggle("Voice Boost som standard", isOn: $voiceBoostEnabled)
                Text("Standardvärdena sparas på enheten och används när spelaren initieras.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let statusMessage {
                Section {
                    Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundStyle(statusIsError ? .red : .secondary)
                        .font(.footnote)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .tint(PoddyTheme.accent)
        .navigationTitle("Inställningar")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [opmlType, .xml],
            allowsMultipleSelection: false,
            onCompletion: handleImport
        )
        .fileExporter(
            isPresented: $showingExporter,
            document: exportDocument,
            contentType: opmlType,
            defaultFilename: "Poddy-prenumerationer",
            onCompletion: handleExport
        )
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

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            isImporting = true
            Task { @MainActor in
                let hasAccess = url.startAccessingSecurityScopedResource()
                defer {
                    if hasAccess { url.stopAccessingSecurityScopedResource() }
                    isImporting = false
                }
                do {
                    let data = try Data(contentsOf: url)
                    let feeds = try OPMLParser.parse(data: data)
                    var imported = 0
                    var failures: [String] = []
                    for feed in feeds {
                        do {
                            try await PodcastLibraryService.addOrRefresh(
                                from: feed.feedURL.absoluteString,
                                in: modelContext
                            )
                            imported += 1
                        } catch {
                            failures.append(feed.title)
                        }
                    }
                    try modelContext.save()
                    if failures.isEmpty {
                        showStatus("\(imported) prenumerationer importerades.", isError: false)
                    } else {
                        showStatus("\(imported) importerades. Kunde inte lägga till: \(failures.joined(separator: ", ")).", isError: true)
                    }
                } catch {
                    showStatus(error.localizedDescription, isError: true)
                }
            }
        case .failure(let error):
            showStatus(error.localizedDescription, isError: true)
        }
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
