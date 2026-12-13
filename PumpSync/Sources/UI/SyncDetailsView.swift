import SwiftUI

struct SyncDetailsView: View {
    @Environment(AppServices.self) private var services
    let id: RecentSync.ID

    var body: some View {
        let runs = services.syncCoordinator.recentSyncs
        Form {
            if let run = runs.first(where: { $0.id == id }) {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(run.summary)
                            .font(.title3.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text(subtitle(for: run))
                            .font(.subheadline)
                            .foregroundStyle(Color.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("SyncTrigger")
                }
                if run.outcome == .completed || run.returned != nil {
                    Section {
                        LabeledContent("Received from Tandem", value: run.returned?.formatted() ?? String(localized: "Not recorded"))
                            .accessibilityIdentifier("SyncRecordsReceived")
                        if let duplicates = run.duplicates {
                            LabeledContent("Duplicates skipped", value: duplicates.formatted())
                                .accessibilityIdentifier("SyncDuplicatesSkipped")
                        }
                        if let skipped = run.permissionSkipped, skipped > 0 {
                            LabeledContent("Skipped, Apple Health access off", value: skipped.formatted())
                        }
                        LabeledContent("Saved to Apple Health", value: run.saved?.formatted() ?? String(localized: "Not recorded"))
                            .accessibilityIdentifier("SyncSamplesSaved")
                    } header: {
                        SectionHeader("Records")
                    }
                }
                if let window = run.retrievedWindow {
                    Section {
                        LabeledContent("From", value: window.start.formatted(date: .abbreviated, time: .shortened))
                            .accessibilityIdentifier("SyncRetrievedFrom")
                        LabeledContent("To", value: window.end.formatted(date: .abbreviated, time: .shortened))
                            .accessibilityIdentifier("SyncRetrievedThrough")
                    } header: {
                        SectionHeader("Pump data covered")
                    }
                }
            } else {
                UnavailableMessage(title: "Sync details unavailable", systemImage: "clock.badge.questionmark")
                    .padding(.vertical, 24)
            }
        }
        .navigationTitle("Sync details")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func subtitle(for run: RecentSync) -> String {
        let date = SyncHomeStatus.relativeDateTime(run.date)
        let capitalized = date.prefix(1).capitalized + date.dropFirst()
        return [capitalized, run.triggerTitle].compactMap { $0 }.joined(separator: " · ")
    }
}
