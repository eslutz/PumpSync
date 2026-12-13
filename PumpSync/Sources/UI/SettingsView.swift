import SwiftUI

/// Settings: a pushed stack in narrow windows and at accessibility text sizes, a list beside the selected page from
/// 760 pt wide.
///
/// The selected page and any pages opened from it are held by `AppView`, so switching containers on rotation, resize
/// or a text-size change reopens the same pages.
struct SettingsView: View {
  @Environment(\.adaptiveLayout) private var layout
  @Binding var selection: SettingsPage?
  @Binding var routes: [SettingsRoute]

  var body: some View {
    if layout.showsSettingsSplit {
      SettingsSplitView(selection: $selection, routes: $routes)
    } else {
      NavigationStack(path: Binding(
        get: { selection.map { [.page($0)] + routes.map(SettingsStackItem.route) } ?? [] },
        set: { path in
          guard case .page(let page) = path.first else {
            selection = nil
            routes = []
            return
          }
          selection = page
          routes = path.dropFirst().compactMap(\.route)
        }
      )) {
        SettingsList()
          .navigationDestination(for: SettingsStackItem.self) { $0.destination }
      }
    }
  }
}

private struct SettingsSplitView: View {
  @Binding var selection: SettingsPage?
  @Binding var routes: [SettingsRoute]
  /// Counts the pages chosen in the list, the page already shown included, so the detail column moves VoiceOver to
  /// the chosen page every time.
  @State private var pageChoices = 0

  var body: some View {
    NavigationSplitView {
      List(selection: Binding(
        get: { selection },
        set: { page in
          guard let page else { return }
          // Choosing the page already shown goes back to its top, as choosing another page does.
          if page == selection { routes = [] }
          selection = page
          pageChoices += 1
        }
      )) {
        SettingsList.Rows(selectedPage: selection)
      }
      .environment(\.settingsRowsSelectPages, true)
      .listStyle(.insetGrouped)
      .font(.body)
      .navigationTitle("Settings")
      .toolbarTitleDisplayMode(.inline)
      .navigationSplitViewColumnWidth(min: LayoutMetrics.splitListMin, ideal: LayoutMetrics.splitListIdeal,
                                      max: LayoutMetrics.splitListMax)
    } detail: {
      SettingsDetailColumn(page: selection ?? SettingsPage.splitDefault, pageChoices: pageChoices, routes: $routes)
    }
    .navigationSplitViewStyle(.balanced)
    .onAppear { if selection == nil { selection = SettingsPage.splitDefault } }
  }
}

/// The split view's detail column: the selected page and the pages opened from it.
///
/// Choosing a page in the list leaves VoiceOver on the list row, so the column moves it to the page's title each time
/// a page is chosen, the page already shown included. The system draws the title out of the app's reach, so the
/// column shows the title as a principal toolbar item of its own, which looks the same.
private struct SettingsDetailColumn: View {
  let page: SettingsPage
  let pageChoices: Int
  @Binding var routes: [SettingsRoute]
  @AccessibilityFocusState private var isTitleFocused: Bool

  var body: some View {
    NavigationStack(path: Binding(
      get: { routes.map(SettingsStackItem.route) },
      set: { routes = $0.compactMap(\.route) }
    )) {
      page.destination
        .id(page)
        .modifier(SettingsPageWidth())
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .principal) {
            Text(page.title)
              .font(.headline)
              .lineLimit(1)
              .accessibilityAddTraits(.isHeader)
              .accessibilityFocused($isTitleFocused)
          }
        }
        .navigationDestination(for: SettingsStackItem.self) { item in
          item.destination.modifier(SettingsPageWidth())
        }
    }
    .onChange(of: pageChoices) { isTitleFocused = true }
  }
}

