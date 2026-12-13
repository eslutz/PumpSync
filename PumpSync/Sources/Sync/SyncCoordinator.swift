import Foundation
import Observation

/// The slice of HealthKitService's surface SyncCoordinator depends on,
/// extracted as a seam so tests can substitute a fake — real HealthKit
/// authorization/writes require device interaction and aren't something a
/// unit test can drive deterministically.
@MainActor
protocol SyncHealthWriting {
  func refreshAuthorizationStatus()
  var hasAnyWritePermission: Bool { get }
  /// Never infer a multiplier for an unconfirmed, unreadable or unbound choice.
  var confirmedConcentration: InsulinConcentration? { get }
  func reviewUnboundConcentration()
  func resetConcentrationForAccountChange()
  /// Returns the subset of samples actually written to Apple Health.
  func save(batch: HealthImportBatch) async throws -> [SampleDTO]
}

extension HealthKitService: SyncHealthWriting {}

protocol SyncSampleLedger: Sendable {
  func filterUnseen(_ samples: [SampleDTO]) async throws -> [SampleDTO]
  func recordImported(_ samples: [SampleDTO], importedAt: Date) async throws
}

extension ImportedSampleLedger: SyncSampleLedger {}

private extension SyncSampleLedger {
  /// Filtering also builds the set used to preserve plan order. Keep both
  /// passes over the records off the main actor.
  @concurrent
  func excludingImported(from plan: ImportPlan) async throws -> ImportPlan {
    try Task.checkCancellation()
    let unseen = try await filterUnseen(plan.samples.map(\.original))
    try Task.checkCancellation()
    return plan.selectingSamples(unseen)
  }
}

@MainActor
@Observable
final class SyncCoordinator {
  /// Subtracted from the effective import window's end before
  /// recording the watermark, so a slow request or a late-arriving Tandem
  /// upload near the boundary is still covered by the next sync. Re-fetched
  /// samples are deduplicated by ImportedSampleLedger, so this is safe.
  private static let watermarkOverlap: TimeInterval = 24 * 60 * 60

  /// Surface gaps exceeding an hour when an old cursor falls outside the lookback.
  private static let lookbackGapTolerance: TimeInterval = 60 * 60

  private let dataSource: any TandemDataSource
  private let credentialStore: TandemCredentialStore
  private let healthKitService: SyncHealthWriting
  private let importedSampleLedger: any SyncSampleLedger
  private let syncMetadataStore: SyncMetadataStore
  private let diagnostics: DiagnosticsLogStore?
  let attemptStore: SyncAttemptStore
  private var execution: SyncExecution?
  private var foregroundActive = false
  // Results remain available in the Sync screen until another operation or explicit recovery.
  private(set) var operationState: SyncOperationState = .idle

  private var ownsDisplayedHistory: Bool {
    guard credentialStore.ownershipAvailable, let accountId = credentialStore.accountId else { return false }
    return syncMetadataStore.metadata.owner?.accountId == accountId
  }

  /// A scheduled wake cannot finish setup or repair a rejected sign-in.
  /// Keep existing schedules across a temporary Keychain lockout. Running
  /// an import still requires a validated, current account and a valid lease.
  var shouldScheduleBackgroundRefresh: Bool {
    let metadata = syncMetadataStore.metadata
    guard metadata.lastSuccessfulSyncAt != nil, metadata.owner != nil,
          healthKitService.confirmedConcentration != nil else { return false }
    if !credentialStore.hasLoadedStatus || credentialStore.readIssue == .unavailable { return true }
    return ownsDisplayedHistory && credentialStore.hasValidatedCredentials
  }

  /// A previous account's success cannot suppress a sync or appear on the dashboard.
  var lastSuccessfulSyncAt: Date? {
    ownsDisplayedHistory ? syncMetadataStore.metadata.lastSuccessfulSyncAt : nil
  }

  /// The visible card and its VoiceOver announcement share the same
  /// account-scoped setup state, including the first empty import.
  var initialRangeWithoutSavedRecords: InitialImportRange? {
    guard lastSuccessfulSyncAt != nil, !syncMetadataStore.metadata.hasSavedRecords else { return nil }
    return syncMetadataStore.metadata.initialImportRange
  }

