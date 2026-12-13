import SwiftUI

struct SetupHistoryScreen: View {
  @Environment(AppServices.self) private var services
  let progress: SetupStepIndicator
  let state: SyncOperationState
  let now: Date
  let isStartDisabled: Bool

  var body: some View {
    SetupStepLayout {
      VStack(alignment: .leading, spacing: 20) {
        progress.disabled(services.syncCoordinator.hasActiveSyncExecution)
        SetupHeader(systemImage: "clock", title: String(localized: "Choose how far back to import"),
                    subtitle: String(localized: "Your first import can include up to 14 days of pump history."))
      }
    } content: {
      if case .failed(let failure) = state,
         let status = SyncHomeStatus.make(state: .failed(failure), lastSuccess: nil, health: .allowed, now: now) {
        Section { SyncStatusCard(status: status) }
      }
      Section {
        ForEach(InitialImportRange.allCases) { range in
          HistoryRangeRow(range: range, isSelected: services.syncMetadataStore.metadata.initialImportRange == range) {
            services.syncMetadataStore.setInitialImportRange(range)
          }
          .disabled(services.syncCoordinator.hasActiveSyncExecution)
        }
      }
      Section {
        Text("You choose this once. Basal intervals use their end time.")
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

private struct HistoryRangeRow: View {
  let range: InitialImportRange
  let isSelected: Bool
  let select: () -> Void

  var body: some View {
    Button(action: select) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(range.title)
            .fontWeight(isSelected ? .semibold : .regular)
            .foregroundStyle(Color.primary)
          if let detail = range.detail {
            Text(detail)
              .font(.subheadline)
              .foregroundStyle(Color.secondaryText)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        if isSelected {
          Image(systemName: "checkmark")
            .fontWeight(.semibold)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
        }
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .listRowInsets(.vertical, 6)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier("HistoryRange-\(range.rawValue)")
  }
}
