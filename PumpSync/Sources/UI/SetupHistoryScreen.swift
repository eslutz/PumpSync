import SwiftUI

struct SetupHistoryScreen: View {
    @Environment(AppServices.self) private var services
    let progress: SetupStepIndicator
    let state: SyncOperationState
    let now: Date
    let isStartDisabled: Bool

    private var importSummary: String {
        guard let choice = services.insulinConcentrationStore.concentration, choice != .u100 else {
            return String(localized: "Start from now or include up to 14 days of pump history.")
        }
        return String(localized: "With \(choice.title), PumpSync multiplies every insulin amount in this range by \(choice.healthMultiplierFactor).")
    }

    var body: some View {
        SetupStepLayout {
            VStack(alignment: .leading, spacing: 20) {
                progress.disabled(services.syncCoordinator.hasActiveSyncExecution)
                SetupHeader(
                    systemImage: "clock", title: String(localized: "First import"),
                    subtitle: importSummary)
            }
        } content: {
            if case .failed(let failure) = state,
                let status = SyncHomeStatus.make(state: .failed(failure), lastSuccess: nil, health: .allowed, now: now)
            {
                Section { SyncStatusCard(status: status) }
            }
            Section {
                ForEach(InitialImportRange.allCases) { range in
                    ImportChoiceRow(
                        title: range.title, detail: range.detail,
                        isSelected: services.syncMetadataStore.metadata.initialImportRange == range
                    ) {
                        services.syncMetadataStore.setInitialImportRange(range)
                    }
                    .accessibilityIdentifier("HistoryRange-\(range.rawValue)")
                    .disabled(services.syncCoordinator.hasActiveSyncExecution)
                }
            }
            Section {
                Text("This range applies once to your most recent pump. Basal intervals use their end time.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .setupBareRow()
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 16, trailing: 20))
                    .accessibilityIdentifier("SetupHistoryFooter")
            }
            .listSectionSpacing(.compact)
        } actions: {
            SetupPrimaryButton(title: String(localized: "Start first import")) { services.syncCoordinator.startManualSync() }
                .disabled(isStartDisabled)
                .accessibilityIdentifier("SyncNowButton")
        }
    }
}