  var recentSyncs: [RecentSync] {
    guard ownsDisplayedHistory else { return [] }
    return RecentSync.retained(metadata: syncMetadataStore.metadata, attempts: attemptStore.history)
  }

  /// Live events drive announcements. The dashboard also displays this account's
  /// durable result after relaunch or a background completion.
  var dashboardState: SyncOperationState {
    let metadata = syncMetadataStore.metadata
    guard ownsDisplayedHistory else { return .idle }
    if case .running = operationState { return operationState }
    // A permission can change in Health while the app is closed. The tab badge,
    // recovery action and status card must agree even before the next attempt.
    if metadata.lastSuccessfulSyncAt != nil {
      if !credentialStore.hasValidatedCredentials {
        return .failed(SyncFailure(message: String(localized: "Reconnect to Tandem to sync."), recovery: .account))
      }
      if !healthKitService.hasAnyWritePermission {
        return .failed(SyncFailure(message: String(localized: "Allow Apple Health access to sync."), recovery: .health))
      }
    }
    switch operationState {
    case .succeeded: return operationState
    case .failed(let failure) where needsRecovery(failure): return operationState
    default: break
    }
    let latest = attemptStore.history.first { $0.historyScopeID == metadata.historyScopeID }
    if let latest, latest.startedAt > (metadata.lastSuccessfulSyncAt ?? .distantPast) {
      switch latest.outcome {
      case .interrupted, .canceled:
        return .failed(SyncFailure(message: String(localized: "The last sync didn’t finish."), recovery: .retry))
      case .failed where metadata.latestFailure == nil:
        return .failed(SyncFailure(message: String(localized: "The last sync failed."), recovery: .retry))
      case .blocked where latest.reason == .credentials && !credentialStore.hasValidatedCredentials:
        return .failed(SyncFailure(message: String(localized: "Reconnect to Tandem to sync."), recovery: .account))
      case .blocked where latest.reason == .healthPermission && !healthKitService.hasAnyWritePermission:
        return .failed(SyncFailure(message: String(localized: "Allow Apple Health access to sync."), recovery: .health))
      default: break
      }
    }
    if let failure = metadata.latestFailure, needsRecovery(failure) {
      return .failed(failure)
    }
    guard let success = metadata.lastSuccessfulSyncAt else { return .idle }
    return .succeeded(SyncCompletion(received: metadata.lastSampleCount, saved: metadata.lastImportedCount,
      permissionSkipped: metadata.lastPermissionSkippedCount ?? 0, gapBefore: metadata.lastGapBefore, completedAt: success))
  }

  private func needsRecovery(_ failure: SyncFailure) -> Bool {
    switch failure.recovery {
    case .account: !credentialStore.hasValidatedCredentials
    case .health: !healthKitService.hasAnyWritePermission
    default: true
    }
  }

  var hasActiveSyncExecution: Bool { execution != nil }

  var isSyncing: Bool {
    if case .running = operationState {
      return true
    }
    return false
  }

#if DEBUG
  func applyScreenshotFeedbackState(_ state: SyncOperationState) {
    guard AppLaunchEnvironment.isScreenshotMode,
          ProcessInfo.processInfo.arguments.contains("--pumpsync-feedback-sequence") else { return }
    operationState = state
  }

  func applyScreenshotSyncing() {
    operationState = .running(SyncProgress(phase: .preparing, trigger: .manual, startedAt: Date()))
  }

  func applyScreenshotSuccess(completedAt: Date = Date(), permissionSkipped: Int = 0) {
    operationState = .succeeded(SyncCompletion(received: 48, saved: 4, permissionSkipped: permissionSkipped, completedAt: completedAt))
  }

  func applyScreenshotFailure(recovery: SyncRecovery = .retry) {
    operationState = .failed(SyncFailure(message: recovery == .account ? "Check your connection settings before syncing again." : "PumpSync could not reach Tandem. Check your connection and try again.", recovery: recovery, kind: .network))
  }
#endif

