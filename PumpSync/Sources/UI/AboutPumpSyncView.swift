import SwiftUI

struct AboutPumpSyncView: View {
    var body: some View {
        List {
            Section("Imports") {
                AboutGuideRow(
                    title: "Insulin and carbohydrates",
                    detail: "You can let PumpSync save insulin, carbohydrates, or both to Apple Health. Insulin includes basal and bolus records.",
                    systemImage: "heart"
                )
            }
            .headerProminence(.increased)
            Section("How sync works") {
                AboutGuideRow(
                    title: "Manual sync",
                    detail: "On the Sync tab, choose a history range and tap Start first import. For later imports, tap Sync now.",
                    systemImage: "arrow.triangle.2.circlepath"
                )
                AboutGuideRow(
                    title: "Automatic updates",
                    detail: "After your first import, opening PumpSync starts a check if at least an hour has passed since your last successful sync. iOS decides when background checks run.",
                    systemImage: "clock"
                )
                AboutGuideRow(
                    title: "While syncing",
                    detail: "Keep PumpSync open until a foreground sync finishes. You can move between screens.",
                    systemImage: "iphone"
                )
                AboutGuideRow(
                    title: "Last successful sync",
                    detail: "Open Sync details for counts and times. Previously imported records are skipped to prevent duplicates.",
                    systemImage: "checkmark.circle"
                )
            }
            .headerProminence(.increased)
        }
        .navigationTitle("How PumpSync works")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AboutGuideRow: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(detail)
                    .font(.body)
                    .foregroundStyle(.primary)
            }
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.tint)
        }
    }
}
