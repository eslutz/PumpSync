import Foundation
import Observation

enum SyncTriggerReason: String, Equatable, Codable, Sendable {
  case appOpen
  case manual
  case background
}

enum SyncPhase: String, Equatable {
  case preparing
  case downloading
  case updatingHealth

  var message: String {
    switch self {
    case .preparing:
      return "Preparing sync…"
    case .downloading:
      return "Downloading pump data…"
    case .updatingHealth:
      return "Updating Apple Health…"
    }
  }
}

enum SyncRecovery: String, Codable {
  case retry
  case account
  case health
  case waitAndRetry
  case none
}

struct SyncProgress: Equatable {
  let phase: SyncPhase
  let trigger: SyncTriggerReason
  let startedAt: Date
}

struct SyncCompletion: Equatable {
  let received: Int
  let saved: Int
  var permissionSkipped: Int = 0
  var gapBefore: Date?
  let completedAt: Date
}

/// Names the problem in the Sync status card. Older stored failures decode as `.other`.
enum SyncFailureKind: String, Codable {
  case network
  case signIn
  case healthAccess
  case rateLimited
  case other
}

struct SyncFailure: Equatable {
  let message: String
  let recovery: SyncRecovery
  var retryAfter: Date?
  var kind: SyncFailureKind = .other

  /// The kind shown to people: recovery decides it when the failure needs a different fix.
  var displayKind: SyncFailureKind {
    switch recovery {
    case .account: .signIn
    case .health: .healthAccess
    case .waitAndRetry: .rateLimited
    case .retry, .none: kind
    }
  }
}

enum SyncOperationState: Equatable {
  case idle
  case running(SyncProgress)
  case succeeded(SyncCompletion)
  case failed(SyncFailure)

  /// Keep the action in place during recovery, but never offer a retry it cannot perform.
  func permitsManualSync(at now: Date) -> Bool {
    switch self {
    case .running: false
    case .failed(let failure) where failure.recovery == .account || failure.recovery == .health: false
    case .failed(let failure): failure.retryAfter.map { $0 <= now } ?? true
    case .idle, .succeeded: true
    }
  }
}

