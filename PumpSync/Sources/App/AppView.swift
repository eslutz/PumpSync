import SwiftUI
import Accessibility

struct AppView: View {
  @Environment(AppServices.self) private var services
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @ScaledMetric(relativeTo: .body) private var columnMax = LayoutMetrics.columnMax
  @ScaledMetric(relativeTo: .body) private var paneMax = LayoutMetrics.paneMax
  /// The app's content size, inside the safe area, so the Duo rail and the iPad sidebar are not counted, and the
  /// horizontal insets that scrolling content runs under.
  @State private var contentGeometry: ContentGeometry?
  @State private var selectedTab: AppTab = .sync
  @State private var syncPath: [SyncDestination] = []
  @State private var syncNavigationIsInline = false
  /// The open Settings page and the pages opened from it, kept here so they survive switching between the stack and
  /// the split view.
  @State private var settingsSelection: SettingsPage?
  @State private var settingsRoutes: [SettingsRoute] = []
  /// The Settings account page's entries, kept here for the same reason as the selection.
  @State private var tandemAccountDraft = TandemAccountDraft()

  private var usesAffectedIPadTabs: Bool {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    return AppSystemServices.isIPad && horizontalSizeClass == .regular
      && version.majorVersion == 27 && version.minorVersion == 2
  }

  #if DEBUG
  private func auditTabVisibility(_ tab: AppTab) -> Visibility {
    return usesAffectedIPadTabs && AppLaunchEnvironment.isScreenshotMode
      && ProcessInfo.processInfo.arguments.contains("--pumpsync-audit-hide-tabs-\(tab.rawValue)") ? .hidden : .automatic
  }
  #endif

  /// The Sync tab's badge stands in for a banner when sync needs a fix the person must make.
  private var needsAttention: Bool {
    services.insulinConcentrationStore.setupSelection == nil
      || SyncMessage(for: services.syncCoordinator.dashboardState) != nil
  }

  private var layout: AdaptiveLayout {
    guard let contentSize = contentGeometry?.size else { return .compact }
    return AdaptiveLayout.make(width: contentSize.width, height: contentSize.height,
                               isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
                               columnMax: columnMax, paneMax: paneMax)
  }

