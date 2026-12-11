import SwiftUI
import SwiftData

struct BackupManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var snapshots: [PodcastStoreBackup.Snapshot] = []
    @State private var selectedSnapshot: PodcastStoreBackup.Snapshot?
    @State private var showingRestoreConfirmation = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var isWorking = false
    @State private var isLoadingSnapshots = false
    @State private var restoreQueued = false
    @State private var backupStatusDescription = "Kontrollerar säkerhetskopior…"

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

            Section("Senaste säkerhetskopiering") {
                Text(backupStatusDescription)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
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
            let result = await Task.detached(priority: .utility) {
                (
                    snapshots: PodcastStoreBackup.availableSnapshots(storeURL: storeURL),
                    status: PodcastStoreBackup.statusDescription(storeURL: storeURL)
                )
            }.value
            snapshots = result.snapshots
            backupStatusDescription = result.status
        }
    }

    private func createSnapshot() {
        guard let storeURL else { return }
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                try await Task.detached(priority: .utility) {
                    _ = try PodcastStoreBackup.createSnapshot(storeURL: storeURL)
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