  init(
    dataSource: any TandemDataSource,
    credentialStore: TandemCredentialStore,
    healthKitService: SyncHealthWriting,
    importedSampleLedger: any SyncSampleLedger,
    syncMetadataStore: SyncMetadataStore,
    diagnostics: DiagnosticsLogStore? = nil,
    attemptStore: SyncAttemptStore
  ) {
    self.dataSource = dataSource
    self.credentialStore = credentialStore
    self.healthKitService = healthKitService
    self.importedSampleLedger = importedSampleLedger
    self.syncMetadataStore = syncMetadataStore
    self.diagnostics = diagnostics
    self.attemptStore = attemptStore
    reconcileHistoryOwner()
    observeHistoryOwner()
  }

  private func reconcileHistoryOwner() {
    guard credentialStore.ownershipAvailable else { return }
    let owner = credentialStore.accountId.map { TandemSyncOwner(accountId: $0) }
    let previous = syncMetadataStore.metadata.owner
    guard previous != owner else { return }
    // Keep the choice across password changes and temporary Keychain lockout.
    // Do not let history adoption validate a choice with no known owner.
    if previous == nil {
      healthKitService.reviewUnboundConcentration()
    } else {
      healthKitService.resetConcentrationForAccountChange()
    }
    syncMetadataStore.reconcileOwner(owner)
    if !isSyncing { operationState = .idle }
  }

