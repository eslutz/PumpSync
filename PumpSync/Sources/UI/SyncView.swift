import SwiftUI

enum SyncDestination: Hashable { case account, health, details(RecentSync.ID) }

struct SyncView: View {
  @Environment(AppServices.self) private var services
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.calendar) private var calendar
  @Environment(\.timeZone) private var timeZone
  @AppStorage(SyncHistoryRange.preferenceKey) private var syncHistoryRange = SyncHistoryRange.defaultRange
  @State private var topActionHeight: CGFloat = 0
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
    let history = coordinator.dashboardHistory
    let recent = coordinator.recentSyncs
    TimelineView(.explicit(transitionDates(for: state, lastSuccess: history?.lastSuccess, runs: recent))) { context in
      let now = max(context.date, .now)
      let action = primaryAction(for: state)
      let status = status(for: state, action: action, now: now)
      let usesTopAction = history?.lastSuccess != nil && (action == .sync || action == .busy)
      let buttonProgress = usesTopAction && action == .busy ? status : nil
      let inlineStatus = buttonProgress == nil ? status : nil
      let showsStale = history?.lastSuccess.map { now.timeIntervalSince($0) >= AppConstants.staleNoticeInterval } ?? false

      Form {
        if inlineStatus != nil || showsStale {
          Section {
            if let inlineStatus { SyncInlineStatus(status: inlineStatus) }
            if showsStale {
              Label("Apple Health may be out of date.", systemImage: "clock.badge.exclamationmark")
                .accessibilityIdentifier("StaleSyncNotice")
            }
          }
        }

        if history?.lastSuccess == nil && (setupMessage == nil || coordinator.isSyncing) {
          rangeSection(history: history)
        }

        recentSyncSections(recent.filter { syncHistoryRange.includes($0.date, relativeTo: now, calendar: localCalendar) }, now: now)
      }
      // Keep history visible under the floating controls. The inset reserves
      // scroll room for the last row without applying a second edge blur.
      .scrollEdgeEffectHidden(true, for: .bottom)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        if !usesTopAction {
          bottomActionButton(action, state: state, now: now)
            .padding(.horizontal, 16)
            .frame(maxWidth: maximumContentWidth)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
      }
      .contentMargins(.top, usesTopAction ? topActionHeight : 0, for: .scrollContent)
      .overlay(alignment: .topTrailing) {
        if usesTopAction {
          topActionButton(action, progress: buttonProgress, state: state, now: now)
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topActionHeight = $0 }
        }
      }
    }
    .navigationTitle("Sync")
    .navigationDestination(for: SyncDestination.self) { destination in
      switch destination {
      case .account: TandemCredentialForm()
      case .health: HealthAccessView()
      case .details(let id): SyncDetailsView(id: id)
      }
    }
    .onAppear { services.healthKitService.refreshAuthorizationStatus() }
  }

  private func topActionButton(_ action: Action, progress: SyncStatusPresentation?,
                               state: SyncOperationState, now: Date) -> some View {
    let isSyncing = action == .busy
    return Button { perform(action) } label: {
      // Measure both labels so the pinned control and its scroll margin stay stable.
      ZStack {
        Text("Sync now")
          .opacity(isSyncing ? 0 : 1)
        HStack(spacing: 8) {
          if reduceMotion {
            Image(systemName: "arrow.triangle.2.circlepath")
          } else {
            ProgressView()
              .controlSize(.small)
              .tint(.white)
          }
          Text("Syncing")
        }
        .opacity(isSyncing ? 1 : 0)
      }
      .foregroundStyle(.white)
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .frame(minWidth: 44, minHeight: 44)
      .accessibilityHidden(true)
    }
    .buttonStyle(.glassProminent)
    .tint(Color("ProminentActionColor"))
    .disabled(isActionDisabled(state: state, now: now))
    .accessibilityLabel(Text(actionTitle(action)))
    .accessibilityValue(Text(verbatim: progress?.title ?? ""))
    .accessibilityHint(Text(verbatim: progress?.detail ?? ""))
    .accessibilityIdentifier("SyncNowButton")
  }

  private func bottomActionButton(_ action: Action, state: SyncOperationState, now: Date) -> some View {
    Button { perform(action) } label: {
      Text(actionTitle(action))
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(.glassProminent)
    .tint(Color("ProminentActionColor"))
    .controlSize(.large)
    .frame(minHeight: 44)
    .disabled(isActionDisabled(state: state, now: now))
    .accessibilityIdentifier("SyncNowButton")
  }

  private var localCalendar: Calendar {
    var calendar = calendar
    calendar.timeZone = timeZone
    return calendar
  }

  private func recentSyncSections(_ runs: [RecentSync], now: Date) -> some View {
    let calendar = localCalendar
    let days = RecentSyncDay.groups(for: runs, calendar: calendar)
    let rowIndices = Dictionary(uniqueKeysWithValues: runs.enumerated().map { ($0.element.id, $0.offset) })
    return ForEach(days) { day in
      Section {
        ForEach(day.runs) { run in
          NavigationLink(value: SyncDestination.details(run.id)) {
            RecentSyncRow(run: run, isNewest: run.id == runs.first?.id,
                          connectsAbove: run.id != day.runs.first?.id, connectsBelow: run.id != day.runs.last?.id)
          }
          .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
          .accessibilityIdentifier("RecentSyncRow\(rowIndices[run.id] ?? 0)")
        }
      } header: {
        VStack(alignment: .leading, spacing: 8) {
          if day.id == days.first?.id {
            Text("Recent syncs")
              .font(.title2.weight(.semibold))
              .foregroundStyle(Color.primary)
              .accessibilityAddTraits(.isHeader)
              .accessibilityIdentifier("RecentSyncsHeading")
          }
          Text(day.title(now: now, calendar: calendar))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.primary)
            .accessibilityAddTraits(.isHeader)
        }
        .textCase(nil)
      } footer: {
        if day.id == days.last?.id {
          // Let the final card scroll fully above the pinned action in compact height.
          Color.clear.frame(height: 16).accessibilityHidden(true)
        }
      }
    }
  }

  private func transitionDates(for state: SyncOperationState, lastSuccess: Date?, runs: [RecentSync]) -> [Date] {
    let calendar = localCalendar
    var dates = Set(runs.compactMap { syncHistoryRange.expiration(for: $0.date, calendar: calendar) })
    dates.insert(.distantPast)
    if case .running(let progress) = state, progress.trigger != .background {
      dates.insert(progress.startedAt.addingTimeInterval(3))
    }
    if case .failed(let failure) = state, let deadline = failure.retryAfter { dates.insert(deadline) }
    if let lastSuccess { dates.insert(lastSuccess.addingTimeInterval(AppConstants.staleNoticeInterval)) }
    if let nextDay = localCalendar.dateInterval(of: .day, for: .now)?.end {
      dates.insert(nextDay)
      // All relative labels become absolute within two day boundaries.
      if let followingDay = localCalendar.date(byAdding: .day, value: 1, to: nextDay) { dates.insert(followingDay) }
    }
    return dates.sorted()
  }

  private func status(for state: SyncOperationState, action: Action, now: Date) -> SyncStatusPresentation? {
    switch state {
    case .idle, .succeeded:
      switch action {
      case .connect:
        return SyncStatusPresentation(title: String(localized: "Connect your Tandem account"),
          detail: String(localized: "Connect to Tandem to start importing pump records."), systemImage: "key")
      case .reconnect:
        return SyncStatusPresentation(title: String(localized: "Reconnect your Tandem account"),
          detail: setupMessage, systemImage: "key")
      case .healthSetup:
        return SyncStatusPresentation(title: String(localized: "Allow Apple Health access"),
          detail: String(localized: "PumpSync needs permission to save pump records."), systemImage: "heart")
      default:
        break
      }
      if case .succeeded(let result) = state, let notice = result.notice {
        return SyncStatusPresentation(title: String(localized: "Sync needs attention"), notice: notice,
                                      systemImage: "exclamationmark.circle")
      }
      return nil
    case .running, .failed:
      return SyncStatusPresentation.make(for: state, now: now)
    }
  }

  @ViewBuilder
  private func rangeSection(history: SyncHistoryPresentation?) -> some View {
    Section("Initial import") {
      if coordinator.isSyncing || coordinator.hasActiveSyncExecution {
        LabeledContent("History range", value: (coordinator.activeInitialImportRange
          ?? services.syncMetadataStore.metadata.initialImportRange).title)
          .accessibilityIdentifier("ActiveHistoryRange")
      } else {
        Picker("History range", selection: Binding(
          get: { services.syncMetadataStore.metadata.initialImportRange },
          set: { services.syncMetadataStore.setInitialImportRange($0) }
        )) {
          ForEach(InitialImportRange.allCases) { range in Text(range.title).tag(range) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("HistoryRangePicker")
      }
      if let reset = history?.resetDescription { Text(reset) }
    }
  }

  private enum Action: Equatable {
    case sync, busy, retry, connect, reconnect, healthSetup, reviewHealth

  }

  private func primaryAction(for state: SyncOperationState) -> Action {
    if case .running = state { return .busy }
    if case .failed(let failure) = state {
      if failure.recovery == .account { return .reconnect }
      if failure.recovery == .health { return .reviewHealth }
    }
    if !services.credentialStore.hasValidatedCredentials {
      return services.credentialStore.hasStoredCredentials ? .reconnect : .connect
    }
    if !services.healthKitService.hasAnyWritePermission { return .healthSetup }
    if case .failed = state { return .retry }
    if case .succeeded(let result) = state, result.permissionSkipped > 0,
       !services.healthKitService.isAuthorized { return .reviewHealth }
    return .sync
  }

  private func isActionDisabled(state: SyncOperationState, now: Date) -> Bool {
    if coordinator.isSyncing || coordinator.hasActiveSyncExecution { return true }
    if case .failed(let failure) = state, let until = failure.retryAfter { return until > now }
    return false
  }

  private func actionTitle(_ action: Action) -> LocalizedStringKey {
    switch action {
    case .busy: "Syncing"
    case .retry: "Try again"
    case .connect: "Connect to Tandem"
    case .reconnect: "Reconnect to Tandem"
    case .healthSetup: "Allow health access"
    case .reviewHealth: "Review health access"
    case .sync:
      if coordinator.dashboardHistory?.lastSuccess != nil { "Sync now" }
      else { LocalizedStringKey(services.syncMetadataStore.metadata.initialImportRange.initialSyncButtonTitle) }
    }
  }

  private func perform(_ action: Action) {
    switch action {
    case .connect, .reconnect: navigate(.account)
    case .healthSetup, .reviewHealth: navigate(.health)
    case .sync, .retry: coordinator.startManualSync()
    case .busy: break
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

private struct SyncDetailsView: View {
  @Environment(AppServices.self) private var services
  let id: RecentSync.ID

  var body: some View {
    let coordinator = services.syncCoordinator
    let runs = coordinator.recentSyncs
    Form {
      if let run = runs.first(where: { $0.id == id }) {
        Section {
          if run.outcome != .completed {
            LabeledContent("Status", value: run.status)
          }
          let dateTitle: LocalizedStringKey = if run.completedAt == nil { "Started" }
          else if run.outcome == .completed { "Completed" }
          else { "Ended" }
          LabeledContent(dateTitle, value: run.date.formatted(date: .abbreviated, time: .standard))
          if run.outcome == .completed || run.returned != nil {
            LabeledContent("Records received", value: run.returned?.formatted() ?? String(localized: "Not recorded"))
              .accessibilityIdentifier("SyncRecordsReceived")
          }
          if let duplicates = run.duplicates {
            LabeledContent("Duplicates skipped", value: duplicates.formatted())
              .accessibilityIdentifier("SyncDuplicatesSkipped")
          }
          if run.outcome == .completed || run.saved != nil {
            LabeledContent("Samples saved", value: run.saved?.formatted() ?? String(localized: "Not recorded"))
              .accessibilityIdentifier("SyncSamplesSaved")
          }
          if let trigger = run.triggerTitle {
            LabeledContent("Trigger", value: trigger)
              .accessibilityIdentifier("SyncTrigger")
          }
          if let skipped = run.permissionSkipped, skipped > 0 {
            LabeledContent("Awaiting Health write access", value: skipped.formatted())
          }
        }
        if let window = run.retrievedWindow {
          Section("Retrieved range") {
            LabeledContent("Start", value: window.start.formatted(date: .abbreviated, time: .shortened))
              .accessibilityIdentifier("SyncRetrievedFrom")
            LabeledContent("End", value: window.end.formatted(date: .abbreviated, time: .shortened))
              .accessibilityIdentifier("SyncRetrievedThrough")
          }
        } else if run.returned != nil {
          LabeledContent("Retrieved range", value: String(localized: "Not recorded"))
        }
        if run.id == runs.first(where: { $0.outcome == .completed })?.id,
           case .succeeded(let result) = coordinator.dashboardState,
           result.permissionSkipped > 0, services.healthKitService.hasAnyWritePermission, !services.healthKitService.isAuthorized {
          // People who intentionally grant only one Health permission can continue manual imports.
          Button("Sync allowed types") { coordinator.startManualSync() }
            .disabled(coordinator.hasActiveSyncExecution)
        }
      } else {
        ContentUnavailableView("Sync details unavailable", systemImage: "clock.badge.questionmark")
      }
    }
    .navigationTitle("Sync details")
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct RecentSyncRow: View {
  let run: RecentSync
  let isNewest: Bool
  let connectsAbove: Bool
  let connectsBelow: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(run.date, format: .dateTime.hour().minute())
        .font(isNewest ? .headline : .subheadline.weight(.semibold))
      Text(run.summary)
        .font(isNewest ? .body : .subheadline)
      if let retrieval = run.retrievalSummary {
        Text(retrieval)
          .font(.caption)
          .foregroundStyle(Color.primary.opacity(0.85))
      }
    }
    .foregroundStyle(Color.primary)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.vertical, 10)
    .frame(minHeight: 44)
    .padding(.leading, 40)
    .background(alignment: .leading) {
      VStack(spacing: 0) {
        Rectangle().fill(connectsAbove ? Color.secondary.opacity(0.25) : .clear).frame(width: 2)
        Image(systemName: run.systemImage)
          .font(.title3)
          .foregroundStyle(.tint)
        Rectangle().fill(connectsBelow ? Color.secondary.opacity(0.25) : .clear).frame(width: 2)
      }
      .frame(width: 28)
      .accessibilityHidden(true)
    }
    .accessibilityElement(children: .combine)
  }
}