/// The slice of HealthKitService's surface SyncCoordinator depends on,
/// extracted as a seam so tests can substitute a fake — real HealthKit
/// authorization/writes require device interaction and aren't something a
/// unit test can drive deterministically.
@MainActor
protocol SyncHealthWriting {
  func refreshAuthorizationStatus()
  var hasAnyWritePermission: Bool { get }
  /// Nil for an unreadable or unbound choice. Never infer a multiplier in that case.
  var concentration: InsulinConcentration? { get }
  /// False until someone chooses the concentration; the first import waits for it.
  var isConcentrationConfirmed: Bool { get }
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
          healthKitService.concentration != nil else { return false }
    if !credentialStore.hasLoadedStatus || credentialStore.readIssue == .unavailable { return true }
    return ownsDisplayedHistory && credentialStore.hasValidatedCredentials
  }

  var dashboardLastSuccess: Date? {
    ownsDisplayedHistory ? syncMetadataStore.metadata.lastSuccessfulSyncAt : nil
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
    attemptStore: SyncAttemptStore? = nil
  ) {
    self.dataSource = dataSource
    self.credentialStore = credentialStore
    self.healthKitService = healthKitService
    self.importedSampleLedger = importedSampleLedger
    self.syncMetadataStore = syncMetadataStore
    self.diagnostics = diagnostics
    self.attemptStore = attemptStore ?? SyncAttemptStore(defaults: UserDefaults(suiteName: "SyncAttempts.\(UUID())")!, diagnostics: diagnostics)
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
    guard lease.kind == (reason == .background ? .background : .foreground),
          lease.isValid, lease.kind != .foreground || foregroundActive else { return .deferred(.executionLeaseExpired) }
    if let previous = execution?.task, previous.isCancelled {
      _ = await previous.value
      guard !Task.isCancelled else { return .canceled }
      guard lease.isValid, lease.kind != .foreground || foregroundActive else { return .deferred(.executionLeaseExpired) }
    }
    if let execution { return await execution.result(for: lease) }
    guard !credentialStore.isUpdating else { return .contextReplaced }
    reconcileHistoryOwner()
    if isRateLimited { return .deferred(.rateLimited) }
    if isAwaitingSetup(for: reason) { return .deferred(.awaitingSetup) }
    if reason != .manual, ownsDisplayedHistory,
       let success = syncMetadataStore.metadata.lastSuccessfulSyncAt,
       (0..<AppConstants.automaticSyncInterval).contains(Date().timeIntervalSince(success)) {
      return .skippedFresh
    }
    guard let execution = startSync(reason: reason) else { return .failed }
    return await execution.result(for: lease)
  }

  private func hasExecutionLease(_ operationID: UUID) -> Bool {
    guard let execution, execution.id == operationID else { return false }
    return execution.hasValidLease
  }

  /// Choosing a concentration or history range is not consent to start the first import.
  /// An automatic caller can still join an import the person has already started.
  private func isAwaitingSetup(for reason: SyncTriggerReason) -> Bool {
    guard healthKitService.concentration != nil else { return true }
    guard syncMetadataStore.metadata.lastSuccessfulSyncAt == nil else { return false }
    return reason != .manual || !healthKitService.isConcentrationConfirmed
  }

  private var isRateLimited: Bool {
    guard let deadline = syncMetadataStore.metadata.lastRetryAfter else { return false }
    return deadline > Date()
  }

  private func startSync(reason: SyncTriggerReason) -> SyncExecution? {
    guard execution == nil, !isSyncing, !credentialStore.isUpdating else { return nil }
    reconcileHistoryOwner()
    guard !isRateLimited, !isAwaitingSetup(for: reason),
          let concentration = healthKitService.concentration else { return nil }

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
    let reason = intent.trigger
    let concentration = intent.concentration
    let startedAt = intent.startedAt

    if let stopped = stoppedOutcome(intent) { recordCancellation(reason: reason); return stopped }
#if DEBUG
    if AppPreviewDemo.isEnabled { return await performPreviewDemo(intent) }
#endif

    // A background launch has no view lifecycle to refresh permission state,
    // so refresh it here rather than relying on a view's .task/.onAppear.
    healthKitService.refreshAuthorizationStatus()

    attemptStore.advance(operationID: intent.operationID, stage: .validating)
    let loadedCredentials = try? await credentialStore.load()
    if let stopped = stoppedOutcome(intent) { recordCancellation(reason: reason); return stopped }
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

    // Honor expiration even when authorization checks ran synchronously.
    if let stopped = stoppedOutcome(intent) {
      recordCancellation(reason: reason)
      return stopped
    }

    let historyOwner = TandemSyncOwner(accountId: context.accountId)
    diagnostics?.record(source: .sync, title: "Sync started", message: "Reason: \(reason.rawValue)")
    recordBackgroundStage(.preparing, startedAt: startedAt, reason: reason)

    do {
      let now = Date()
      let requestMinDate = syncMetadataStore.metadata.syncWatermark
        ?? intent.initialRange.minimumDate(relativeTo: startedAt)
      let request = TandemSyncRequest(
        tandem: credentials,
        minDate: requestMinDate,
        maxDate: now,
        // Tandem reports pump-local wall-clock timestamps; use
        // the device's zone to anchor them, or every sample lands hours off.
        timeZoneIdentifier: TimeZone.current.identifier
      )
      operationState = .running(SyncProgress(phase: .downloading, trigger: reason, startedAt: startedAt))
      attemptStore.advance(operationID: intent.operationID, stage: .downloading)
      recordBackgroundStage(.downloading, startedAt: startedAt, reason: reason)
      if let stopped = stoppedOutcome(intent) {
        recordCancellation(reason: reason)
        return stopped
      }
      let response = try await dataSource.load(request)
      try checkExecution(intent)
      guard context == credentialStore.currentImportSnapshot else { throw HealthImportError.staleContext }
      let plan = try await ImportPlanner.prepare(response: response, context: context, concentration: concentration)
      try checkExecution(intent)
      guard let current = credentialStore.currentImportSnapshot else { throw HealthImportError.staleContext }
      _ = try HealthImportPolicy.authorize(plan: plan, current: current)
      syncMetadataStore.recordAttempt()
      let unseenSamples = try await importedSampleLedger.filterUnseen(plan.samples.map(\.original))
      try checkExecution(intent)
      guard context == credentialStore.currentImportSnapshot else { throw HealthImportError.staleContext }
      // Includes repeats within this response and records already in the ledger.
      attemptStore.recordRetrieval(
        operationID: intent.operationID,
        window: DateInterval(start: plan.effectiveMinDate, end: plan.effectiveMaxDate),
        returned: plan.downloadedRecordCount, duplicates: plan.downloadedRecordCount - unseenSamples.count
      )
      // Only record confirmed writes. Records skipped for lack of permission
      // must stay eligible if the person later grants that permission.
      operationState = .running(SyncProgress(phase: .updatingHealth, trigger: reason, startedAt: startedAt))
      attemptStore.advance(operationID: intent.operationID, stage: .updatingHealth)
      recordBackgroundStage(.updatingHealth, startedAt: startedAt, reason: reason)
      try checkExecution(intent)
      guard let current = credentialStore.currentImportSnapshot else { throw HealthImportError.staleContext }
      let batch = try HealthImportPolicy.authorize(plan: plan.selectingSamples(unseenSamples), current: current, executionIsValid: { [weak self] in
        self?.hasExecutionLease(intent.operationID) == true
      })
      attemptStore.checkpoint(operationID: intent.operationID, checkpoint: .healthSaveStarted)
      let writtenSamples = try await healthKitService.save(batch: batch)
      attemptStore.recordCounts(operationID: intent.operationID, returned: response.samples.count, imported: writtenSamples.count, permissionSkipped: unseenSamples.count - writtenSamples.count)
      // HealthKit may finish after a disconnect or account change. The ledger must
      // retain confirmed writes, but the new account must not inherit that history.
      if !writtenSamples.isEmpty, syncMetadataStore.metadata.owner == historyOwner {
        syncMetadataStore.recordSavedRecords()
      }
      attemptStore.checkpoint(operationID: intent.operationID, checkpoint: .healthSaveCompleted)
      attemptStore.checkpoint(operationID: intent.operationID, checkpoint: .ledgerCommitStarted)
      try await importedSampleLedger.recordImported(writtenSamples, importedAt: Date())
      attemptStore.checkpoint(operationID: intent.operationID, checkpoint: .ledgerCommitCompleted)
      let importedCount = writtenSamples.count
      let permissionSkippedCount = unseenSamples.count - writtenSamples.count
      // An already-submitted HealthKit save cannot be recalled. Ledger confirmed
      // writes for deduplication, but never publish success for abandoned work.
      try checkExecution(intent)
      try HealthImportPolicy.validate(batch: batch, current: credentialStore.currentImportSnapshot)
      let watermark = permissionSkippedCount > 0
        ? min(syncMetadataStore.metadata.syncWatermark ?? response.effectiveMinDate, response.effectiveMinDate)
        : max(response.effectiveMinDate, response.effectiveMaxDate.addingTimeInterval(-Self.watermarkOverlap))
      let gapBefore = response.effectiveMinDate.timeIntervalSince(requestMinDate) > Self.lookbackGapTolerance
        ? response.effectiveMinDate : nil
      let completion = SyncCompletion(received: response.samples.count, saved: importedCount,
        permissionSkipped: permissionSkippedCount, gapBefore: gapBefore, completedAt: Date())
      syncMetadataStore.recordSuccess(sampleCount: completion.received, importedCount: importedCount,
        completedAt: completion.completedAt, watermark: watermark, owner: historyOwner,
        permissionSkippedCount: permissionSkippedCount, gapBefore: gapBefore)
      attemptStore.checkpoint(operationID: intent.operationID, checkpoint: .metadataCommitted)
      if gapBefore != nil {
        diagnostics?.record(
          source: .sync,
          severity: .warning,
          title: "Sync window clamped",
          message: "The requested history predates the available import window."
        )
      }

      diagnostics?.record(
        source: .sync,
        title: "Sync completed",
        message: "Returned \(response.samples.count), imported \(importedCount), reason \(reason.rawValue)."
      )
      if reason == .background {
        operationState = .idle
      } else {
        operationState = .succeeded(completion)
      }
      return .completed
    } catch {
      if let stopped = stoppedOutcome(intent) {
        recordCancellation(reason: reason)
        return stopped
      }
      if error is CancellationError { recordCancellation(reason: reason); return .canceled }
      guard credentialStore.currentImportSnapshot == context else {
        operationState = .idle
        return .contextReplaced
      }
      let failure: SyncFailure
      if let providerError = error as? DirectTandemError {
        let recovery: SyncRecovery
        var retryAfter: Date?
        switch providerError {
        case .credentialsRejected:
          await credentialStore.invalidateValidation()
          if let stopped = stoppedOutcome(intent) { recordCancellation(reason: reason); return stopped }
          // The rejected revision cannot publish a failure for a replacement.
          guard credentialStore.accountId == context.accountId, !credentialStore.hasValidatedCredentials else {
            operationState = .idle
            return .contextReplaced
          }
          recovery = .account
        case .rateLimited(let deadline):
          recovery = .waitAndRetry
          retryAfter = deadline
        default: recovery = .retry
        }
        failure = SyncFailure(message: providerError.localizedDescription, recovery: recovery, retryAfter: retryAfter,
                              kind: providerError == .unavailable ? .network : .other)
      } else if let importError = error as? HealthImportError {
        failure = SyncFailure(message: importError.localizedDescription, recovery: .retry)
      } else if case HealthKitError.authorizationDenied = error {
        // A partial revocation still permits a retry for the remaining types.
        // Only direct the person to Health if no writes are possible.
        failure = healthKitService.hasAnyWritePermission
          ? SyncFailure(message: String(localized: "Apple Health access changed. Sync again to save the allowed records."), recovery: .retry)
          : SyncFailure(message: String(localized: "Allow Apple Health access to sync."), recovery: .health)
      } else {
        failure = SyncFailure(message: "Sync could not be completed. Try again.", recovery: .retry)
      }
      syncMetadataStore.recordFailure(failure)
      operationState = .failed(failure)
      diagnostics?.record(source: .sync, severity: .error, title: "Sync failed", message: failure.message)
      return .failed
    }
  }

  private func stoppedOutcome(_ intent: SyncIntent) -> SyncRunOutcome? {
    if !hasExecutionLease(intent.operationID) { return Task.isCancelled ? .canceled : .deferred(.executionLeaseExpired) }
    return Task.isCancelled ? .canceled : nil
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