  private func observeHistoryOwner() {
    withObservationTracking {
      _ = credentialStore.accountId
      _ = credentialStore.ownershipAvailable
      _ = credentialStore.hasValidatedCredentials
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        self?.reconcileHistoryOwner()
        self?.observeHistoryOwner()
      }
    }
  }

  /// Check for new records when the foreground scene can perform an import.
  @discardableResult
  func reconcileForegroundRecovery() async -> SyncRunOutcome {
    await run(reason: .appOpen)
  }

  func startManualSync() {
    guard foregroundActive else { return }
    let active = execution ?? startSync(reason: .manual)
    active?.retainForForeground()
  }

  func setForegroundActive(_ active: Bool) {
    foregroundActive = active
    if !active { execution?.leaveForeground() }
  }

  /// All triggers share one execution and retain their individual leases.
  /// Canceling one caller cannot cancel work still owned by another caller.
  func run(reason: SyncTriggerReason, lease: SyncExecutionLease? = nil) async -> SyncRunOutcome {
    guard !Task.isCancelled else { return .canceled }
    let lease = lease ?? SyncExecutionLease(kind: .foreground)
    guard canUse(lease, for: reason) else { return .deferred(.executionLeaseExpired) }
    if let previous = execution?.task, previous.isCancelled {
      _ = await previous.value
      guard !Task.isCancelled else { return .canceled }
      guard canUse(lease, for: reason) else { return .deferred(.executionLeaseExpired) }
    }
    if let execution { return await execution.result(for: lease) }
    guard !credentialStore.isUpdating else { return .contextReplaced }
    reconcileHistoryOwner()
    if isRateLimited { return .deferred(.rateLimited) }
    if isAwaitingSetup(for: reason) { return .deferred(.awaitingSetup) }
    if reason != .manual, hasRecentSuccess { return .skippedFresh }
    guard let execution = startSync(reason: reason) else { return .failed }
    return await execution.result(for: lease)
  }

  private func canUse(_ lease: SyncExecutionLease, for reason: SyncTriggerReason) -> Bool {
    lease.kind == (reason == .background ? .background : .foreground)
      && lease.isValid && (lease.kind != .foreground || foregroundActive)
  }

  /// Choosing a concentration or history range is not consent to start the first import.
  /// An automatic caller can still join an import the person has already started.
  private func isAwaitingSetup(for reason: SyncTriggerReason) -> Bool {
    guard healthKitService.confirmedConcentration != nil else { return true }
    return reason != .manual && syncMetadataStore.metadata.lastSuccessfulSyncAt == nil
  }

  private var hasRecentSuccess: Bool {
    guard let success = lastSuccessfulSyncAt else { return false }
    return (0..<AppConstants.automaticSyncInterval).contains(Date().timeIntervalSince(success))
  }

  private var isRateLimited: Bool {
    guard let deadline = syncMetadataStore.metadata.lastRetryAfter else { return false }
    return deadline > Date()
  }

  private func startSync(reason: SyncTriggerReason) -> SyncExecution? {
    guard execution == nil, !isSyncing, !credentialStore.isUpdating else { return nil }
    reconcileHistoryOwner()
    guard !isRateLimited, !isAwaitingSetup(for: reason),
          let concentration = healthKitService.confirmedConcentration else { return nil }

    let metadata = syncMetadataStore.metadata
    let intent = SyncIntent(operationID: UUID(), trigger: reason, startedAt: Date(),
      context: credentialStore.currentImportSnapshot, concentration: concentration, initialRange: metadata.initialImportRange)
    operationState = .running(SyncProgress(phase: .preparing, trigger: reason, startedAt: intent.startedAt))
    attemptStore.begin(operationID: intent.operationID, trigger: reason,
                       at: intent.startedAt, historyScopeID: metadata.historyScopeID)
    let task = Task { @MainActor [weak self] in
      guard let self else { return SyncRunOutcome.canceled }
      let result = await self.performSync(intent: intent)
      if case .failed = result, case .failed(let failure) = self.operationState {
        self.attemptStore.recordFailureKind(operationID: intent.operationID, kind: failure.displayKind)
      }
      self.attemptStore.finish(operationID: intent.operationID, result: result)
      if self.execution?.id == intent.operationID { self.execution = nil }
      return result
    }
    let active = SyncExecution(id: intent.operationID, task: task)
    execution = active
    return active
  }

  private func performSync(intent: SyncIntent) async -> SyncRunOutcome {
    if let stopped = stopIfNeeded(intent) { return stopped }
#if DEBUG
    if AppPreviewDemo.isEnabled { return await performPreviewDemo(intent) }
#endif

    // A background launch has no view lifecycle to refresh permission state,
    // so refresh it here rather than relying on a view's .task/.onAppear.
    healthKitService.refreshAuthorizationStatus()

    attemptStore.advance(operationID: intent.operationID, stage: .validating)
    let loadedCredentials = try? await credentialStore.load()
    if let stopped = stopIfNeeded(intent) { return stopped }
    if let context = intent.context, credentialStore.isUpdating || credentialStore.accountId != context.accountId {
      operationState = .idle
      return .contextReplaced
    }
    guard let credentials = loadedCredentials, let context = intent.context,
          let current = credentialStore.currentImportSnapshot else {
      fail("Validate your Tandem account before syncing.", recovery: .account)
      return .blocked(.credentials)
    }
    guard context == current else {
      operationState = .idle
      return .contextReplaced
    }
    guard healthKitService.hasAnyWritePermission else {
      fail("Enable Apple Health write access before syncing.", recovery: .health)
      diagnostics?.record(source: .sync, severity: .warning, title: "Sync blocked", message: "No Apple Health write permissions are enabled.")
      return .blocked(.healthPermission)
    }

    if let stopped = stopIfNeeded(intent) { return stopped }
    diagnostics?.record(source: .sync, title: "Sync started", message: "Reason: \(intent.trigger.rawValue)")
    recordBackgroundStage(.preparing, startedAt: intent.startedAt, reason: intent.trigger)
    let requestedStart = syncMetadataStore.metadata.syncWatermark
      ?? intent.initialRange.minimumDate(relativeTo: intent.startedAt)
    do {
      let plan = try await prepareImport(for: intent, credentials: credentials, requestedStart: requestedStart)
      try await save(plan, for: intent, requestedStart: requestedStart)
      return .completed
    } catch {
      return await handleSyncError(error, for: intent, context: context)
    }
  }

  /// At each suspension the execution can expire or the signed-in account can change.
  @discardableResult
  private func checkContext(for intent: SyncIntent) throws -> ImportSessionSnapshot {
    try checkExecution(intent)
    guard let current = credentialStore.currentImportSnapshot, current == intent.context else {
      throw HealthImportError.staleContext
    }
    return current
  }

  private func prepareImport(for intent: SyncIntent, credentials: TandemCredentials,
                             requestedStart: Date) async throws -> ImportPlan {
    let request = TandemSyncRequest(
      tandem: credentials,
      minDate: requestedStart,
      maxDate: Date(),
      // Anchor pump-local wall-clock timestamps in the device's time zone.
      timeZoneIdentifier: TimeZone.current.identifier
    )
    operationState = .running(SyncProgress(phase: .downloading, trigger: intent.trigger, startedAt: intent.startedAt))
    attemptStore.advance(operationID: intent.operationID, stage: .downloading)
    recordBackgroundStage(.downloading, startedAt: intent.startedAt, reason: intent.trigger)
    try checkContext(for: intent)
    let response = try await dataSource.load(request)
    let context = try checkContext(for: intent)
    let plan = try await ImportPlanner.prepare(response: response, context: context, concentration: intent.concentration)
    _ = try HealthImportPolicy.authorize(plan: plan, current: checkContext(for: intent))
    syncMetadataStore.recordAttempt()
    let unseen = try await importedSampleLedger.excludingImported(from: plan)
    try checkContext(for: intent)
    // Count repeats within the response and records already in the ledger.
    attemptStore.recordRetrieval(
      operationID: intent.operationID,
      window: DateInterval(start: plan.effectiveMinDate, end: plan.effectiveMaxDate),
      returned: plan.downloadedRecordCount, duplicates: plan.downloadedRecordCount - unseen.samples.count
    )
    return unseen
  }

  private func save(_ plan: ImportPlan, for intent: SyncIntent, requestedStart: Date) async throws {
    operationState = .running(SyncProgress(phase: .updatingHealth, trigger: intent.trigger, startedAt: intent.startedAt))
    attemptStore.advance(operationID: intent.operationID, stage: .updatingHealth)
    recordBackgroundStage(.updatingHealth, startedAt: intent.startedAt, reason: intent.trigger)
    let batch = try HealthImportPolicy.authorize(plan: plan, current: checkContext(for: intent)) { [weak self] in
      guard let self else { return false }
      return stoppedOutcome(intent) == nil
    }
    attemptStore.checkpoint(operationID: intent.operationID, checkpoint: .healthSaveStarted)
    let written = try await healthKitService.save(batch: batch)
    attemptStore.recordCounts(operationID: intent.operationID, returned: plan.downloadedRecordCount,
                              imported: written.count, permissionSkipped: plan.samples.count - written.count)

    // An already submitted HealthKit save cannot be recalled. Always ledger
    // confirmed writes, even after cancellation or a switch to a new account.
    let owner = TandemSyncOwner(accountId: plan.context.accountId)
    if !written.isEmpty, syncMetadataStore.metadata.owner == owner {
      syncMetadataStore.recordSavedRecords()
    }
    attemptStore.checkpoint(operationID: intent.operationID, checkpoint: .healthSaveCompleted)
    attemptStore.checkpoint(operationID: intent.operationID, checkpoint: .ledgerCommitStarted)
    try await importedSampleLedger.recordImported(written, importedAt: Date())
    attemptStore.checkpoint(operationID: intent.operationID, checkpoint: .ledgerCommitCompleted)

    // Only the original, still-active account may publish success or advance its watermark.
    try checkExecution(intent)
    try HealthImportPolicy.validate(batch: batch, current: credentialStore.currentImportSnapshot)
    recordSuccess(for: intent, plan: plan, requestedStart: requestedStart, saved: written.count, owner: owner)
  }

  private func recordSuccess(for intent: SyncIntent, plan: ImportPlan, requestedStart: Date,
                             saved: Int, owner: TandemSyncOwner) {
    // Leave skipped records eligible for import if write access is granted later.
    let skipped = plan.samples.count - saved
    let watermark = skipped > 0
      ? min(syncMetadataStore.metadata.syncWatermark ?? plan.effectiveMinDate, plan.effectiveMinDate)
      : max(plan.effectiveMinDate, plan.effectiveMaxDate.addingTimeInterval(-Self.watermarkOverlap))
    let gapBefore = plan.effectiveMinDate.timeIntervalSince(requestedStart) > Self.lookbackGapTolerance
      ? plan.effectiveMinDate : nil
    let completion = SyncCompletion(received: plan.downloadedRecordCount, saved: saved,
      permissionSkipped: skipped, gapBefore: gapBefore, completedAt: Date())
    syncMetadataStore.recordSuccess(sampleCount: completion.received, importedCount: saved,
      completedAt: completion.completedAt, watermark: watermark, owner: owner,
      permissionSkippedCount: skipped, gapBefore: gapBefore)
    attemptStore.checkpoint(operationID: intent.operationID, checkpoint: .metadataCommitted)
    if gapBefore != nil {
      diagnostics?.record(
        source: .sync, severity: .warning, title: "Sync window clamped",
        message: "The requested history predates the available import window."
      )
    }
    diagnostics?.record(
      source: .sync, title: "Sync completed",
      message: "Returned \(completion.received), imported \(saved), reason \(intent.trigger.rawValue)."
    )
    operationState = intent.trigger == .background ? .idle : .succeeded(completion)
  }

  private func handleSyncError(_ error: Error, for intent: SyncIntent, context: ImportSessionSnapshot) async -> SyncRunOutcome {
    if let stopped = stopIfNeeded(intent) { return stopped }
    if error is CancellationError {
      recordCancellation(reason: intent.trigger)
      return .canceled
    }
    guard credentialStore.currentImportSnapshot == context else {
      operationState = .idle
      return .contextReplaced
    }
    if case DirectTandemError.credentialsRejected = error {
      await credentialStore.invalidateValidation()
      if let stopped = stopIfNeeded(intent) { return stopped }
      // The rejected revision cannot publish a failure for a replacement.
      guard credentialStore.accountId == context.accountId, !credentialStore.hasValidatedCredentials else {
        operationState = .idle
        return .contextReplaced
      }
    }
    let failure = syncFailure(for: error)
    syncMetadataStore.recordFailure(failure)
    operationState = .failed(failure)
    diagnostics?.record(source: .sync, severity: .error, title: "Sync failed", message: failure.message)
    return .failed
  }

  private func syncFailure(for error: Error) -> SyncFailure {
    if let provider = error as? DirectTandemError {
      switch provider {
      case .credentialsRejected:
        return SyncFailure(message: provider.localizedDescription, recovery: .account)
      case .rateLimited(let deadline):
        return SyncFailure(message: provider.localizedDescription, recovery: .waitAndRetry, retryAfter: deadline)
      default:
        return SyncFailure(message: provider.localizedDescription, recovery: .retry,
                           kind: provider == .unavailable ? .network : .other)
      }
    }
    if let importError = error as? HealthImportError {
      return SyncFailure(message: importError.localizedDescription, recovery: .retry)
    }
    if case HealthKitError.authorizationDenied = error {
      // A partial revocation still permits a retry for the remaining types.
      return healthKitService.hasAnyWritePermission
        ? SyncFailure(message: String(localized: "Apple Health access changed. Sync again to save the allowed records."), recovery: .retry)
        : SyncFailure(message: String(localized: "Allow Apple Health access to sync."), recovery: .health)
    }
    return SyncFailure(message: "Sync could not be completed. Try again.", recovery: .retry)
  }

  private func stopIfNeeded(_ intent: SyncIntent) -> SyncRunOutcome? {
    guard let outcome = stoppedOutcome(intent) else { return nil }
    if outcome == .contextReplaced { operationState = .idle }
    else { recordCancellation(reason: intent.trigger) }
    return outcome
  }

  private func stoppedOutcome(_ intent: SyncIntent) -> SyncRunOutcome? {
    guard !Task.isCancelled else { return .canceled }
    guard let execution, execution.id == intent.operationID, execution.hasValidLease else {
      return .deferred(.executionLeaseExpired)
    }
    // Losing the saved choice invalidates the context. A deliberate change
    // between valid choices still applies only to the next import.
    guard healthKitService.confirmedConcentration != nil else { return .contextReplaced }
    return nil
  }

  private func checkExecution(_ intent: SyncIntent) throws {
    if stoppedOutcome(intent) != nil { throw CancellationError() }
  }

  private func fail(_ message: String, recovery: SyncRecovery) {
    let failure = SyncFailure(message: message, recovery: recovery)
    if syncMetadataStore.metadata.owner != nil { syncMetadataStore.recordFailure(failure) }
    operationState = .failed(failure)
  }

  private func recordCancellation(reason: SyncTriggerReason) {
    if isSyncing { operationState = .idle }
    diagnostics?.record(
      source: .sync,
      title: "Sync cancelled",
      message: "Reason: \(reason.rawValue)"
    )
  }

  private func recordBackgroundStage(_ phase: SyncPhase, startedAt: Date, reason: SyncTriggerReason) {
    guard reason == .background else {
      return
    }

    let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1_000)
    diagnostics?.record(
      source: .sync,
      title: "Background sync stage",
      message: BackgroundSyncDiagnostics.stageDescription(
        buildNumber: BackgroundSyncDiagnostics.buildNumber,
        stage: phase.rawValue,
        elapsedMs: elapsedMs
      )
    )
  }

  func performBackgroundSync(lease: SyncExecutionLease) async -> Bool {
    // Cold background launches have no active scene to resolve the owner.
    guard lease.isValid, !Task.isCancelled else { return false }
    if !credentialStore.hasLoadedStatus || credentialStore.readIssue == .unavailable {
      await credentialStore.refreshStatus()
    }
    guard credentialStore.ownershipAvailable else { return false }
    let outcome = await run(reason: .background, lease: lease)
    return outcome.succeeded || outcome == .skippedFresh
  }

}

