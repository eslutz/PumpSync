import SwiftUI

enum SyncDestination: Hashable { case reconnect, connect, health, concentration, insulinConversion, details(RecentSync.ID) }

struct SyncView: View {
  @Environment(AppServices.self) private var services
  @Environment(\.calendar) private var calendar
  @Environment(\.timeZone) private var timeZone
  @AppStorage(SyncHistoryRange.preferenceKey) private var syncHistoryRange = SyncHistoryRange.defaultRange
  @Environment(\.adaptiveLayout) private var layout
  @State private var reviewedSetupStep: SetupStep?
  let pinsSyncAction: Bool
  private var usesInlineTitle: Bool { pinsSyncAction || layout.arrangement == .twoPane }
  let navigate: (SyncDestination) -> Void

  private var coordinator: SyncCoordinator { services.syncCoordinator }
  private var setupMessage: String? {
    Self.readinessMessage(hasValidatedCredentials: services.credentialStore.hasValidatedCredentials,
                          hasAnyHealthWritePermission: services.healthKitService.hasAnyWritePermission)
  }

  var body: some View {
    let state = coordinator.dashboardState
    let lastSuccess = coordinator.dashboardLastSuccess
    let recent = coordinator.recentSyncs
    let calendar = localCalendar
    TimelineView(.explicit(transitionDates(lastSuccess: lastSuccess, state: state, runs: recent))) { context in
      let now = max(context.date, .now)
      if let issue = services.credentialStore.readIssue {
        TandemSignInUnavailableView(issue: issue)
          .navigationTitle("Sync")
      } else if let step = setupStep(lastSuccess: lastSuccess, state: state) {
        setupScreen(step, state: state, now: now)
      } else {
        homeScreen(state: state, lastSuccess: lastSuccess,
                   runs: recent.filter { syncHistoryRange.includes($0.date, relativeTo: now, calendar: calendar) },
                   now: now)
      }
    }
    .navigationDestination(for: SyncDestination.self) { destination in
      switch destination {
      case .reconnect: TandemCredentialForm(screen: .syncRecovery)
      case .connect:
        let available = setupStep(lastSuccess: lastSuccess, state: state) ?? .tandem
        TandemCredentialForm(setupProgress: setupProgress(for: .tandem, available: available))
      case .health: HealthAccessView()
      case .concentration: InsulinConcentrationView(conversion: SyncDestination.insulinConversion)
      case .insulinConversion: InsulinConversionExplanation()
      case .details(let id): SyncDetailsView(id: id)
      }
    }
    .onAppear { services.healthKitService.refreshAuthorizationStatus() }
    .onChange(of: services.syncMetadataStore.metadata.historyScopeID) { reviewedSetupStep = nil }
  }

  // MARK: Home

  private func homeScreen(state: SyncOperationState, lastSuccess: Date?, runs: [RecentSync], now: Date) -> some View {
    let health = HealthAccessSummary(services.healthKitService.writePermissions)
    let nothingSavedYet = lastSuccess != nil && !services.syncMetadataStore.metadata.hasSavedRecords
    let status = SyncHomeStatus.make(state: state, lastSuccess: lastSuccess, health: health, now: now, calendar: localCalendar,
                                     nothingSavedYet: nothingSavedYet ? services.syncMetadataStore.metadata.initialImportRange : nil)
    let historyForm = Form {
      statusSection(status, health: health)
      historyContent(runs, lastSuccess: lastSuccess, nothingSavedYet: nothingSavedYet, now: now)
    }
    return Group {
      if layout.arrangement == .twoPane {
        TwoPaneContainer {
          Form { statusSection(status, health: health) }
        } trailing: {
          Form { historyContent(runs, lastSuccess: lastSuccess, nothingSavedYet: nothingSavedYet, now: now) }
        }
      } else if pinsSyncAction {
        historyForm
          .safeAreaBar(edge: .top, spacing: 0) {
            HStack {
              Spacer()
              syncNowButton(now: now, state: state)
            }
            .padding(.horizontal, LayoutMetrics.gutter)
            .padding(.vertical, 4)
          }
      } else {
        historyForm
      }
    }
    .navigationTitle("Sync")
    .toolbarTitleDisplayMode(usesInlineTitle ? .inline : .large)
    .toolbar {
      if !pinsSyncAction {
        ToolbarItem(placement: .topBarTrailing) { syncNowButton(now: now, state: state) }
      }
    }
  }