/// Centres a page in the split view's detail column, at most 520 pt wide (scaled with Dynamic Type), with at least
/// the 16 pt gutter on each side when the column is narrower.
///
/// Each page in the column's stack measures and sets its own margins: margins set on the stack do not reach the
/// pages it pushes. A page's scroll view runs under the Settings list, which the system reports as a leading
/// safe-area inset and does not add to content margins, so each margin includes the inset on its side. Pinned setup
/// actions take the cards' width, so the buttons share their edges.
private struct SettingsPageWidth: ViewModifier {
  struct Geometry: Equatable {
    var width: CGFloat = 0
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0
  }

  @ScaledMetric(relativeTo: .body) private var pageMax = LayoutMetrics.detailMax
  @State private var geometry = Geometry()

  private var margin: CGFloat { max((geometry.width - pageMax) / 2, LayoutMetrics.gutter) }

  func body(content: Content) -> some View {
    content
      .contentMargins(.leading, margin + geometry.leadingInset, for: .scrollContent)
      .contentMargins(.trailing, margin + geometry.trailingInset, for: .scrollContent)
      .environment(\.setupActionsMaxWidth, geometry.width > 0 ? max(geometry.width - 2 * margin, 0) : nil)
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
    var selectedPage: SettingsPage?
    @Environment(AppServices.self) private var services
    @AppStorage(SyncHistoryRange.preferenceKey) private var syncHistoryRange = SyncHistoryRange.defaultRange

    var body: some View {
      Section {
        PageLink(page: .tandemAccount) {
          SettingsRow(title: "Tandem account", systemImage: "key", value: tandemValue, isSelected: selectedPage == .tandemAccount)
        }
        .accessibilityIdentifier("TandemAccountLink")

        PageLink(page: .health) {
          SettingsRow(title: "Apple Health", systemImage: "heart", value: healthValue, isSelected: selectedPage == .health)
        }
        .accessibilityIdentifier("AppleHealthLink")
      } header: {
        Text("Connections")
          .foregroundStyle(Color.secondaryText)
      }

      Section {
        PageLink(page: .concentration) {
          let title = services.insulinConcentrationStore.concentration.title
          if selectedPage == .concentration {
            // Inherit the native row foreground for both the label and value.
            HStack {
              SettingsRow(title: "Insulin concentration", systemImage: "drop")
              Spacer()
              Text(title).fixedSize()
            }
          } else {
            LabeledContent {
              Text(title).foregroundStyle(.primary)
            } label: {
              SettingsRow(title: "Insulin concentration", systemImage: "drop")
            }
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
        PageLink(page: .about) {
          SettingsRow(title: "How PumpSync works", systemImage: "info.circle")
        }
        .accessibilityIdentifier("AboutPumpSyncLink")
        PageLink(page: .privacy) {
          SettingsRow(title: "Data and privacy", systemImage: "lock.shield")
        }
        .accessibilityIdentifier("DataHandlingLink")
        PageLink(page: .support) {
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
      let store = services.credentialStore
      if !store.ownershipAvailable { return String(localized: "Unavailable") }
      if store.hasStoredCredentials && !store.hasValidatedCredentials { return String(localized: "Sign-in needed") }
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

/// A Settings row's link. In the split view's list it sets the list selection; in the narrow stack it pushes the page
/// as a `SettingsStackItem`, the stack's path type.
private struct PageLink<Label: View>: View {
  @Environment(\.settingsRowsSelectPages) private var selectsPages
  let page: SettingsPage
  @ViewBuilder let label: Label

  var body: some View {
    if selectsPages {
      NavigationLink(value: page) { label }
    } else {
      NavigationLink(value: SettingsStackItem.page(page)) { label }
    }
  }
}

extension EnvironmentValues {
  /// True in the split view's list, where Settings rows select a page rather than push one.
  @Entry fileprivate var settingsRowsSelectPages = false
}

/// A navigation row: icon and title, with an optional value under the title.
private struct SettingsRow: View {
  let title: LocalizedStringKey
  let systemImage: String
  var value: String?
  var isSelected = false

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        if let value {
          Group {
            // Match the title's native foreground on both active and inactive selections.
            if isSelected { Text(value) } else { Text(value).foregroundStyle(Color.secondaryText) }
          }
          .font(.subheadline)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: systemImage)
    }
  }
}
