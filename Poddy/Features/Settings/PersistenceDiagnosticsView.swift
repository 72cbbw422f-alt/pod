import SwiftUI
import SwiftData
import UIKit

/// Read-only persistence diagnostics. This view never creates, migrates,
/// deletes, imports, or modifies podcast data.
struct PersistenceDiagnosticsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var subscriptionCount = "—"
    @State private var episodeCount = "—"
    @State private var readError: String?
    @State private var lastChecked: Date?

    private var configurations: [ModelConfiguration] {
        Array(modelContext.container.configurations)
    }

    private var report: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "okänd"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "okänt"
        let configLines = configurations.enumerated().map { index, config in
            """
            Lagringskonfiguration \(index + 1):
            URL: \(config.url.path)
            App Group: \(config.groupAppContainerIdentifier ?? "ingen angiven")
            Endast minne: \(config.isStoredInMemoryOnly)
            """
        }.joined(separator: "\n\n")
        return """
        Poddy \(version) (\(build))
        Bundle ID: \(Bundle.main.bundleIdentifier ?? "okänt")
        Prenumerationer: \(subscriptionCount)
        Avsnitt: \(episodeCount)

        \(configLines)

        Läsfel: \(readError ?? "inga")
        Kontrollerad: \(lastChecked?.formatted(date: .abbreviated, time: .standard) ?? "inte ännu")
        """
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("LAGRINGSDIAGNOSTIK")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(PoddyTheme.accent)
                    Text("Kontroll av biblioteket")
                        .font(PoddyTheme.titleFont(26))
                        .foregroundStyle(PoddyTheme.ink)
                    Text("Den här sidan läser endast information. Den ändrar eller flyttar inga poddar eller avsnitt.")
                        .font(.system(size: 13))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                }

                VStack(spacing: 0) {
                    diagnosticRow("Prenumerationer", value: subscriptionCount, symbol: "dot.radiowaves.left.and.right")
                    Divider().overlay(PoddyTheme.separator)
                    diagnosticRow("Sparade avsnitt", value: episodeCount, symbol: "waveform")
                }
                .padding(.horizontal, 14)
                .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    Text("DATABASENS PLATS")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(PoddyTheme.secondaryInk)
                    ForEach(Array(configurations.enumerated()), id: \.offset) { index, config in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Konfiguration \(index + 1)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(PoddyTheme.ink)
                            Text(config.url.path)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                            Text("App Group: \(config.groupAppContainerIdentifier ?? "ingen angiven")")
                                .font(.system(size: 11))
                                .textSelection(.enabled)
                                .foregroundStyle(PoddyTheme.secondaryInk)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 14))
                    }
                }

                if let readError {
                    Text("Läsfel: \(readError)")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }

                Button(action: checkStore) {
                    Label("Kontrollera databasen igen", systemImage: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(PoddyTheme.accent, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }

                Button {
                    UIPasteboard.general.string = report
                } label: {
                    Label("Kopiera diagnostik", systemImage: "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(PoddyTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(PoddyTheme.ink)
                }

                if let lastChecked {
                    Text("Senast kontrollerad: \(lastChecked.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 11))
                        .foregroundStyle(PoddyTheme.secondaryInk)
                }
            }
            .padding(20)
        }
        .background(PoddyTheme.canvas.ignoresSafeArea())
        .navigationTitle("Lagringsdiagnostik")
        .navigationBarTitleDisplayMode(.inline)
        .task { checkStore() }
    }

    private func diagnosticRow(_ title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(PoddyTheme.accent)
                .frame(width: 28)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(PoddyTheme.ink)
            Spacer()
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(PoddyTheme.ink)
        }
        .padding(14)
    }

    private func checkStore() {
        do {
            subscriptionCount = String(try modelContext.fetchCount(FetchDescriptor<PodcastSubscription>()))
            episodeCount = String(try modelContext.fetchCount(FetchDescriptor<StoredEpisode>()))
            readError = nil
        } catch {
            readError = String(describing: error)
            subscriptionCount = "fel"
            episodeCount = "fel"
        }
        lastChecked = .now
    }
}