  @ViewBuilder
  private func statusSection(_ status: SyncHomeStatus?, health: HealthAccessSummary) -> some View {
    if services.insulinConcentrationStore.concentration == nil {
      Section {
        SetupNotice(tone: .warning, title: String(localized: "Syncing is paused"),
                    message: String(localized: "PumpSync couldn’t read your saved insulin concentration."))
        NavigationLink("Choose insulin concentration", value: SyncDestination.concentration)
          .accessibilityIdentifier("ReviewConcentration")
      }
    } else if let status {
      Section {
        SyncStatusCard(status: status, dependencies: status.showsDependencies ? dependencies(for: status, health: health) : [])
        if let action = status.action {
          Button(actionTitle(action)) { perform(action) }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("SyncStatusAction")
        }
      }
    }
  }

  @ViewBuilder
  private func historyContent(_ runs: [RecentSync], lastSuccess: Date?, nothingSavedYet: Bool, now: Date) -> some View {
    if lastSuccess != nil || layout.arrangement == .twoPane {
      let placeholder = lastSuccess == nil || (nothingSavedYet && runs.allSatisfy(\.isNothingNew))
      SyncHistorySections(runs: runs, calendar: localCalendar, now: now, showsPlaceholder: placeholder,
                          syncHistoryRange: $syncHistoryRange)
    }
  }

  private func syncNowButton(now: Date, state: SyncOperationState) -> some View {
    let isDisabled = isSyncDisabled(state: state, now: now)
    // The label stays "Sync now" so the control never changes width; the status card shows progress.
    return Button { coordinator.startManualSync() } label: {
      Text("Sync now")
        .fontWeight(.semibold)
        .foregroundStyle(isDisabled ? Color.secondary : Color.white)
        .fixedSize()
    }
    .buttonStyle(.glassProminent)
    .tint(Color("ProminentActionColor"))
    .disabled(isDisabled)
    .accessibilityIdentifier("SyncNowButton")
  }

  private func dependencies(for status: SyncHomeStatus, health: HealthAccessSummary) -> [SyncDependency] {
    guard let concentration = services.insulinConcentrationStore.concentration else { return [] }
    let region = services.credentialStore.region.map { " · " + $0.rawValue.uppercased() } ?? ""
    return [
      SyncDependency(id: "tandem", title: String(localized: "Tandem") + region, systemImage: "checkmark.circle.fill",
                         needsAttention: status.tandemNeedsAttention),
      SyncDependency(id: "health", title: health.statusTitle, systemImage: "checkmark.circle.fill",
                         needsAttention: health != .allowed),
      SyncDependency(id: "concentration", title: concentration.title,
                         systemImage: "drop.fill", needsAttention: false)
    ]
  }

  // MARK: Setup

  enum SetupStep: Int, CaseIterable { case tandem = 1, health, concentration, history }

  private func setupStep(lastSuccess: Date?, state: SyncOperationState) -> SetupStep? {
    if case .running = state { return nil }
    return Self.setupStep(hasSynced: lastSuccess != nil,
                          hasValidatedCredentials: services.credentialStore.hasValidatedCredentials,
                          hasAnyHealthWritePermission: services.healthKitService.hasAnyWritePermission,
                          isConcentrationConfirmed: services.insulinConcentrationStore.isConfirmed)
  }

  /// The setup step still to do before the first import, or nil once setup is done.
  static func setupStep(hasSynced: Bool, hasValidatedCredentials: Bool, hasAnyHealthWritePermission: Bool,
                        isConcentrationConfirmed: Bool) -> SetupStep? {
    guard !hasSynced else { return nil }
    if !hasValidatedCredentials { return .tandem }
    if !hasAnyHealthWritePermission { return .health }
    // The concentration multiplies every insulin amount, so it is set before anything is imported.
    if !isConcentrationConfirmed { return .concentration }
    return .history
  }