  private var visibleHomeTitleIsInline: Bool? {
    guard selectedTab == .sync, syncPath.isEmpty, services.credentialStore.ownershipAvailable,
          services.syncCoordinator.lastSuccessfulSyncAt != nil || services.syncCoordinator.isSyncing else { return nil }
    return layout.arrangement == .twoPane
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
        let showsAttention = tab == .sync && needsAttention
        // iPadOS 27.2 omits the native badge from its floating tab strip.
        let showsAttentionInTitle = showsAttention && usesAffectedIPadTabs
        Tab(showsAttentionInTitle ? String(localized: "Sync !") : tab.title, systemImage: tab.systemImage, value: tab) {
          Group {
            if tab == .sync {
              NavigationStack(path: $syncPath) {
                SyncView { syncPath.append($0) }
              }
              // Changing title mode on the existing stack can leave the large
              // title collapsed after rotation. Keep the path outside the stack,
              // and never replace it during setup or while a page is open.
              .id(syncNavigationIsInline)
              #if DEBUG
              .toolbarVisibility(auditTabVisibility(tab), for: .tabBar)
              #endif
              .onChange(of: visibleHomeTitleIsInline) { _, inline in
                if let inline { syncNavigationIsInline = inline }
              }
            } else {
              SettingsView(selection: $settingsSelection, routes: $settingsRoutes)
                .environment(\.tandemAccountDraft, tandemAccountDraft)
              #if DEBUG
              .toolbarVisibility(auditTabVisibility(tab), for: .tabBar)
              #endif
            }
          }
          // Pushed pages and single-column screens share one centred column; two-pane screens set their own.
          // The Settings split view sizes its own columns.
          .contentMargins(.leading, columnMargin(for: tab, edge: .leading), for: .scrollContent)
          .contentMargins(.trailing, columnMargin(for: tab, edge: .trailing), for: .scrollContent)
          // The size is already inside the safe area: the iPad sidebar (and a system rail reported as an inset) is
          // excluded. The keyboard is not: measured on a background that extends under it, a docked keyboard never
          // makes the window look landscape and swaps the screen being typed into. The measurement sits inside
          // `ignoresSafeArea`, because a modifier outside it sees the frame that the keyboard shortens.
          .background {
            Color.clear
              .onGeometryChange(for: ContentGeometry.self) { proxy in
                ContentGeometry(size: proxy.size, leadingInset: proxy.safeAreaInsets.leading,
                                trailingInset: proxy.safeAreaInsets.trailing)
              } action: { geometry in
                if geometry.size.width > 0 && geometry.size.height > 0 { contentGeometry = geometry }
              }
              .ignoresSafeArea(.keyboard)
          }
        }
        .badge(showsAttention && !showsAttentionInTitle ? Text("!") : nil)
        .accessibilityLabel(Text(tab.title), isEnabled: showsAttentionInTitle)
        .accessibilityValue(Text("Needs attention"), isEnabled: showsAttention)
      }
    }
    .environment(\.adaptiveLayout, layout)
    .tabViewStyle(.sidebarAdaptable)
    .onChange(of: selectedTab) { oldTab, _ in
      if oldTab == .settings { tandemAccountDraft.clear() }
    }
    .onChange(of: settingsRoutes) { previous, current in
      if previous.contains(.manageTandemConnection), !current.contains(.manageTandemConnection),
         settingsSelection == .tandemAccount, tandemAccountDraft.hasChanges {
        tandemAccountDraft.discard()
      }
    }
    .onChange(of: services.syncMetadataStore.metadata.historyScopeID) { _, _ in
      // Never leave details or an old account's reconnect form on the Sync stack.
      if selectedTab != .sync || syncPath.last != .connect { syncPath.removeAll() }
    }
    .onChange(of: settingsSelection) { oldPage, page in
      guard oldPage != page else { return }
      settingsRoutes = []
      if oldPage == .tandemAccount { tandemAccountDraft.clear() }
    }
    #if DEBUG
    .modifier(SyncFeedbackSequenceFixture())
    // Cloud can report a dark simulator while launching the app with light traits.
    .preferredColorScheme(AppLaunchEnvironment.isDarkScreenshot ? .dark : nil)
    #endif
    .onChange(of: services.syncCoordinator.operationState) { oldState, state in
      guard scenePhase == .active else { return }
      let announcement: String?
      switch state {
      case .succeeded, .failed:
        announcement = SyncHomeStatus.make(
          state: state, lastSuccess: services.syncCoordinator.lastSuccessfulSyncAt,
          health: HealthAccessSummary(services.healthKitService.writePermissions), now: .now,
          nothingSavedYet: services.syncCoordinator.initialRangeWithoutSavedRecords)?.announcement
      case .running(let progress):
        if case .running = oldState { announcement = nil }
        else { announcement = progress.trigger == .background ? nil : String(localized: "Sync started.") }
      case .idle:
        announcement = nil
      }
      if let announcement { AccessibilityNotification.Announcement(announcement).post() }
    }
  }

  /// The margin that centres the single column in the visible area. Scrolling content runs under the iPad sidebar,
  /// the Duo rail and landscape iPhone insets, and the system does not add those insets to content margins, so each
  /// margin includes the inset on its side.
  private func columnMargin(for tab: AppTab, edge: HorizontalEdge) -> CGFloat? {
    guard !(tab == .settings && layout.showsSettingsSplit), let margin = layout.columnMargin else { return nil }
    let inset = edge == .leading ? contentGeometry?.leadingInset : contentGeometry?.trailingInset
    return margin + (inset ?? 0)
  }
}

/// Conceal the account form while preserving its navigation and scroll position.
struct BackgroundPrivacyCover: ViewModifier {
  @Environment(\.scenePhase) private var phase

  func body(content: Content) -> some View {
    // Swiping straight into the app switcher can leave the scene inactive
    // and visible indefinitely without first entering the background.
    let hidden = phase != .active
    content
      .accessibilityHidden(hidden)
      .overlay {
        if hidden {
          Color("SourcePrivacyBackground")
            .ignoresSafeArea()
            .overlay {
              Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
            .transition(.identity)
        }
      }
  }
}

/// The app's content size and the horizontal insets that scrolling content runs under.
private struct ContentGeometry: Equatable {
  var size: CGSize
  var leadingInset: CGFloat
  var trailingInset: CGFloat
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
