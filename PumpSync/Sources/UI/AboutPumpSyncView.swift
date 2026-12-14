import SwiftUI

struct AboutPumpSyncView: View {
    var body: some View {
        List {
            Section("Imports") {
                GuideRow(
                    title: "Insulin and carbohydrates",
                    detail: "You can let PumpSync save insulin, carbohydrates, or both to Apple Health. Insulin includes basal and bolus records.",
                    systemImage: "heart"
                )
                GuideRow(
                    title: "Pump history",
                    detail: "PumpSync uses only the pump with the latest activity. Check Tandem Source for records from your previous pump.",
                    systemImage: "clock.arrow.circlepath"
                )
            }
            .headerProminence(.increased)
            Section("How sync works") {
                GuideRow(
                    title: "Manual sync",
                    detail: "On the Sync tab, choose a history range and tap Start first import. For later imports, tap Sync now.",
                    systemImage: "arrow.triangle.2.circlepath"
                )
                GuideRow(
                    title: "Automatic updates",
                    detail: "After your first import, opening PumpSync starts a check if at least an hour has passed since your last successful sync. iOS decides when background checks run.",
                    systemImage: "clock"
                )
                GuideRow(
                    title: "While syncing",
                    detail: "Keep PumpSync open until a foreground sync finishes. You can move between screens.",
                    systemImage: "iphone"
                )
                GuideRow(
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