  @ViewBuilder
  private func setupScreen(_ available: SetupStep, state: SyncOperationState, now: Date) -> some View {
    let step = reviewedSetupStep.flatMap { $0.rawValue <= available.rawValue ? $0 : nil } ?? available
    let progress = setupProgress(for: step, available: available)
    Group {
      switch step {
      case .tandem:
        if services.credentialStore.hasStoredCredentials {
          SetupReconnectScreen(progress: progress, message: setupMessage) { navigate(.reconnect) }
        } else {
          SetupWelcomeScreen { navigate(.connect) }
        }
      case .health:
        SetupHealthScreen(progress: progress)
      case .concentration:
        SetupConcentrationScreen(progress: progress, showConversion: { navigate(.insulinConversion) },
                                 finish: { reviewedSetupStep = nil })
      case .history:
        SetupHistoryScreen(progress: progress, state: state, now: now,
                           isStartDisabled: isSyncDisabled(state: state, now: now))
      }
    }
    // Each setup screen leads with its own step indicator and title. The tab bar stays so the
    // privacy policy and diagnostics in Settings remain reachable before setup finishes.
    .toolbar(.hidden, for: .navigationBar)
    // Without a navigation bar, the form scrolls under the clock. Extend its
    // background into just the top inset, leaving both bottom bars unobstructed.
    .overlay(alignment: .top) {
      Color.groupedBackground
        .ignoresSafeArea(edges: .top)
        .frame(height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  private func setupProgress(for step: SetupStep, available: SetupStep) -> SetupStepIndicator {
    SetupStepIndicator(current: step, available: available) { selected in
      if selected == .tandem {
        navigate(.connect)
      } else {
        reviewedSetupStep = selected == available ? nil : selected
      }
    }
  }

  // MARK: Shared

  private var localCalendar: Calendar {
    var calendar = calendar
    calendar.timeZone = timeZone
    return calendar
  }

  private func transitionDates(lastSuccess: Date?, state: SyncOperationState, runs: [RecentSync]) -> [Date] {
    let calendar = localCalendar
    var dates = Set(runs.compactMap { syncHistoryRange.expiration(for: $0.date, calendar: calendar) })
    dates.insert(.distantPast)
    if case .failed(let failure) = state, let deadline = failure.retryAfter { dates.insert(deadline) }
    if let lastSuccess {
      dates.insert(lastSuccess.addingTimeInterval(AppConstants.staleNoticeInterval))
      // Keep "Last synced 5 hours ago" current once the notice shows.
      var next = lastSuccess.addingTimeInterval(AppConstants.staleNoticeInterval)
      for _ in 0..<24 {
        next = next.addingTimeInterval(60 * 60)
        dates.insert(next)
      }
    }
    if let nextDay = calendar.dateInterval(of: .day, for: .now)?.end {
      dates.insert(nextDay)
      // All relative labels become absolute within two day boundaries.
      if let followingDay = calendar.date(byAdding: .day, value: 1, to: nextDay) { dates.insert(followingDay) }
    }
    return dates.sorted()
  }

  private func isSyncDisabled(state: SyncOperationState, now: Date) -> Bool {
    services.insulinConcentrationStore.concentration == nil || coordinator.hasActiveSyncExecution || !state.permitsManualSync(at: now)
  }

  private func actionTitle(_ action: SyncHomeStatus.Action) -> LocalizedStringKey {
    switch action {
    case .reconnect: "Reconnect to Tandem"
    case .reviewHealth: "Review Apple Health access"
    }
  }

  private func perform(_ action: SyncHomeStatus.Action) {
    switch action {
    case .reconnect: navigate(.reconnect)
    case .reviewHealth: navigate(.health)
    }
  }

  static func readinessMessage(hasValidatedCredentials: Bool, hasAnyHealthWritePermission: Bool) -> String? {
    if !hasValidatedCredentials { return String(localized: "Sign in to your Tandem account to sync your pump history.") }
    if !hasAnyHealthWritePermission { return String(localized: "Enable at least one Apple Health write permission before syncing.") }
    return nil
  }
}
