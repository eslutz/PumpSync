import SwiftUI

enum SyncDestination: Hashable { case account, health, details(RecentSync.ID) }

struct SyncView: View {
  @Environment(AppServices.self) private var services
  @Environment(\.calendar) private var calendar
  @Environment(\.timeZone) private var timeZone
  @AppStorage(SyncHistoryRange.preferenceKey) private var syncHistoryRange = SyncHistoryRange.defaultRange
  @State private var isRequestingHealthAccess = false
  let navigate: (SyncDestination) -> Void
  let maximumContentWidth: CGFloat

  private var coordinator: SyncCoordinator { services.syncCoordinator }
  private var setupMessage: String? {
    Self.readinessMessage(needsReconnect: services.credentialStore.needsDirectReconnect,
                          hasValidatedCredentials: services.credentialStore.hasValidatedCredentials,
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
      case .health: HealthAccessView()
      case .details(let id): SyncDetailsView(id: id)
      }
    }
    .onAppear { services.healthKitService.refreshAuthorizationStatus() }
  }

  // MARK: Home

  private func homeScreen(state: SyncOperationState, lastSuccess: Date?, runs: [RecentSync], now: Date) -> some View {
    let health = HealthAccessSummary(services.healthKitService.writePermissions)
    let status = SyncHomeStatus.make(state: state, lastSuccess: lastSuccess, health: health, now: now, calendar: localCalendar)
    return Form {
      if let status {
        Section {
          SyncStatusCard(status: status, chips: chips(for: status, health: health))
          if let action = status.action {
            Button(actionTitle(action)) { perform(action) }
              .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
              .accessibilityIdentifier("SyncStatusAction")
          }
        }
      }
      if lastSuccess != nil {
        historySections(runs, now: now)
      }
    }
    .navigationTitle("Sync")
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) { syncNowButton(now: now, state: state) }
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

  private var historyHeader: some View {
    HStack(alignment: .firstTextBaseline) {
      Text("History")
        .font(.title3.weight(.semibold))
        .foregroundStyle(.primary)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("RecentSyncsHeading")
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

  enum SetupStep: Int { case tandem = 1, health, history }

  private func setupStep(lastSuccess: Date?, state: SyncOperationState) -> SetupStep? {
    guard lastSuccess == nil else { return nil }
    if case .running = state { return nil }
    if !services.credentialStore.hasValidatedCredentials { return .tandem }
    if !services.healthKitService.hasAnyWritePermission { return .health }
    return .history
  }

  @ViewBuilder
  private func setupScreen(_ step: SetupStep, state: SyncOperationState, now: Date) -> some View {
    Form {
      if step == .tandem {
        Section {
          Text("Three steps to copy your pump’s insulin and carb records into Apple Health.")
            .foregroundStyle(Color.secondaryText)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        }
      }
      if case .failed(let failure) = state, step == .history,
         let status = SyncHomeStatus.make(state: .failed(failure), lastSuccess: nil, health: .allowed, now: now) {
        Section { SyncStatusCard(status: status) }
      }
      Section {
        SetupStepRow(number: 1, state: rowState(1, current: step),
                     title: step == .tandem ? tandemStepTitle : String(localized: "Tandem connected"),
                     detail: step == .tandem ? tandemStepDetail : connectedAccountDetail)
        SetupStepRow(number: 2, state: rowState(2, current: step),
                     title: step.rawValue > 2 ? String(localized: "Apple Health allowed") : String(localized: "Allow Apple Health"),
                     detail: step == .health
                       ? String(localized: "PumpSync only writes Insulin Delivery and Carbohydrates. It can’t read anything in Health.")
                       : nil)
        SetupStepRow(number: 3, state: rowState(3, current: step),
                     title: String(localized: "Choose history and import"),
                     detail: step == .history ? String(localized: "How far back should the first import go?") : nil)
      }
      if step == .tandem {
        Section {
          ImportedTypeRow(title: "Basal and bolus insulin", detail: "Saved as Insulin Delivery.", systemImage: "syringe")
          ImportedTypeRow(title: "Carbohydrates", detail: "Saved in grams.", systemImage: "fork.knife")
        } header: {
          SectionHeader("What PumpSync imports")
        }
      }
      if step == .history {
        Section {
          ForEach(InitialImportRange.allCases) { range in
            HistoryRangeRow(range: range, isSelected: services.syncMetadataStore.metadata.initialImportRange == range) {
              services.syncMetadataStore.setInitialImportRange(range)
            }
            .disabled(coordinator.hasActiveSyncExecution)
          }
        } footer: {
          Text("You choose this once. Later syncs bring in new records only.")
            .foregroundStyle(Color.secondaryText)
        }
      }
    }
    .navigationTitle("Set up PumpSync")
    .safeAreaInset(edge: .bottom, spacing: 0) {
      setupButton(step, state: state, now: now)
        .padding(.horizontal, 16)
        .frame(maxWidth: maximumContentWidth)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
    }
  }

  private var tandemStepTitle: String {
    services.credentialStore.hasStoredCredentials
      ? String(localized: "Reconnect your Tandem account") : String(localized: "Connect your Tandem account")
  }

  private var tandemStepDetail: String {
    if services.credentialStore.hasStoredCredentials, let setupMessage { return setupMessage }
    return String(localized: "Use your Tandem Source sign-in. It stays on this iPhone and is sent only to Tandem.")
  }

  private var connectedAccountDetail: String? {
    guard let username = services.credentialStore.redactedUsername else { return nil }
    guard let region = services.credentialStore.region else { return username }
    return "\(username) · \(region.title)"
  }

  private func rowState(_ number: Int, current: SetupStep) -> SetupStepRow.State {
    if number < current.rawValue { return .done }
    return number == current.rawValue ? .current : .upcoming
  }

  private func setupButton(_ step: SetupStep, state: SyncOperationState, now: Date) -> some View {
    let title: LocalizedStringKey = switch step {
    case .tandem: services.credentialStore.hasStoredCredentials ? "Reconnect to Tandem" : "Connect to Tandem"
    case .health: "Allow Apple Health access"
    case .history: "Start syncing"
    }
    return Button {
      switch step {
      case .tandem: navigate(.account)
      case .health: allowHealthAccess()
      case .history: coordinator.startManualSync()
      }
    } label: {
      Text(title)
        .fontWeight(.semibold)
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(.glassProminent)
    .tint(Color("ProminentActionColor"))
    .controlSize(.large)
    .frame(minHeight: 44)
    .disabled(step == .history ? isSyncDisabled(state: state, now: now) : isRequestingHealthAccess)
    .accessibilityIdentifier("SyncNowButton")
  }

  /// Ask once from here; after a decision, iOS only lets people change access in the Health app.
  private func allowHealthAccess() {
    guard services.healthKitService.writePermissions.contains(where: { $0.status == .notDetermined }) else {
      navigate(.health)
      return
    }
    isRequestingHealthAccess = true
    Task {
      await services.healthKitService.manageWriteAccess()
      isRequestingHealthAccess = false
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

  static func readinessMessage(needsReconnect: Bool, hasValidatedCredentials: Bool,
                               hasAnyHealthWritePermission: Bool) -> String? {
    if needsReconnect { return String(localized: "Reconnect your saved account to sync directly with Tandem.") }
    if !hasValidatedCredentials { return String(localized: "Sign in to your Tandem account to sync your pump history.") }
    if !hasAnyHealthWritePermission { return String(localized: "Enable at least one Apple Health write permission before syncing.") }
    return nil
  }
}

// MARK: - Setup rows

private struct SetupStepRow: View {
  enum State { case done, current, upcoming }
  let number: Int
  let state: State
  let title: String
  let detail: String?

  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      marker
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .fontWeight(.semibold)
          .foregroundStyle(state == .upcoming ? Color.secondaryText : Color.primary)
        if let detail {
          Text(detail)
            .font(.subheadline)
            .foregroundStyle(Color.secondaryText)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(Text("Step \(number), \(title)"))
    .accessibilityValue(accessibilityValue)
    .accessibilityIdentifier("SetupStep\(number)")
  }

  private var accessibilityValue: Text {
    switch state {
    case .done: Text("Done")
    case .current: Text(detail ?? "")
    case .upcoming: Text("Not started")
    }
  }

  @ViewBuilder
  private var marker: some View {
    switch state {
    case .done:
      Image(systemName: "checkmark.circle.fill")
        .font(.title2)
        .foregroundStyle(Color.statusPositive)
    case .current:
      Image(systemName: "\(number).circle.fill")
        .font(.title2)
        .foregroundStyle(Color.accentColor)
    case .upcoming:
      Image(systemName: "\(number).circle")
        .font(.title2)
        .foregroundStyle(Color.secondaryText)
    }
  }
}

private struct ImportedTypeRow: View {
  let title: LocalizedStringKey
  let detail: LocalizedStringKey
  let systemImage: String

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).fontWeight(.semibold)
        Text(detail)
      }
      .fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: systemImage).foregroundStyle(.tint)
    }
    .accessibilityElement(children: .combine)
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
    case .quiet(let runs): String(localized: "\(runs.count) checks, nothing new")
    }
  }

  private var subtitle: String? {
    if case .run(let run) = entry { return run.retrievalSummary }
    return nil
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
