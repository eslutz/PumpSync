import SwiftUI

enum SyncDestination: Hashable { case account, connect, health, insulinConversion, details(RecentSync.ID) }

struct SyncView: View {
  @Environment(AppServices.self) private var services
  @Environment(\.calendar) private var calendar
  @Environment(\.timeZone) private var timeZone
  @AppStorage(SyncHistoryRange.preferenceKey) private var syncHistoryRange = SyncHistoryRange.defaultRange
  @Environment(\.adaptiveLayout) private var layout
  @State private var navigationBarReset = NavigationBarReset.idle
  @State private var navigationBarResetID = 0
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
    let lastSuccess = coordinator.dashboardHistory?.lastSuccess
    let recent = coordinator.recentSyncs
    TimelineView(.explicit(transitionDates(lastSuccess: lastSuccess, state: state, runs: recent))) { context in
      let now = max(context.date, .now)
      if let step = setupStep(lastSuccess: lastSuccess, state: state) {
        setupScreen(step, state: state, now: now)
      } else {
        homeScreen(state: effectiveState(state, lastSuccess: lastSuccess), lastSuccess: lastSuccess,
                   runs: recent.filter { syncHistoryRange.includes($0.date, relativeTo: now, calendar: localCalendar) },
                   now: now)
      }
    }
    .navigationDestination(for: SyncDestination.self) { destination in
      switch destination {
      case .account: TandemCredentialForm()
      case .connect: TandemCredentialForm(isSetup: true)
      case .health: HealthAccessView()
      case .insulinConversion: InsulinConversionExplanation()
      case .details(let id): SyncDetailsView(id: id)
      }
    }
    .onAppear { services.healthKitService.refreshAuthorizationStatus() }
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
      if navigationBarReset != .idle {
        Color.groupedBackground.ignoresSafeArea()
      } else if layout.arrangement == .twoPane {
        TwoPaneContainer {
          Form { statusSection(status, health: health) }
        } trailing: {
          Form { historyContent(runs, lastSuccess: lastSuccess, nothingSavedYet: nothingSavedYet, now: now) }
        }
      } else if pinsSyncAction {
        VStack(spacing: 0) {
          HStack {
            Spacer()
            syncNowButton(now: now, state: state)
          }
          .padding(.horizontal, LayoutMetrics.gutter)
          .padding(.vertical, 4)
          .background(.bar)
          historyForm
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
    .toolbarVisibility(navigationBarReset == .hidden ? .hidden : .automatic, for: .navigationBar)
    .onChange(of: usesInlineTitle) { _, _ in
      navigationBarReset = .hidden
      navigationBarResetID += 1
    }
    .task(id: navigationBarResetID) {
      // Each step needs a layout pass of its own, so the steps are a few frames apart.
      while navigationBarReset != .idle {
        do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        navigationBarReset = navigationBarReset == .hidden ? .shown : .idle
      }
    }
  }

  /// Puts the navigation bar back in step when the home changes its title mode.
  ///
  /// The bar keeps the height it had when the mode changed: leaving two panes, the large title stays collapsed until
  /// the list is pulled down, and entering two panes, the left pane keeps the large title's top inset. So the bar is
  /// hidden and shown again, which lays it out afresh, and the lists are created only after that, under the settled
  /// bar.
  private enum NavigationBarReset { case idle, hidden, shown }

  @ViewBuilder
  private func statusSection(_ status: SyncHomeStatus?, health: HealthAccessSummary) -> some View {
    if let status {
      Section {
        SyncStatusCard(status: status, chips: status.showsDependencies ? chips(for: status, health: health) : [])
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
    // Two panes also show the placeholder before the first sync finishes, so History isn't an empty pane.
    if nothingSavedYet || (lastSuccess == nil && layout.arrangement == .twoPane) {
      Section {
        EmptyHistory()
      } header: {
        historyTitle
      }
    } else if lastSuccess != nil {
      historySections(runs, now: now)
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

  /// Account or Apple Health problems that appear after the first sync still need naming on the card.
  private func effectiveState(_ state: SyncOperationState, lastSuccess: Date?) -> SyncOperationState {
    if case .running = state { return state }
    if case .failed = state { return state }
    guard lastSuccess != nil else { return state }
    if !services.credentialStore.hasValidatedCredentials {
      return .failed(SyncFailure(message: setupMessage ?? "", recovery: .account))
    }
    if !services.healthKitService.hasAnyWritePermission {
      return .failed(SyncFailure(message: setupMessage ?? "", recovery: .health))
    }
    return state
  }

  private func chips(for status: SyncHomeStatus, health: HealthAccessSummary) -> [SyncDependencyChip] {
    let region = services.credentialStore.region.map { " · " + $0.rawValue.uppercased() } ?? ""
    return [
      SyncDependencyChip(id: "tandem", title: String(localized: "Tandem") + region, systemImage: "checkmark.circle.fill",
                         needsAttention: status.tandemNeedsAttention),
      SyncDependencyChip(id: "health", title: health.chipTitle, systemImage: "checkmark.circle.fill",
                         needsAttention: !health.isFullyAllowed),
      SyncDependencyChip(id: "concentration", title: services.insulinConcentrationStore.concentration.title,
                         systemImage: "drop.fill", needsAttention: false)
    ]
  }

  @ViewBuilder
  private func historySections(_ runs: [RecentSync], now: Date) -> some View {
    let calendar = localCalendar
    let days = RecentSyncDay.groups(for: runs, calendar: calendar)
    if days.isEmpty {
      Section {
        Text("No syncs in this period.")
          .foregroundStyle(Color.secondaryText)
      } header: {
        historyHeader
      }
    }
    let rowIndices = Dictionary(uniqueKeysWithValues: days.flatMap(\.entries).enumerated().map { ($0.element.id, $0.offset) })
    ForEach(days) { day in
      Section {
        ForEach(day.entries) { entry in
          NavigationLink(value: SyncDestination.details(entry.newest.id)) {
            RecentSyncRow(entry: entry)
          }
          .accessibilityIdentifier("RecentSyncRow\(rowIndices[entry.id] ?? 0)")
        }
      } header: {
        VStack(alignment: .leading, spacing: 4) {
          if day.id == days.first?.id { historyHeader }
          Text(day.title(now: now, calendar: calendar))
            .foregroundStyle(Color.secondaryText)
            .accessibilityAddTraits(.isHeader)
        }
      }
    }
  }

  private var historyTitle: some View {
    Text("History")
      .font(.title3.weight(.semibold))
      .foregroundStyle(.primary)
      .textCase(nil)
      .accessibilityAddTraits(.isHeader)
      .accessibilityIdentifier("RecentSyncsHeading")
  }

  private var historyHeader: some View {
    HStack(alignment: .firstTextBaseline) {
      historyTitle
      Spacer(minLength: 8)
      Menu {
        Picker("Show history for", selection: $syncHistoryRange) {
          ForEach(SyncHistoryRange.allCases, id: \.self) { range in Text(range.title).tag(range) }
        }
      } label: {
        HStack(spacing: 4) {
          Text(syncHistoryRange.title)
          Image(systemName: "chevron.up.chevron.down").imageScale(.small)
        }
        .font(.subheadline)
        .frame(minHeight: 44)
      }
      .accessibilityLabel("Show history for")
      .accessibilityValue(Text(syncHistoryRange.title))
      .accessibilityIdentifier("HistoryRangeMenu")
    }
    .textCase(nil)
    .padding(.bottom, 4)
  }

  // MARK: Setup

  enum SetupStep: Int { case tandem = 1, health, concentration, history }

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
  private func setupScreen(_ step: SetupStep, state: SyncOperationState, now: Date) -> some View {
    Group {
      switch step {
      case .tandem:
        if services.credentialStore.hasStoredCredentials {
          SetupReconnectScreen(message: setupMessage) { navigate(.account) }
        } else {
          SetupWelcomeScreen { navigate(.connect) }
        }
      case .health:
        SetupHealthScreen()
      case .concentration:
        SetupConcentrationScreen { navigate(.insulinConversion) }
      case .history:
        SetupHistoryScreen(state: state, now: now, isStartDisabled: isSyncDisabled(state: state, now: now))
      }
    }
    // Each setup screen leads with its own step indicator and title. The tab bar stays so the
    // privacy policy and diagnostics in Settings remain reachable before setup finishes.
    .toolbar(.hidden, for: .navigationBar)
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
    if coordinator.isSyncing || coordinator.hasActiveSyncExecution { return true }
    if case .failed(let failure) = state, let until = failure.retryAfter { return until > now }
    return false
  }

  private func actionTitle(_ action: SyncHomeStatus.Action) -> LocalizedStringKey {
    switch action {
    case .reconnect: "Reconnect to Tandem"
    case .reviewHealth: "Review Apple Health access"
    }
  }

  private func perform(_ action: SyncHomeStatus.Action) {
    switch action {
    case .reconnect: navigate(.account)
    case .reviewHealth: navigate(.health)
    }
  }

  static func readinessMessage(hasValidatedCredentials: Bool, hasAnyHealthWritePermission: Bool) -> String? {
    if !hasValidatedCredentials { return String(localized: "Sign in to your Tandem account to sync your pump history.") }
    if !hasAnyHealthWritePermission { return String(localized: "Enable at least one Apple Health write permission before syncing.") }
    return nil
  }
}

// MARK: - Setup screens

private struct SetupWelcomeScreen: View {
  let getStarted: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 72

  var body: some View {
    SetupStepLayout(headerTopPadding: 8) {
      VStack(alignment: .leading, spacing: 14) {
        Image(systemName: "arrow.triangle.2.circlepath")
          .font(.largeTitle.weight(.semibold))
          .foregroundStyle(.white)
          .frame(width: iconSize, height: iconSize)
          .background(Color("ProminentActionColor"),
                      in: RoundedRectangle(cornerRadius: iconSize * 0.22, style: .continuous))
          .accessibilityHidden(true)
        Text("Welcome to PumpSync")
          .font(.largeTitle.bold())
          .accessibilityAddTraits(.isHeader)
          .accessibilityIdentifier("SetupTitle")
        Text("Copy your Tandem pump’s records into Apple Health, so they sit beside the rest of your health data.")
          .foregroundStyle(Color.secondaryText)
      }
      .fixedSize(horizontal: false, vertical: true)
    } content: {
      Section {
        VStack(alignment: .leading, spacing: 12) {
          bareHeader("What comes across")
          ImportedTypes()
        }
        .setupBareRow()
      }
      Section {
        VStack(alignment: .leading, spacing: 12) {
          bareHeader("Setup takes four steps")
          SetupStepIndicator(current: nil)
        }
        .setupBareRow()
      }
      // At accessibility sizes the note scrolls with the content so the pinned area stays small.
      if dynamicTypeSize.isAccessibilitySize {
        Section { privacyNote.setupBareRow() }
      }
    } actions: {
      if !dynamicTypeSize.isAccessibilitySize { privacyNote }
      SetupPrimaryButton(title: String(localized: "Get started"), action: getStarted)
        .accessibilityIdentifier("GetStartedButton")
    }
    .listSectionSpacing(.compact)
  }

  private var privacyNote: some View {
    Label(DeviceCopy.signInStaysOnDevice(DeviceCopy.current), systemImage: "lock")
      .font(.footnote)
      .foregroundStyle(Color.secondaryText)
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
  }

  private func bareHeader(_ title: LocalizedStringKey) -> some View {
    Text(title)
      .font(.footnote)
      .foregroundStyle(Color.secondaryText)
      .accessibilityAddTraits(.isHeader)
  }
}

/// What PumpSync copies, side by side, or stacked at accessibility text sizes.
private struct ImportedTypes: View {
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 40

  var body: some View {
    let layout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
      : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
    layout {
      item("Insulin", detail: "Basal and bolus, as Insulin Delivery", systemImage: "syringe")
      item("Carbohydrates", detail: "Saved in grams", systemImage: "fork.knife")
    }
    .padding(.vertical, 4)
  }

  private func item(_ title: LocalizedStringKey, detail: LocalizedStringKey, systemImage: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Image(systemName: systemImage)
        .foregroundStyle(.tint)
        .frame(width: iconSize, height: iconSize)
        .background(Color.accentColor.opacity(0.12), in: Circle())
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.headline)
        Text(detail).font(.subheadline).foregroundStyle(Color.secondaryText)
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

/// A saved sign-in that Tandem no longer accepts must reconnect before setup continues.
private struct SetupReconnectScreen: View {
  let message: String?
  let reconnect: () -> Void

  var body: some View {
    SetupStepLayout {
      VStack(alignment: .leading, spacing: 24) {
        SetupStepIndicator(current: 1)
        SetupHeader(systemImage: "person", title: String(localized: "Reconnect your Tandem account"),
                    subtitle: message ?? String(localized: "Sign in with the account you use for Tandem Source."))
      }
    } content: {
    } actions: {
      SetupPrimaryButton(title: String(localized: "Reconnect to Tandem"), action: reconnect)
        .accessibilityIdentifier("ReconnectTandemButton")
    }
  }
}

private struct SetupHealthScreen: View {
  @Environment(AppServices.self) private var services
  @Environment(\.openURL) private var openURL
  @Environment(\.scenePhase) private var scenePhase
  @State private var isRequestingAccess = false

  /// iOS asks once; after a decision only the Health app can change access.
  private var canAsk: Bool {
    services.healthKitService.writePermissions.contains { $0.status == .notDetermined }
  }

  static let healthAppSteps = [
    String(localized: "Tap your picture, then Apps."),
    String(localized: "Tap PumpSync."),
    String(localized: "Turn on Insulin Delivery and Carbohydrates.")
  ]

  var body: some View {
    SetupStepLayout {
      VStack(alignment: .leading, spacing: 24) {
        SetupStepIndicator(current: 2)
        SetupHeader(systemImage: "heart", title: String(localized: "Allow Apple Health"),
                    subtitle: String(localized: "PumpSync needs permission to save your pump records in Apple Health."))
      }
    } content: {
      if canAsk {
        if let username = services.credentialStore.redactedUsername {
          Section {
            Label {
              Text("Tandem connected as \(username)")
                .font(.subheadline)
                .foregroundStyle(Color.secondaryText)
            } icon: {
              Image(systemName: "checkmark").foregroundStyle(Color.statusPositive)
            }
            .setupBareRow()
            .accessibilityIdentifier("SetupConnectedAccount")
          }
          .listSectionSpacing(.compact)
        }
        Section {
          LabeledContent("Writes") { Text("Insulin Delivery, Carbohydrates").foregroundStyle(.primary) }
          LabeledContent("Reads") { Text("Nothing").foregroundStyle(.primary) }
        } footer: {
          Text(DeviceCopy.healthConfirmation(DeviceCopy.current))
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
      } else {
        Section {
          SetupNotice(tone: .warning, title: String(localized: "Apple Health access is off"),
                      message: String(localized: "PumpSync can’t save anything until Insulin Delivery or Carbohydrates is turned on."))
        }
        Section {
          ForEach(Array(Self.healthAppSteps.enumerated()), id: \.offset) { index, step in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
              Image(systemName: "\(index + 1).circle.fill")
                .font(.title3)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
              Text(step)
                .fixedSize(horizontal: false, vertical: true)
            }
            .listRowSeparator(.hidden)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Step \(index + 1). \(step)"))
          }
        } header: {
          SectionHeader("Turn it on in the Health app")
        }
        Section {
          Button("Check again") { services.healthKitService.refreshAuthorizationStatus() }
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity, minHeight: 44)
            .setupBareRow()
            .accessibilityIdentifier("CheckHealthAccessAgain")
        }
        .listSectionSpacing(.compact)
      }
    } actions: {
      if canAsk {
        SetupPrimaryButton(title: String(localized: "Allow Apple Health access"), isWorking: isRequestingAccess) {
          isRequestingAccess = true
          Task {
            await services.healthKitService.manageWriteAccess()
            isRequestingAccess = false
          }
        }
        .disabled(isRequestingAccess)
        .accessibilityIdentifier("AllowHealthAccessButton")
      } else {
        SetupPrimaryButton(title: String(localized: "Open Health app")) { openURL(AppConstants.healthAppURL) }
          .accessibilityIdentifier("OpenHealthApp")
      }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { services.healthKitService.refreshAuthorizationStatus() }
    }
  }
}

private struct SetupConcentrationScreen: View {
  @Environment(AppServices.self) private var services
  @State private var selection: InsulinConcentration?
  @State private var pendingConcentration: InsulinConcentration?
  let showConversion: () -> Void

  private var current: InsulinConcentration { selection ?? services.insulinConcentrationStore.concentration }

  var body: some View {
    SetupStepLayout {
      VStack(alignment: .leading, spacing: 24) {
        SetupStepIndicator(current: 3)
        SetupHeader(systemImage: "drop", title: String(localized: "Insulin concentration"),
                    subtitle: String(localized: "Choose the insulin in your pump, so the amounts saved in Apple Health are right."))
      }
    } content: {
      Section {
        ForEach(InsulinConcentration.allCases) { choice in
          InsulinConcentrationRow(concentration: choice, isSelected: choice == current) { choose(choice) }
            // Anchored to the row, so in regular width the popover points at the choice being confirmed.
            .confirmationDialog(
              InsulinConcentrationPresentation.setupConfirmationTitle(for: choice),
              isPresented: Binding(get: { pendingConcentration == choice },
                                   set: { if !$0 { pendingConcentration = nil } }),
              titleVisibility: .visible
            ) {
              Button("Use \(choice.title)") { selection = choice }
              Button("Cancel", role: .cancel) {}
            } message: {
              Text(InsulinConcentrationPresentation.confirmationMessage(for: choice))
            }
        }
      } header: {
        SectionHeader("Concentration in your pump")
      } footer: {
        Text("Not sure? Check your insulin box or prescription. You can change this later in Settings.")
          .foregroundStyle(Color.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      Section {
        Button(action: showConversion) {
          Label {
            Text("How insulin conversion works")
              .fixedSize(horizontal: false, vertical: true)
          } icon: {
            Image(systemName: "info.circle")
          }
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .setupBareRow()
        .accessibilityIdentifier("InsulinConversionLink")
      }
      .listSectionSpacing(.compact)
    } actions: {
      SetupPrimaryButton(title: String(localized: "Continue")) { services.insulinConcentrationStore.confirm(current) }
        .accessibilityIdentifier("ConfirmConcentrationButton")
    }
  }

  /// As in Settings, a non-standard value multiplies every dose, so it needs a second look.
  private func choose(_ choice: InsulinConcentration) {
    guard choice != current else { return }
    if choice == .u100 { selection = choice } else { pendingConcentration = choice }
  }
}

private struct SetupHistoryScreen: View {
  @Environment(AppServices.self) private var services
  let state: SyncOperationState
  let now: Date
  let isStartDisabled: Bool

  var body: some View {
    SetupStepLayout {
      VStack(alignment: .leading, spacing: 24) {
        SetupStepIndicator(current: 4)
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
      } footer: {
        Text("You choose this once. Later syncs bring in new records only.")
          .foregroundStyle(Color.secondaryText)
      }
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
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier("HistoryRange-\(range.rawValue)")
  }
}

// MARK: - History

private struct RecentSyncRow: View {
  let entry: RecentSyncEntry
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let layout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
    HStack(alignment: .center, spacing: 12) {
      Image(systemName: icon.name)
        .font(.title3)
        .foregroundStyle(icon.color)
        .frame(width: 28)
        .accessibilityHidden(true)
      layout {
        VStack(alignment: .leading, spacing: 2) {
          Text(title).fontWeight(.semibold)
          if let subtitle {
            Text(subtitle)
              .font(.footnote)
              .foregroundStyle(Color.secondaryText)
          }
        }
        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
        Text(time)
          .font(.subheadline)
          .foregroundStyle(Color.secondaryText)
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.vertical, 4)
    .frame(minHeight: 44)
    .accessibilityElement(children: .combine)
  }

  private var title: String {
    switch entry {
    case .run(let run): run.summary
    case .quiet: String(localized: "No new records")
    }
  }

  private var subtitle: String? {
    switch entry {
    case .run(let run): return run.failureSummary ?? run.retrievalSummary
    case .quiet(let runs):
      return String(AttributedString(localized: "^[\(runs.count, format: .number) check](inflect: true)").inflected().characters)
    }
  }

  private var time: String {
    switch entry {
    case .run(let run):
      return run.date.formatted(date: .omitted, time: .shortened)
    case .quiet(let runs):
      let oldest = runs[runs.count - 1].date
      return (oldest..<max(runs[0].date, oldest)).formatted(.interval.hour().minute())
    }
  }

  private var icon: (name: String, color: Color) {
    let run = entry.newest
    if case .quiet = entry { return ("minus.circle", .secondary) }
    switch run.outcome {
    case .completed:
      if (run.permissionSkipped ?? 0) > 0 { return ("exclamationmark.circle.fill", .statusWarning) }
      if (run.saved ?? 0) > 0 { return ("checkmark.circle.fill", .statusPositive) }
      return ("minus.circle", .secondary)
    case .failed, .interrupted, .blocked: return ("exclamationmark.triangle.fill", .statusNegative)
    case .skipped, .deferred: return ("clock", .secondary)
    case .canceled, .contextReplaced: return ("minus.circle", .secondary)
    }
  }
}

/// Shown until a sync saves records, in place of rows that would only say nothing was new.
private struct EmptyHistory: View {
  var body: some View {
    VStack(spacing: 4) {
      Text("No records yet")
        .fontWeight(.semibold)
      Text("Each sync that saves records to Apple Health shows up here.")
        .font(.subheadline)
        .foregroundStyle(Color.secondaryText)
    }
    .multilineTextAlignment(.center)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity)
    .padding(.vertical, 28)
    .padding(.horizontal, 16)
    .listRowBackground(
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .strokeBorder(Color.secondaryText.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
    )
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("EmptyHistory")
  }
}

// MARK: - Details

private struct SyncDetailsView: View {
  @Environment(AppServices.self) private var services
  let id: RecentSync.ID

  var body: some View {
    let runs = services.syncCoordinator.recentSyncs
    Form {
      if let run = runs.first(where: { $0.id == id }) {
        Section {
          VStack(alignment: .leading, spacing: 4) {
            Text(run.summary)
              .font(.title3.weight(.semibold))
              .accessibilityAddTraits(.isHeader)
            Text(subtitle(for: run))
              .font(.subheadline)
              .foregroundStyle(Color.secondaryText)
          }
          .fixedSize(horizontal: false, vertical: true)
          .padding(.vertical, 4)
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("SyncTrigger")
        }
        if run.outcome == .completed || run.returned != nil {
          Section {
            LabeledContent("Received from Tandem", value: run.returned?.formatted() ?? String(localized: "Not recorded"))
              .accessibilityIdentifier("SyncRecordsReceived")
            if let duplicates = run.duplicates {
              LabeledContent("Already in Apple Health", value: duplicates.formatted())
                .accessibilityIdentifier("SyncDuplicatesSkipped")
            }
            if let skipped = run.permissionSkipped, skipped > 0 {
              LabeledContent("Skipped, Apple Health access off", value: skipped.formatted())
            }
            LabeledContent("Saved to Apple Health", value: run.saved?.formatted() ?? String(localized: "Not recorded"))
              .accessibilityIdentifier("SyncSamplesSaved")
          } header: {
            SectionHeader("Records")
          }
        }
        if let window = run.retrievedWindow {
          Section {
            LabeledContent("From", value: window.start.formatted(date: .abbreviated, time: .shortened))
              .accessibilityIdentifier("SyncRetrievedFrom")
            LabeledContent("To", value: window.end.formatted(date: .abbreviated, time: .shortened))
              .accessibilityIdentifier("SyncRetrievedThrough")
          } header: {
            SectionHeader("Pump data covered")
          }
        }
      } else {
        ContentUnavailableView("Sync details unavailable", systemImage: "clock.badge.questionmark")
      }
    }
    .navigationTitle("Sync details")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func subtitle(for run: RecentSync) -> String {
    let date = SyncHomeStatus.relativeDateTime(run.date)
    let capitalized = date.prefix(1).capitalized + date.dropFirst()
    return [capitalized, run.triggerTitle].compactMap { $0 }.joined(separator: " · ")
  }
}
