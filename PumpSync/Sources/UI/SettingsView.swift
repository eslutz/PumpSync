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
          SettingsRow(title: "Tandem account", systemImage: "key", value: tandemValue)
        }
        .accessibilityIdentifier("TandemAccountLink")

        NavigationLink { HealthAccessView() } label: {
          SettingsRow(title: "Apple Health", systemImage: "heart", value: healthValue)
        }
        .accessibilityIdentifier("AppleHealthLink")
      } header: {
        Text("Connections")
          .foregroundStyle(Color.secondaryText)
      }

      Section {
        NavigationLink {
          InsulinConcentrationView()
        } label: {
          LabeledContent {
            Text(services.insulinConcentrationStore.concentration.title)
              .foregroundStyle(.primary)
          } label: {
            SettingsRow(title: "Insulin concentration", systemImage: "drop")
          }
        }
        .accessibilityIdentifier("InsulinConcentrationLink")

        Picker(selection: $syncHistoryRange) {
          ForEach(SyncHistoryRange.allCases, id: \.self) { range in
            Text(range.title).tag(range)
          }
        } label: {
          Label("Show history for", systemImage: "clock.arrow.circlepath")
            .fixedSize(horizontal: false, vertical: true)
        }
        .pickerStyle(.menu)
        .accessibilityValue(Text(syncHistoryRange.title))
        .accessibilityIdentifier("SyncHistoryRangePicker")
      } header: {
        Text("Imports")
          .foregroundStyle(Color.secondaryText)
      }

      Section {
        NavigationLink { AboutPumpSyncView() } label: {
          SettingsRow(title: "How PumpSync works", systemImage: "info.circle")
        }
        .accessibilityIdentifier("AboutPumpSyncLink")
        NavigationLink { DataHandlingView() } label: {
          SettingsRow(title: "Data and privacy", systemImage: "lock.shield")
        }
        .accessibilityIdentifier("DataHandlingLink")
        NavigationLink { DeveloperView() } label: {
          SettingsRow(title: "Support and diagnostics", systemImage: "waveform.path.ecg")
        }
        .accessibilityIdentifier("DeveloperLink")
      } header: {
        Text("Help")
          .foregroundStyle(Color.secondaryText)
      } footer: {
        Text(verbatim: "PumpSync \(Self.version)")
          .foregroundStyle(Color.secondaryText)
          .frame(maxWidth: .infinity)
          .padding(.top, 8)
          .accessibilityIdentifier("AppVersionFooter")
      }
    }
    .font(.body)
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle("Settings")
  }

  private var tandemValue: String {
    guard let username = services.credentialStore.redactedUsername else { return String(localized: "Not connected") }
    guard let region = services.credentialStore.region else { return username }
    return "\(username) · \(region.rawValue.uppercased())"
  }

  private var healthValue: String {
    let permissions = services.healthKitService.writePermissions
    if !permissions.isEmpty && permissions.allSatisfy({ $0.status == .unavailable }) { return String(localized: "Unavailable") }
    if permissions.allSatisfy({ $0.status == .notDetermined }) { return String(localized: "Not set up") }
    return HealthAccessSummary(permissions).settingsValue
  }

  static var version: String {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    return "\(version) (\(build))"
  }
}

/// A navigation row: icon and title, with an optional value under the title.
private struct SettingsRow: View {
  let title: LocalizedStringKey
  let systemImage: String
  var value: String?

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        if let value {
          Text(value)
            .font(.subheadline)
            .foregroundStyle(Color.secondaryText)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: systemImage)
    }
  }
}
