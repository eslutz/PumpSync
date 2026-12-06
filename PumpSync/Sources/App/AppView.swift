import SwiftUI
import Accessibility

struct AppView: View {
  @Environment(AppServices.self) private var services
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .body) private var columnMax = LayoutMetrics.columnMax
  @ScaledMetric(relativeTo: .body) private var paneMax = LayoutMetrics.paneMax
  /// The app's content size, inside the safe area, so the Duo rail and the iPad sidebar are not counted.
  @State private var contentSize: CGSize?
  @State private var selectedTab: AppTab = .sync
  @State private var syncPath: [SyncDestination] = []
  /// The open Settings page, kept here so it survives switching between the stack and the split view.
  @State private var settingsSelection: SettingsPage?
  /// The Settings account page's entries, kept here for the same reason as the selection.
  @State private var tandemAccountDraft = TandemAccountDraft()
  @State private var editingScreenDepartureID = UUID()

  #if DEBUG
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  private var settingsAuditTabVisibility: Visibility {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    let isAffectedLayout = AppSystemServices.isIPad && horizontalSizeClass == .regular
      && version.majorVersion == 27 && version.minorVersion == 2
    return isAffectedLayout && AppLaunchEnvironment.isScreenshotMode
      && ProcessInfo.processInfo.arguments.contains("--pumpsync-audit-without-system-tabs") ? .hidden : .automatic
  }
  #endif

  /// The Sync tab's badge stands in for a banner when sync needs a fix the person must make.
  private var needsAttention: Bool {
    SyncMessage(for: services.syncCoordinator.dashboardState) != nil
  }

  private var layout: AdaptiveLayout {
    guard let contentSize else { return .compact }
    return AdaptiveLayout.make(width: contentSize.width, height: contentSize.height,
                               isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
                               columnMax: columnMax, paneMax: paneMax)
  }

  var body: some View {
    // A single TabView hierarchy adapts between a tab bar (iPhone/compact) and
    // a sidebar (iPad/regular) on its own. The previous horizontalSizeClass
    // branch rebuilt the entire view hierarchy on every size-class change
    // (e.g. iPad Split View resize, Stage Manager), discarding any in-progress
    // navigation or form state; this keeps one NavigationStack per tab across
    // size-class transitions.
    TabView(selection: $selectedTab) {
      ForEach(AppTab.allCases) { tab in
        Tab(tab.title, systemImage: tab.systemImage, value: tab) {
          Group {
            if tab == .sync {
              NavigationStack(path: $syncPath) {
                SyncView(navigate: { syncPath.append($0) })
                  .toolbarTitleDisplayMode(layout.arrangement == .twoPane ? .inline : .automatic)
              }
            } else {
              SettingsView(selection: $settingsSelection)
                .environment(\.tandemAccountDraft, tandemAccountDraft)
              #if DEBUG
              .toolbarVisibility(settingsAuditTabVisibility, for: .tabBar)
              #endif
            }
          }
          // Pushed pages and single-column screens share one centred column; two-pane screens set their own.
          // The Settings split view sizes its own columns.
          .contentMargins(.horizontal, tab == .settings && layout.showsSettingsSplit ? nil : layout.columnMargin,
                          for: .scrollContent)
          // The size is already inside the safe area: the iPad sidebar (and a system rail reported as an inset) is
          // excluded, and the proxy's insets describe the container, so subtracting them would count them twice.
          .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            if size.width > 0 && size.height > 0 { contentSize = size }
          }
        }
        .badge(tab == .sync && needsAttention ? Text("!") : nil)
      }
    }
    .environment(\.editingScreenDepartureID, editingScreenDepartureID)
    .environment(\.adaptiveLayout, layout)
    .tabViewStyle(.sidebarAdaptable)
    .onChange(of: selectedTab) { _, tab in
      editingScreenDepartureID = UUID()
      discardTandemAccountDraft()
    }
    .onChange(of: settingsSelection) { oldPage, page in
      if oldPage == .tandemAccount && page != .tandemAccount { discardTandemAccountDraft() }
    }
    #if DEBUG
    .modifier(SyncFeedbackSequenceFixture())
    #endif
    .onChange(of: services.syncCoordinator.operationState) { oldState, state in
      let announcement: String?
      switch state {
      case .succeeded, .failed:
        announcement = SyncHomeStatus.make(
          state: state, lastSuccess: services.syncCoordinator.dashboardHistory?.lastSuccess,
          health: HealthAccessSummary(services.healthKitService.writePermissions), now: .now)?.announcement
      case .running(let progress):
        if case .running = oldState { announcement = nil }
        else { announcement = progress.trigger == .background ? nil : String(localized: "Sync started.") }
      case .idle:
        announcement = nil
      }
      if let announcement { AccessibilityNotification.Announcement(announcement).post() }
    }
  }

  private func discardTandemAccountDraft() {
    tandemAccountDraft.discard(credentialStore: services.credentialStore, diagnostics: services.diagnosticsLogStore)
  }
}

enum AppTab: String, CaseIterable, Identifiable {
  case sync
  case settings

  var id: String { rawValue }

  var title: String {
    switch self {
    case .sync:
      return "Sync"
    case .settings:
      return "Settings"
    }
  }

  var systemImage: String {
    switch self {
    case .sync:
      return "arrow.triangle.2.circlepath"
    case .settings:
      return "gearshape"
    }
  }

}

private struct EditingScreenDepartureKey: EnvironmentKey {
  static let defaultValue = UUID()
}

extension EnvironmentValues {
  var editingScreenDepartureID: UUID {
    get { self[EditingScreenDepartureKey.self] }
    set { self[EditingScreenDepartureKey.self] = newValue }
  }

}
