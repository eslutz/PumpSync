import SwiftUI

struct SettingsView: View {
  @Environment(AppServices.self) private var services
  @AppStorage(SyncHistoryRange.preferenceKey) private var syncHistoryRange = SyncHistoryRange.defaultRange

  var body: some View {
    Form {
      Section {
        NavigationLink {
          TandemCredentialForm()
        } label: {
          LabeledContent {
            Text(services.credentialStore.redactedUsername ?? "Not configured")
              .foregroundStyle(Color.primary)
              .fixedSize(horizontal: false, vertical: true)
          } label: {
            Label("Tandem account", systemImage: "key")
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .accessibilityIdentifier("TandemAccountLink")

        NavigationLink { HealthAccessView() } label: {
          Label("Apple Health", systemImage: "heart").fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("AppleHealthLink")

        NavigationLink {
          InsulinConcentrationView()
        } label: {
          LabeledContent {
            Text(services.insulinConcentrationStore.concentration.title)
              .foregroundStyle(Color.primary)
              .fixedSize(horizontal: false, vertical: true)
          } label: {
            Label("Insulin concentration", systemImage: "drop.fill")
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .accessibilityIdentifier("InsulinConcentrationLink")

        Picker("Show sync history", selection: $syncHistoryRange) {
          ForEach(SyncHistoryRange.allCases, id: \.self) { range in
            Text(range.title).tag(range)
          }
        }
        .pickerStyle(.menu)
        .accessibilityValue(Text(syncHistoryRange.title))
        .accessibilityIdentifier("SyncHistoryRangePicker")
      } header: {
        Text("Account and imports").foregroundStyle(.primary)
      }
      .headerProminence(.increased)
      Section {
        NavigationLink { DataHandlingView() } label: {
          Label("Data handling", systemImage: "lock.shield").fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("DataHandlingLink")
        NavigationLink { AboutPumpSyncView() } label: {
          Label("About PumpSync", systemImage: "info.circle").fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("AboutPumpSyncLink")
        NavigationLink { DeveloperView() } label: {
          Label("Support & diagnostics", systemImage: "waveform.path.ecg").fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("DeveloperLink")
      } header: {
        Text("Information and support").foregroundStyle(.primary)
      }
      .headerProminence(.increased)
    }
    .font(.body)
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle("Settings")
  }
}
