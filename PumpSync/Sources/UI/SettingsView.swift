import SwiftUI

/// Settings: a pushed stack in narrow windows, a list beside the selected page from 760 pt wide.
///
/// The selected page is held by `AppView`, so switching containers on rotation or resize reopens the same page.
struct SettingsView: View {
  @Environment(\.adaptiveLayout) private var layout
  @Binding var selection: SettingsPage?

  var body: some View {
    if layout.showsSettingsSplit {
      SettingsSplitView(selection: $selection)
    } else {
      NavigationStack(path: Binding(
        get: { selection.map { [$0] } ?? [] },
        set: { selection = $0.last }
      )) {
        SettingsList()
          .navigationDestination(for: SettingsPage.self) { $0.destination }
      }
    }
  }
}

private struct SettingsSplitView: View {
  @Binding var selection: SettingsPage?

  var body: some View {
    NavigationSplitView {
      List(selection: $selection) {
        SettingsList.Rows()
      }
      .listStyle(.insetGrouped)
      .font(.body)
      .navigationTitle("Settings")
      .toolbarTitleDisplayMode(.inline)
      .navigationSplitViewColumnWidth(min: LayoutMetrics.splitListMin, ideal: LayoutMetrics.splitListIdeal,
                                      max: LayoutMetrics.splitListMax)
    } detail: {
      NavigationStack {
        SettingsDetailPage(page: selection ?? SettingsPage.splitDefault)
          .id(selection ?? SettingsPage.splitDefault)
      }
    }
    .navigationSplitViewStyle(.balanced)
    .onAppear { if selection == nil { selection = SettingsPage.splitDefault } }
  }
}

/// A page in the split view's detail column, centred and at most 520 pt wide.
///
/// The column's scroll view runs under the Settings list, which the system reports as a leading safe-area inset and
/// does not add to content margins. The leading margin therefore includes that inset.
private struct SettingsDetailPage: View {
  struct Geometry: Equatable {
    var width: CGFloat = 0
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0
  }

  let page: SettingsPage
  @State private var geometry = Geometry()

  /// Nil keeps the system margin when the column is narrower than the page cap.
  private var margin: CGFloat? {
    let margin = (geometry.width - LayoutMetrics.detailMax) / 2
    return margin > LayoutMetrics.gutter ? margin : nil
  }

  var body: some View {
    page.destination
      .contentMargins(.leading, margin.map { $0 + geometry.leadingInset }, for: .scrollContent)
      .contentMargins(.trailing, margin.map { $0 + geometry.trailingInset }, for: .scrollContent)
      .toolbarTitleDisplayMode(.inline)
      .onGeometryChange(for: Geometry.self) { proxy in
        Geometry(width: proxy.size.width, leadingInset: proxy.safeAreaInsets.leading,
                 trailingInset: proxy.safeAreaInsets.trailing)
      } action: { geometry = $0 }
  }
}

/// The Settings rows, shared by the pushed stack and the split view's list.
private struct SettingsList: View {
  var body: some View {
    Form { Rows() }
      .font(.body)
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle("Settings")
  }

  struct Rows: View {
    @Environment(AppServices.self) private var services
    @AppStorage(SyncHistoryRange.preferenceKey) private var syncHistoryRange = SyncHistoryRange.defaultRange

    var body: some View {
      Section {
        NavigationLink(value: SettingsPage.tandemAccount) {
          SettingsRow(title: "Tandem account", systemImage: "key", value: tandemValue)
        }
        .accessibilityIdentifier("TandemAccountLink")

        NavigationLink(value: SettingsPage.health) {
          SettingsRow(title: "Apple Health", systemImage: "heart", value: healthValue)
        }
        .accessibilityIdentifier("AppleHealthLink")
      } header: {
        Text("Connections")
          .foregroundStyle(Color.secondaryText)
      }

      Section {
        NavigationLink(value: SettingsPage.concentration) {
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
        NavigationLink(value: SettingsPage.about) {
          SettingsRow(title: "How PumpSync works", systemImage: "info.circle")
        }
        .accessibilityIdentifier("AboutPumpSyncLink")
        NavigationLink(value: SettingsPage.privacy) {
          SettingsRow(title: "Data and privacy", systemImage: "lock.shield")
        }
        .accessibilityIdentifier("DataHandlingLink")
        NavigationLink(value: SettingsPage.support) {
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