#if DEBUG
extension SyncCoordinator {
  /// App Store preview recordings use the same execution lifecycle, without
  /// accessing Tandem, HealthKit or the import ledger.
  private func performPreviewDemo(_ intent: SyncIntent) async -> SyncRunOutcome {
    let startedAt = intent.startedAt
    let operationID = intent.operationID
    let lastSuccess = syncMetadataStore.metadata.lastSuccessfulSyncAt
    let count = lastSuccess == nil ? AppPreviewDemo.firstImportCount(range: intent.initialRange, now: startedAt)
                                   : AppPreviewDemo.followUpRecordCount
    let windowStart = lastSuccess ?? intent.initialRange.minimumDate(relativeTo: startedAt)

    do {
      try await Task.sleep(for: .seconds(AppPreviewDemo.preparingSeconds))
      operationState = .running(SyncProgress(phase: .downloading, trigger: intent.trigger, startedAt: startedAt))
      attemptStore.advance(operationID: operationID, stage: .downloading)
      try await Task.sleep(for: .seconds(AppPreviewDemo.downloadingSeconds))
      syncMetadataStore.recordAttempt()
      attemptStore.recordRetrieval(operationID: operationID,
                                    window: DateInterval(start: min(windowStart, startedAt), end: startedAt),
                                    returned: count, duplicates: 0)
      operationState = .running(SyncProgress(phase: .updatingHealth, trigger: intent.trigger, startedAt: startedAt))
      attemptStore.advance(operationID: operationID, stage: .updatingHealth)
      try await Task.sleep(for: .seconds(AppPreviewDemo.savingSeconds))
      try checkExecution(intent)
    } catch {
      recordCancellation(reason: intent.trigger)
      return .canceled
    }
    guard let context = intent.context, context == credentialStore.currentImportSnapshot else {
      operationState = .idle
      return .contextReplaced
    }
    let completedAt = Date()
    attemptStore.recordCounts(operationID: operationID, returned: count, imported: count, permissionSkipped: 0)
    if count > 0 { syncMetadataStore.recordSavedRecords() }
    syncMetadataStore.recordSuccess(sampleCount: count, importedCount: count, completedAt: completedAt,
                                    watermark: completedAt, owner: TandemSyncOwner(accountId: context.accountId))
    operationState = .succeeded(SyncCompletion(received: count, saved: count, completedAt: completedAt))
    return .completed
  }
}
#endif
