import HealthKit
import XCTest
@testable import PumpSync

@MainActor
private final class FakeHealthKitService: SyncHealthWriting {
  var hasAnyWritePermission: Bool
  var saveError: Error?
  var confirmedConcentration: InsulinConcentration? = .u100
  func reviewUnboundConcentration() {} // The fake has no persisted settings.
  func resetConcentrationForAccountChange() { confirmedConcentration = nil }
  private(set) var savedConcentrations: [InsulinConcentration] = []
  /// External ids save() should silently drop, mirroring HealthKitService
  /// skipping samples whose per-type permission is missing.
  var droppedExternalIds: Set<String> = []
  private(set) var refreshAuthorizationStatusCallCount = 0
  private(set) var savedSamples: [SampleDTO] = []
  var saveStarted: (() -> Void)?
  var suspendsSave = false
  private var saveContinuation: CheckedContinuation<Void, Never>?

  init(hasAnyWritePermission: Bool = true) {
    self.hasAnyWritePermission = hasAnyWritePermission
  }

  func refreshAuthorizationStatus() {
    refreshAuthorizationStatusCallCount += 1
  }

  func save(batch: HealthImportBatch) async throws -> [SampleDTO] {
    let samples = batch.plan.samples.map(\.original)
    let concentration = batch.plan.concentration
    savedConcentrations.append(concentration)
    savedSamples = samples
    saveStarted?()
    if suspendsSave {
      await withCheckedContinuation { continuation in
        saveContinuation = continuation
      }
    }
    if let saveError {
      throw saveError
    }

    return samples.filter { !droppedExternalIds.contains($0.externalId) }
  }

  func resumeSave() {
    saveContinuation?.resume()
    saveContinuation = nil
  }
}

@MainActor
private final class SubmissionRecordingHealthPersistence: HealthSamplePersisting {
  let isHealthDataAvailable = true
  func requestWriteAuthorization(for types: Set<HKSampleType>) async throws {
    XCTFail("A sync must never present the Health authorization sheet")
  }

  private(set) var saved: [HKQuantitySample] = []
  func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus { .sharingAuthorized }
  func save(_ samples: [HKQuantitySample], completion: @escaping @Sendable (Bool, Error?) -> Void) {
    saved.append(contentsOf: samples)
    completion(true, nil)
  }
}

@MainActor
private final class ControlledSyncSampleLedger: SyncSampleLedger {
  var onFilter: (() async throws -> Void)?
  var onCommit: (() async throws -> Void)?
  private(set) var commits: [[SampleDTO]] = []

  func filterUnseen(_ samples: [SampleDTO]) async throws -> [SampleDTO] {
    try await onFilter?()
    return samples
  }

  func recordImported(_ samples: [SampleDTO], importedAt: Date) async throws {
    commits.append(samples)
    try await onCommit?()
  }
}

@MainActor
final class SyncCoordinatorTests: XCTestCase {
  private let credentials = TandemCredentials(username: "fixture", password: "fixture", region: "us")
  private let boundary = Date().addingTimeInterval(-600)
  private let suite = "SyncCoordinator.\(UUID())"
  private var keychain: SecureKeychainStore { SecureKeychainStore(service: suite) }
  private func preferences() throws -> UserDefaults { try XCTUnwrap(UserDefaults(suiteName: suite)) }
  private var account: TandemCredentialStore!
  private var ledger: ImportedSampleLedger!
  private var metadata: SyncMetadataStore!
  private var health: FakeHealthKitService!
  private var source: DirectImportTestSource!
  private var coordinator: SyncCoordinator!

  private func prepare(samples: [SampleDTO] = [], held: Bool = false, validated: Bool = true,
                       mode: DataSourceMode = .tandemSource, persistence: (any TandemCredentialPersistence)? = nil) async throws {
    let store = keychain
    let name = suite
    addTeardownBlock {
      defer { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
      try store.deleteAll()
    }
    account = await TandemCredentialStore(keychain: persistence ?? store)
    if validated { try await account.saveValidated(credentials) }
    ledger = ImportedSampleLedger(keychain: keychain, suiteName: suite)
    metadata = SyncMetadataStore(defaults: try preferences())
    health = FakeHealthKitService()
    source = DirectImportTestSource(.success(.init(samples: samples, effectiveMinDate: boundary.addingTimeInterval(-86400), effectiveMaxDate: boundary, dataSourceMode: mode)), held: held)
    coordinator = try makeCoordinator(health: health, ledger: ledger)
  }

  private func makeCoordinator(health: any SyncHealthWriting, ledger: any SyncSampleLedger) throws -> SyncCoordinator {
    let result = SyncCoordinator(dataSource: source, credentialStore: account, healthKitService: health, importedSampleLedger: ledger, syncMetadataStore: metadata, attemptStore: SyncAttemptStore(defaults: try preferences()))
    result.setForegroundActive(true)
    return result
  }

  private func sample(_ id: String) -> SampleDTO {
    SampleDTO(externalId: id, type: "insulin.bolus", value: 1.5, unit: "IU", startAt: boundary, endAt: boundary, metadata: [:], source: SourceDTO(deviceId: "fixture", eventIds: [id]))
  }

  private func grant() -> SyncExecutionLease {
    SyncExecutionLease(kind: .background, deadline: Date().addingTimeInterval(5))
  }

  private func until(_ condition: () async -> Bool) async throws {
    for _ in 0..<500 {
      if await condition() { return }
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTFail("Timed out waiting for the controlled import stage")
  }

  func testConfirmedWritesAdvanceFromEffectiveWindowAndRepeatDeduplicates() async throws {
    try await prepare(samples: [sample("bolus")])
    let first = await coordinator.run(reason: .manual)
    XCTAssertEqual(first, .completed)
    XCTAssertEqual(metadata.metadata.syncWatermark, boundary.addingTimeInterval(-86400))
    XCTAssertEqual(metadata.metadata.lastImportedCount, 1)
    let second = await coordinator.run(reason: .manual)
    XCTAssertEqual(second, .completed)
    XCTAssertEqual(health.savedSamples.count, 0)
    XCTAssertEqual(metadata.metadata.lastImportedCount, 0)
    let requests = await source.requests
    XCTAssertEqual(requests.count, 2)
    XCTAssertEqual(requests.last?.timeZoneIdentifier, TimeZone.current.identifier)
    XCTAssertEqual(requests.last?.minDate, metadata.metadata.syncWatermark)
    XCTAssertEqual(coordinator.attemptStore.history.first?.importCheckpoint, .metadataCommitted)
    let retained = SyncAttemptStore(defaults: try preferences()).history
    XCTAssertEqual(retained.map(\.duplicateCount), [1, 0])
    XCTAssertEqual(retained.first?.retrievedWindow,
                   DateInterval(start: boundary.addingTimeInterval(-86400), end: boundary))
  }

  func testUnreadableLedgerPreventsHealthSubmissionAndWatermarkAdvance() async throws {
    try await prepare(samples: [sample("bolus")])
    try preferences().set("damaged", forKey: "imported-sample-ledger")
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .failed)
    XCTAssertEqual(metadata.metadata.lastErrorMessage, HealthImportError.unreadableLedger.localizedDescription)
    XCTAssertNil(metadata.metadata.syncWatermark)
    XCTAssertTrue(health.savedConcentrations.isEmpty)
    XCTAssertEqual(try preferences().string(forKey: "imported-sample-ledger"), "damaged")
  }

  func testCrossPumpCollisionCannotSubmitOtherRecordsOrAdvanceTheCursor() async throws {
    let previous = sample("reused")
    try await prepare(samples: [previous])
    let first = await coordinator.run(reason: .manual)
    XCTAssertEqual(first, .completed)
    let originalWatermark = try XCTUnwrap(metadata.metadata.syncWatermark)
    let conflicting = SampleDTO(externalId: previous.externalId, type: previous.type, value: previous.value,
      unit: previous.unit, startAt: boundary, endAt: boundary, metadata: [:],
      source: SourceDTO(deviceId: "other-assignment", eventIds: previous.source.eventIds))
    let next = sample("unrelated")
    await source.setResult(.success(.init(samples: [next, conflicting], effectiveMinDate: originalWatermark,
      effectiveMaxDate: boundary.addingTimeInterval(60), dataSourceMode: .tandemSource)))
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .failed)
    XCTAssertEqual(health.savedConcentrations.count, 1)
    XCTAssertEqual(metadata.metadata.syncWatermark, originalWatermark)
    XCTAssertEqual(metadata.metadata.lastErrorMessage, HealthImportError.conflictingDuplicate.localizedDescription)
    let remaining = try await ledger.filterUnseen([previous, next])
    XCTAssertEqual(remaining, [next])
  }

  func testMovingThePhoneDoesNotWriteOneBasalIntervalTwiceOrLoseAnUnrelatedRecord() async throws {
    func basal(_ id: String, start: TimeInterval, duration: TimeInterval = 3600) -> SampleDTO {
      SampleDTO(externalId: id, type: "insulin.basal", value: 1, unit: "IU",
                startAt: boundary.addingTimeInterval(start), endAt: boundary.addingTimeInterval(start + duration),
                metadata: [:], source: SourceDTO(deviceId: "fixture", eventIds: ["3-0-100"]))
    }
    let original = basal("east", start: -18000)
    try await prepare(samples: [original])
    let first = await coordinator.run(reason: .manual)
    XCTAssertEqual(first, .completed)
    XCTAssertEqual(health.savedSamples, [original])
    let lower = try XCTUnwrap(metadata.metadata.syncWatermark)
    let arriving = sample("additional")
    await source.setResult(.success(.init(samples: [basal("west", start: -7200), arriving],
      effectiveMinDate: lower, effectiveMaxDate: boundary.addingTimeInterval(60), dataSourceMode: .tandemSource)))
    let second = await coordinator.run(reason: .manual)
    XCTAssertEqual(second, .completed)
    XCTAssertEqual(health.savedSamples, [arriving])
    XCTAssertEqual(coordinator.attemptStore.history.first?.duplicateCount, 1)
    let watermark = try XCTUnwrap(metadata.metadata.syncWatermark)

    let unsubmitted = sample("next")
    await source.setResult(.success(.init(samples: [unsubmitted, basal("revised", start: -7200, duration: 1800)],
      effectiveMinDate: watermark, effectiveMaxDate: boundary.addingTimeInterval(120), dataSourceMode: .tandemSource)))
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .failed)
    XCTAssertEqual(health.savedConcentrations.count, 2)
    XCTAssertEqual(metadata.metadata.syncWatermark, watermark)
    XCTAssertEqual(metadata.metadata.lastErrorMessage, HealthImportError.conflictingDuplicate.localizedDescription)
    let remaining = try await ledger.filterUnseen([original, unsubmitted])
    XCTAssertEqual(remaining, [unsubmitted])
  }

  func testRestoredLedgerWithoutItsDeviceKeyBlocksAnOverlappingImport() async throws {
    let existing = sample("prior")
    try await prepare(samples: [existing])
    let initial = await coordinator.run(reason: .manual)
    XCTAssertEqual(initial, .completed)
    let watermark = try XCTUnwrap(metadata.metadata.syncWatermark)
    let success = try XCTUnwrap(metadata.metadata.lastSuccessfulSyncAt)
    let key = "imported-sample-ledger-hmac-key"
    let savedKey = try XCTUnwrap(keychain.readData(account: key))
    try keychain.delete(account: key)
    ledger = ImportedSampleLedger(keychain: keychain, suiteName: suite)
    coordinator = try makeCoordinator(health: health, ledger: ledger)
    let next = sample("new")
    await source.setResult(.success(.init(samples: [existing, next], effectiveMinDate: watermark,
      effectiveMaxDate: boundary.addingTimeInterval(60), dataSourceMode: .tandemSource)))
    let blocked = await coordinator.run(reason: .manual)
    XCTAssertEqual(blocked, .failed)
    XCTAssertEqual(health.savedConcentrations.count, 1, "The second batch must not be sent to Health")
    XCTAssertNil(try keychain.readData(account: key))
    XCTAssertEqual(metadata.metadata.syncWatermark, watermark)
    XCTAssertEqual(metadata.metadata.lastSuccessfulSyncAt, success)
    XCTAssertEqual(metadata.metadata.lastErrorMessage, HealthImportError.unreadableLedger.localizedDescription)

    try keychain.writeData(savedKey, account: key)
    let resumed = await coordinator.run(reason: .manual)
    XCTAssertEqual(resumed, .completed)
    XCTAssertEqual(health.savedSamples, [next])
  }

  func testRefreshEligibilityFollowsSetupAndTheValidatedOwner() async throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    try await prepare(persistence: persistence)
    XCTAssertEqual(health.confirmedConcentration, .u100)
    XCTAssertFalse(coordinator.shouldScheduleBackgroundRefresh)
    let first = await coordinator.run(reason: .manual)
    XCTAssertEqual(first, .completed)
    XCTAssertTrue(coordinator.shouldScheduleBackgroundRefresh)

    persistence.failReads = true
    await account.refreshStatus()
    XCTAssertEqual(account.readIssue, .unavailable)
    XCTAssertTrue(coordinator.shouldScheduleBackgroundRefresh, "Temporary Keychain failure must preserve the next wake")
    persistence.failReads = false
    await account.refreshStatus()
    XCTAssertTrue(coordinator.shouldScheduleBackgroundRefresh)
    health.confirmedConcentration = nil
    XCTAssertFalse(coordinator.shouldScheduleBackgroundRefresh)
    health.confirmedConcentration = .u100
    await account.invalidateValidation()
    XCTAssertFalse(coordinator.shouldScheduleBackgroundRefresh)
    try await account.saveValidated(credentials)
    XCTAssertTrue(coordinator.shouldScheduleBackgroundRefresh)
    try await account.saveValidated(.init(username: "other", password: "fixture", region: "us"))
    XCTAssertFalse(coordinator.shouldScheduleBackgroundRefresh, "The replacement account has no successful sync")
    try await account.delete()
    XCTAssertFalse(coordinator.shouldScheduleBackgroundRefresh)
  }

  func testRecentSuccessSkipsAutomaticSyncAcrossLaunchButAllowsSyncNow() async throws {
    try await prepare()
    let initial = await coordinator.run(reason: .manual)
    XCTAssertEqual(initial, .completed)

    metadata = SyncMetadataStore(defaults: try preferences())
    coordinator = try makeCoordinator(health: health, ledger: ledger)
    let reopened = await coordinator.reconcileForegroundRecovery()
    XCTAssertEqual(reopened, .skippedFresh)
    let background = await coordinator.performBackgroundSync(lease: grant())
    XCTAssertTrue(background)
    let before = await source.callCount
    XCTAssertEqual(before, 1)
    XCTAssertEqual(coordinator.attemptStore.history.map(\.trigger), [.manual])

    coordinator.startManualSync()
    try await until { !self.coordinator.hasActiveSyncExecution }
    XCTAssertEqual(coordinator.attemptStore.history.map(\.trigger), [.manual, .manual])
    let after = await source.callCount
    XCTAssertEqual(after, 2)
  }

  func testNoTriggerStartsAFirstImportBeforeConcentrationIsConfirmed() async throws {
    try await prepare()
    health.confirmedConcentration = nil

    let appOpen = await coordinator.reconcileForegroundRecovery()
    XCTAssertEqual(appOpen, .deferred(.awaitingSetup))
    coordinator.setForegroundActive(false)
    let background = await coordinator.performBackgroundSync(lease: grant())
    XCTAssertFalse(background)
    coordinator.setForegroundActive(true)
    coordinator.startManualSync()
    XCTAssertFalse(coordinator.hasActiveSyncExecution)
    let calls = await source.callCount
    XCTAssertEqual(calls, 0, "Nothing is downloaded or saved at the U-100 default")
    XCTAssertTrue(coordinator.attemptStore.history.isEmpty, "Waiting for setup is not a failed sync")

    health.confirmedConcentration = .u100
    let confirmed = await coordinator.run(reason: .manual)
    XCTAssertEqual(confirmed, .completed)
  }

  func testEmptyFirstImportSummaryFollowsTheAccountThroughRelaunch() async throws {
    try await prepare()
    XCTAssertNil(coordinator.initialRangeWithoutSavedRecords)
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .completed)
    XCTAssertEqual(coordinator.initialRangeWithoutSavedRecords, .startFromNow)
    let spoken = try XCTUnwrap(SyncHomeStatus.make(state: coordinator.operationState,
      lastSuccess: coordinator.lastSuccessfulSyncAt, health: .allowed, now: .now,
      nothingSavedYet: coordinator.initialRangeWithoutSavedRecords))

    metadata = SyncMetadataStore(defaults: try preferences())
    coordinator = try makeCoordinator(health: health, ledger: ledger)
    let restored = try XCTUnwrap(SyncHomeStatus.make(state: coordinator.dashboardState,
      lastSuccess: coordinator.lastSuccessfulSyncAt, health: .allowed, now: .now,
      nothingSavedYet: coordinator.initialRangeWithoutSavedRecords))
    XCTAssertEqual(spoken.title, "Ready for new records")
    XCTAssertEqual(spoken.announcement, restored.announcement)
    try await account.delete()
    XCTAssertNil(coordinator.initialRangeWithoutSavedRecords)
  }

  func testFirstImportWaitsForExplicitStartEvenAfterHistorySelectionAndRelaunch() async throws {
    try await prepare(samples: [sample("first")])
    metadata.setInitialImportRange(.pastWeek)
    metadata = SyncMetadataStore(defaults: try preferences())
    coordinator = try makeCoordinator(health: health, ledger: ledger)

    let foreground = await coordinator.reconcileForegroundRecovery()
    let background = await coordinator.run(reason: .background, lease: grant())
    XCTAssertEqual(foreground, .deferred(.awaitingSetup))
    XCTAssertEqual(background, .deferred(.awaitingSetup))
    let calls = await source.callCount
    XCTAssertEqual(calls, 0)
    XCTAssertTrue(health.savedSamples.isEmpty)
    XCTAssertTrue(coordinator.attemptStore.history.isEmpty)
    XCTAssertNil(metadata.metadata.syncWatermark)

    coordinator.startManualSync()
    try await until { !self.coordinator.hasActiveSyncExecution }
    XCTAssertEqual(health.savedSamples, [sample("first")])
    XCTAssertNil(coordinator.initialRangeWithoutSavedRecords)
    XCTAssertEqual(coordinator.attemptStore.history.first?.trigger, .manual)
    let afterFirstImport = await coordinator.reconcileForegroundRecovery()
    XCTAssertEqual(afterFirstImport, .skippedFresh)
  }

  func testAccountChangeDuringHealthSaveDoesNotPublishSavedRecordsForReplacement() async throws {
    try await prepare(samples: [sample("old-account")])
    health.suspendsSave = true
    let running = Task { await coordinator.run(reason: .manual) }
    try await until { !self.health.savedSamples.isEmpty }
    let previousScope = metadata.metadata.historyScopeID
    try await account.saveValidated(.init(username: "replacement", password: "fixture", region: "us"))
    try await until { self.metadata.metadata.historyScopeID != previousScope }
    health.resumeSave()
    let result = await running.value

    XCTAssertEqual(result, .contextReplaced)
    let unseen = try await ledger.filterUnseen([sample("old-account")])
    XCTAssertTrue(unseen.isEmpty)
    XCTAssertFalse(metadata.metadata.hasSavedRecords)
    XCTAssertNil(metadata.metadata.lastSuccessfulSyncAt)
    XCTAssertNil(metadata.metadata.syncWatermark)
    XCTAssertTrue(coordinator.recentSyncs.isEmpty)
  }

  func testSigningInCannotAdoptAConcentrationChosenWithoutAnOwner() async throws {
    try await prepare(samples: [sample("unbound")], validated: false)
    let concentration = InsulinConcentrationStore(defaults: try preferences())
    let recording = SubmissionRecordingHealthPersistence()
    let adapter = HealthKitService(insulinConcentrationStore: concentration,
      currentContext: { [account] in account?.currentImportSnapshot }, persistence: recording)
    coordinator = try makeCoordinator(health: adapter, ledger: ledger)
    concentration.confirm(.u500)
    try await account.saveValidated(credentials)
    let first = await coordinator.run(reason: .manual)
    XCTAssertEqual(first, .deferred(.awaitingSetup))
    XCTAssertEqual(metadata.metadata.owner?.accountId, try XCTUnwrap(account.accountId))
    XCTAssertNil(metadata.metadata.lastSuccessfulSyncAt)
    XCTAssertFalse(coordinator.shouldScheduleBackgroundRefresh)
    XCTAssertTrue(concentration.needsAccountReview)
    XCTAssertNil(concentration.concentration)
    XCTAssertEqual(try preferences().string(forKey: "insulinConcentration"), InsulinConcentration.u500.rawValue)

    metadata = SyncMetadataStore(defaults: try preferences())
    let restarted = InsulinConcentrationStore(defaults: try preferences())
    let reopened = HealthKitService(insulinConcentrationStore: restarted,
      currentContext: { [account] in account?.currentImportSnapshot }, persistence: recording)
    coordinator = try makeCoordinator(health: reopened, ledger: ledger)
    let retry = await coordinator.run(reason: .manual)
    XCTAssertEqual(retry, .deferred(.awaitingSetup))
    restarted.confirm(.u100)
    let automatic = await coordinator.reconcileForegroundRecovery()
    XCTAssertEqual(automatic, .deferred(.awaitingSetup))
    XCTAssertTrue(recording.saved.isEmpty)
    let calls = await source.callCount
    XCTAssertEqual(calls, 0)

    let resumed = await coordinator.run(reason: .manual)
    XCTAssertEqual(resumed, .completed)
    XCTAssertEqual(recording.saved.count, 1)
    XCTAssertEqual(InsulinConcentrationStore(defaults: try preferences()).concentration, .u100)
  }

  func testUnrecognizedConcentrationPausesAnExistingAccountUntilReconfirmed() async throws {
    try await prepare(samples: [sample("held")])
    let old = Date().addingTimeInterval(-AppConstants.automaticSyncInterval - 1)
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(account.accountId))
    metadata.recordSuccess(sampleCount: 1, importedCount: 1, completedAt: old, watermark: old, owner: owner)
    let before = metadata.metadata
    try preferences().set("unknown", forKey: "insulinConcentration")
    let concentration = InsulinConcentrationStore(defaults: try preferences())
    let recording = SubmissionRecordingHealthPersistence()
    let adapter = HealthKitService(insulinConcentrationStore: concentration,
      currentContext: { [account] in account?.currentImportSnapshot }, persistence: recording)
    coordinator = try makeCoordinator(health: adapter, ledger: ledger)

    let foreground = await coordinator.reconcileForegroundRecovery()
    let background = await coordinator.run(reason: .background, lease: grant())
    let manual = await coordinator.run(reason: .manual)
    coordinator.startManualSync()
    XCTAssertFalse(coordinator.hasActiveSyncExecution)
    for outcome in [foreground, background, manual] { XCTAssertEqual(outcome, .deferred(.awaitingSetup)) }
    XCTAssertEqual(metadata.metadata, before)
    XCTAssertTrue(recording.saved.isEmpty)
    let calls = await source.callCount
    XCTAssertEqual(calls, 0)

    concentration.confirm(.u100)
    let resumed = await coordinator.run(reason: .manual)
    XCTAssertEqual(resumed, .completed)
    XCTAssertEqual(recording.saved.count, 1)
  }

  func testPreviousSuccessIsNotAReplacementForAMissingConcentration() async throws {
    try await prepare()
    let old = Date().addingTimeInterval(-AppConstants.automaticSyncInterval - 1)
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(account.accountId))
    metadata.recordSuccess(sampleCount: 0, importedCount: 0, completedAt: old, watermark: old, owner: owner)
    health.confirmedConcentration = nil

    let before = metadata.metadata
    XCTAssertFalse(coordinator.shouldScheduleBackgroundRefresh)
    let automatic = await coordinator.reconcileForegroundRecovery()
    let manual = await coordinator.run(reason: .manual)
    let background = await coordinator.run(reason: .background, lease: grant())
    for result in [automatic, manual, background] { XCTAssertEqual(result, .deferred(.awaitingSetup)) }
    let blockedCalls = await source.callCount
    XCTAssertEqual(blockedCalls, 0)
    XCTAssertEqual(metadata.metadata, before)
    XCTAssertTrue(coordinator.attemptStore.history.isEmpty)

    health.confirmedConcentration = .u100
    XCTAssertTrue(coordinator.shouldScheduleBackgroundRefresh)
    let resumed = await coordinator.reconcileForegroundRecovery()
    XCTAssertEqual(resumed, .completed, "A saved choice still allows catch-up after a previous sync")
  }

  func testColdBackgroundLaunchResolvesSavedOwnerWithoutAnActiveScene() async throws {
    try await prepare(samples: [sample("cold")])
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(account.accountId))
    let old = Date().addingTimeInterval(-AppConstants.automaticSyncInterval - 10)
    metadata.recordSuccess(sampleCount: 1, importedCount: 1, completedAt: old, watermark: old, owner: owner)
    let scope = metadata.metadata.historyScopeID
    account = TandemCredentialStore(pending: keychain)
    coordinator = try makeCoordinator(health: health, ledger: ledger)
    coordinator.setForegroundActive(false)
    XCTAssertFalse(account.hasLoadedStatus)
    XCTAssertNil(account.currentImportSnapshot)
    XCTAssertTrue(coordinator.shouldScheduleBackgroundRefresh)
    XCTAssertEqual(metadata.metadata.owner, owner)
    let result = await coordinator.performBackgroundSync(lease: grant())
    XCTAssertTrue(result)
    XCTAssertTrue(account.hasLoadedStatus)
    XCTAssertEqual(account.accountId, owner.accountId)
    XCTAssertEqual(metadata.metadata.historyScopeID, scope)
    XCTAssertEqual(health.savedSamples.map(\.externalId), ["cold"])
    XCTAssertEqual(coordinator.attemptStore.history.first?.trigger, .background)
  }

  func testBackgroundSyncRunsAfterOneHour() async throws {
    try await prepare()
    let old = Date().addingTimeInterval(-AppConstants.automaticSyncInterval - 1)
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(account.accountId))
    metadata.recordSuccess(sampleCount: 0, importedCount: 0, completedAt: old, watermark: old, owner: owner)
    coordinator.setForegroundActive(false)
    let result = await coordinator.performBackgroundSync(lease: grant())
    XCTAssertTrue(result)
    let requests = await source.requests
    XCTAssertEqual(requests.count, 1)
    XCTAssertEqual(coordinator.attemptStore.history.first?.trigger, .background)
  }

  func testStaleAppOpenStartsDownloadFromOldWatermark() async throws {
    try await prepare()
    let old = Date().addingTimeInterval(-AppConstants.automaticSyncInterval - 1)
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(account.accountId))
    metadata.recordSuccess(sampleCount: 4, importedCount: 0, completedAt: old, watermark: old, owner: owner)
    let result = await coordinator.reconcileForegroundRecovery()
    let request = await source.requests.first
    XCTAssertEqual(result, .completed)
    XCTAssertEqual(request?.minDate, old)
  }

  func testOldCursorDisplaysLocalImportLimitWhenWindowIsClamped() async throws {
    try await prepare()
    let requested = boundary.addingTimeInterval(-30 * 86400)
    let available = boundary.addingTimeInterval(-14 * 86400)
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(account.accountId))
    metadata.recordSuccess(sampleCount: 0, importedCount: 0, completedAt: requested, watermark: requested, owner: owner)
    await source.setResult(.success(.init(samples: [], effectiveMinDate: available, effectiveMaxDate: boundary, dataSourceMode: .tandemSource)))
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .completed)
    guard case .succeeded(let completion) = coordinator.operationState else { return XCTFail("Missing sync summary") }
    XCTAssertEqual(completion.gapBefore, available)
    XCTAssertEqual(metadata.metadata.syncWatermark, boundary.addingTimeInterval(-86400))
  }

  func testStartFromNowCannotRewindBeforeChosenStartOnTheNextSync() async throws {
    try await prepare()
    metadata.setInitialImportRange(.startFromNow)
    await source.setResult(.success(.init(samples: [], effectiveMinDate: boundary, effectiveMaxDate: boundary, dataSourceMode: .tandemSource)))
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .completed)
    XCTAssertEqual(metadata.metadata.syncWatermark, boundary)
  }

  func testMissingValidationHealthAndExpiredLeaseCannotStartDownload() async throws {
    try await prepare(validated: false)
    let withoutAccount = await coordinator.run(reason: .manual)
    XCTAssertEqual(withoutAccount, .blocked(.credentials))
    try await account.saveValidated(credentials)
    health.hasAnyWritePermission = false
    let noHealth = await coordinator.run(reason: .manual)
    XCTAssertEqual(noHealth, .blocked(.healthPermission))
    let bareBackground = await coordinator.run(reason: .background)
    XCTAssertEqual(bareBackground, .deferred(.executionLeaseExpired))
    let expired = await coordinator.run(reason: .background, lease: SyncExecutionLease(kind: .background, deadline: .distantPast))
    XCTAssertEqual(expired, .deferred(.executionLeaseExpired))
    let calls = await source.callCount
    XCTAssertEqual(calls, 0)
    XCTAssertNil(metadata.metadata.syncWatermark)
  }

  func testPartialHealthPermissionsAllowLaterBackfill() async throws {
    try await prepare(samples: [sample("a"), sample("b")])
    health.droppedExternalIds = ["b"]
    let partial = await coordinator.run(reason: .manual)
    XCTAssertEqual(partial, .completed)
    XCTAssertEqual(metadata.metadata.lastPermissionSkippedCount, 1)
    let unseen = try await ledger.filterUnseen([sample("a"), sample("b")])
    XCTAssertEqual(unseen, [sample("b")])
    health.droppedExternalIds = []
    let retry = await coordinator.run(reason: .manual)
    XCTAssertEqual(retry, .completed)
    XCTAssertEqual(health.savedSamples, [sample("b")])
    XCTAssertEqual(metadata.metadata.lastPermissionSkippedCount, 0)
  }

  func testProviderCredentialRejectionIsOnlyErrorThatInvalidatesAccount() async throws {
    try await prepare()
    for error in [DirectTandemError.unavailable, .serviceUnavailable, .rateLimited(retryAfter: nil), .accessDenied, .invalidResponse] {
      await source.setResult(.failure(error))
      let result = await coordinator.run(reason: .manual)
      XCTAssertEqual(result, .failed)
      XCTAssertTrue(account.hasValidatedCredentials)
      XCTAssertNil(metadata.metadata.syncWatermark)
    }
    await source.setResult(.failure(.credentialsRejected))
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .failed)
    XCTAssertFalse(account.hasValidatedCredentials)
  }

  func testFailedSyncRecordsWhyInItsHistoryRow() async throws {
    try await prepare()
    await source.setResult(.failure(.unavailable))
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .failed)
    let row = try XCTUnwrap(coordinator.recentSyncs.first { $0.outcome == .failed })
    XCTAssertEqual(row.failureKind, .network)
    XCTAssertEqual(row.failureSummary, "Couldn’t reach Tandem")
  }

  func testKnownRetryDeadlineBlocksAllSyncEntrypointsAndRestoresAcrossLaunch() async throws {
    try await prepare()
    let deadline = Date().addingTimeInterval(180)
    await source.setResult(.failure(.rateLimited(retryAfter: deadline)))
    let first = await coordinator.run(reason: .manual)
    XCTAssertEqual(first, .failed)
    metadata = SyncMetadataStore(defaults: try preferences())
    coordinator = try makeCoordinator(health: health, ledger: ledger)
    guard case .failed(let failure) = coordinator.dashboardState else { return XCTFail("Lost the latest failure") }
    XCTAssertEqual(failure.retryAfter, deadline)
    coordinator.startManualSync()
    let manual = await coordinator.run(reason: .manual)
    XCTAssertEqual(manual, .deferred(.rateLimited))
    let foreground = await coordinator.reconcileForegroundRecovery()
    let background = await coordinator.run(reason: .background, lease: grant())
    XCTAssertEqual(foreground, .deferred(.rateLimited))
    XCTAssertEqual(background, .deferred(.rateLimited))
    let calls = await source.callCount
    XCTAssertEqual(calls, 1)
    try await account.saveValidated(.init(username: "different", password: "synthetic", region: "us"))
    XCTAssertEqual(coordinator.dashboardState, .idle)
    XCTAssertNil(coordinator.lastSuccessfulSyncAt)
    await source.setResult(.success(.init(samples: [], effectiveMinDate: boundary, effectiveMaxDate: boundary, dataSourceMode: .tandemSource)))
    let replacement = await coordinator.run(reason: .manual)
    XCTAssertEqual(replacement, .deferred(.awaitingSetup))
    XCTAssertNil(health.confirmedConcentration)
    health.confirmedConcentration = .u100
    let nextAccount = await coordinator.run(reason: .manual)
    XCTAssertEqual(nextAccount, .completed)
  }

  func testExpiredRetryDeadlineAllowsAnotherImport() async throws {
    try await prepare()
    metadata.recordFailure(SyncFailure(message: "Tandem is limiting requests.", recovery: .waitAndRetry, retryAfter: .distantPast))
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .completed)
    XCTAssertNil(metadata.metadata.lastRetryAfter)
  }

  func testChangingConcentrationDuringDownloadAppliesOnlyToTheNextImport() async throws {
    try await prepare(samples: [sample("first")], held: true)
    coordinator.startManualSync()
    try await until { await self.source.callCount == 1 }
    health.confirmedConcentration = .u200
    await source.release()
    try await until { !self.coordinator.hasActiveSyncExecution }
    XCTAssertEqual(health.savedConcentrations, [.u100])
    XCTAssertEqual(health.savedSamples.map(\.externalId), ["first"])

    await source.setResult(.success(.init(samples: [sample("first"), sample("second")],
      effectiveMinDate: boundary.addingTimeInterval(-86400), effectiveMaxDate: boundary, dataSourceMode: .tandemSource)))
    let next = await coordinator.run(reason: .manual)
    XCTAssertEqual(next, .completed)
    XCTAssertEqual(health.savedConcentrations, [.u100, .u200])
    XCTAssertEqual(health.savedSamples.map(\.externalId), ["second"])
  }

  func testInitialRangeCapturedWhenManualImportStarts() async throws {
    try await prepare()
    metadata.setInitialImportRange(.pastTwoDays)
    coordinator.startManualSync()
    metadata.setInitialImportRange(.pastTwoWeeks)
    try await until { !self.coordinator.hasActiveSyncExecution }
    let request = await source.requests.first
    let date = try XCTUnwrap(request?.maxDate)
    XCTAssertEqual(request?.minDate, InitialImportRange.pastTwoDays.minimumDate(relativeTo: date))
  }

  func testAccessChangesImmediatelyOverrideThePreviousSuccessAndControlTheBadge() async throws {
    try await prepare()
    let first = await coordinator.run(reason: .manual)
    XCTAssertEqual(first, .completed)
    let success = try XCTUnwrap(coordinator.lastSuccessfulSyncAt)
    health.hasAnyWritePermission = false
    guard case .failed(let denied) = coordinator.dashboardState else { return XCTFail("Lost current Health status") }
    XCTAssertEqual(denied.recovery, .health)
    XCTAssertFalse(coordinator.dashboardState.permitsManualSync(at: Date()))
    XCTAssertNotNil(SyncMessage(for: coordinator.dashboardState))
    health.hasAnyWritePermission = true
    XCTAssertTrue(coordinator.dashboardState.permitsManualSync(at: Date()))
    XCTAssertNil(SyncMessage(for: coordinator.dashboardState))
    await account.invalidateValidation()
    guard case .failed(let disconnected) = coordinator.dashboardState else { return XCTFail("Lost current sign-in status") }
    XCTAssertEqual(disconnected.recovery, .account)
    XCTAssertFalse(coordinator.dashboardState.permitsManualSync(at: Date()))
    XCTAssertEqual(coordinator.lastSuccessfulSyncAt, success)
  }

  func testChangedHealthAccessWithOneRemainingPermissionOffersRetryAndRetainsWatermark() async throws {
    try await prepare(samples: [sample("currently-denied")])
    let old = Date().addingTimeInterval(-AppConstants.automaticSyncInterval - 1)
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(account.accountId))
    metadata.recordSuccess(sampleCount: 2, importedCount: 2, completedAt: old, watermark: old, owner: owner)
    health.saveError = HealthKitError.authorizationDenied
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .failed)
    XCTAssertEqual(metadata.metadata.syncWatermark, old)
    guard case .failed(let failure) = coordinator.dashboardState else {
      return XCTFail("A Health refusal must not fall back to displaying the previous success")
    }
    XCTAssertEqual(failure.recovery, .retry)
    XCTAssertTrue(failure.message.contains("Apple Health"))
    XCTAssertTrue(coordinator.dashboardState.permitsManualSync(at: Date()))
    coordinator = try makeCoordinator(health: health, ledger: ledger)
    XCTAssertEqual(coordinator.dashboardState, .failed(failure))
  }

  func testLaterFailureAndResolutionAfterHealthGrantUseTheCorrectAccountHistory() async throws {
    try await prepare()
    let success = await coordinator.run(reason: .manual)
    XCTAssertEqual(success, .completed)
    health.hasAnyWritePermission = false
    let blocked = await coordinator.run(reason: .manual)
    XCTAssertEqual(blocked, .blocked(.healthPermission))
    coordinator = try makeCoordinator(health: health, ledger: ledger)
    guard case .failed(let failure) = coordinator.dashboardState else { return XCTFail("Expected latest attempt") }
    XCTAssertEqual(failure.recovery, .health)
    health.hasAnyWritePermission = true
    guard case .succeeded(let restored) = coordinator.dashboardState else { return XCTFail("Expected earlier success") }
    XCTAssertEqual(restored.saved, 0)
    XCTAssertEqual(restored.received, 0)
  }

  func testDirectImportRejectsSyntheticBatchBeforeSubmittingToHealth() async throws {
    try await prepare(samples: [sample("fixture")], mode: .syntheticDemo)
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .failed)
    XCTAssertTrue(health.savedSamples.isEmpty)
    XCTAssertNil(metadata.metadata.lastSuccessfulSyncAt)
    let unseen = try await ledger.filterUnseen([sample("fixture")])
    XCTAssertEqual(unseen.count, 1)
  }

  func testLosingTheSavedChoiceDuringDownloadInvalidatesTheContextWithoutExpiringTheLease() async throws {
    try await prepare(samples: [sample("held")], held: true)
    let lease = SyncExecutionLease(kind: .foreground)
    let before = metadata.metadata
    let task = Task { await coordinator.run(reason: .manual, lease: lease) }
    try await until { await self.source.callCount > 0 }
    health.confirmedConcentration = nil
    await source.release()

    let result = await task.value
    XCTAssertEqual(result, .contextReplaced)
    XCTAssertTrue(lease.isValid)
    XCTAssertTrue(health.savedSamples.isEmpty)
    XCTAssertEqual(metadata.metadata, before)
    XCTAssertEqual(coordinator.attemptStore.history.first?.outcome, .contextReplaced)
  }

  func testReplacedCredentialRevisionDiscardsLateDataAndLateCredentialRejection() async throws {
    try await prepare(samples: [sample("stale")], held: true)
    let task = Task { await coordinator.run(reason: .manual) }
    try await until { await self.source.callCount > 0 }
    try await account.saveValidated(.init(username: "replacement", password: "fixture", region: "us"))
    await source.release()
    let result = await task.value
    XCTAssertEqual(result, .contextReplaced)
    XCTAssertTrue(health.savedSamples.isEmpty)
    XCTAssertNil(metadata.metadata.lastSuccessfulSyncAt)

    source = DirectImportTestSource(.failure(.credentialsRejected), held: true)
    coordinator = try makeCoordinator(health: health, ledger: ledger)
    health.confirmedConcentration = .u100
    let lateRejection = Task { await coordinator.run(reason: .manual) }
    try await until { await self.source.callCount > 0 }
    try await account.saveValidated(credentials)
    await source.release()
    let rejected = await lateRejection.value
    XCTAssertEqual(rejected, .contextReplaced)
    XCTAssertTrue(account.hasValidatedCredentials)
  }

  func testBackgroundTimeCannotAuthorizeAManualFirstImportOrAppOpen() async throws {
    try await prepare(samples: [sample("wrong-trigger")])
    coordinator.setForegroundActive(false)
    let manual = await coordinator.run(reason: .manual, lease: grant())
    let appOpen = await coordinator.run(reason: .appOpen, lease: grant())
    let scheduled = await coordinator.run(reason: .background, lease: SyncExecutionLease(kind: .foreground))
    XCTAssertEqual(manual, .deferred(.executionLeaseExpired))
    XCTAssertEqual(appOpen, .deferred(.executionLeaseExpired))
    XCTAssertEqual(scheduled, .deferred(.executionLeaseExpired))
    let calls = await source.callCount
    XCTAssertEqual(calls, 0)
    XCTAssertTrue(health.savedSamples.isEmpty)
    XCTAssertTrue(coordinator.attemptStore.history.isEmpty)
    XCTAssertNil(metadata.metadata.lastSuccessfulSyncAt)
    XCTAssertNil(metadata.metadata.syncWatermark)
  }

  func testForegroundButtonTakesOverACancelledBackgroundWaiterWithoutRestarting() async throws {
    try await prepare(samples: [sample("one")], held: true)
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(account.accountId))
    let old = Date().addingTimeInterval(-AppConstants.automaticSyncInterval - 1)
    metadata.recordSuccess(sampleCount: 0, importedCount: 0, completedAt: old, watermark: old, owner: owner)
    let lease = grant()
    let background = Task { await coordinator.run(reason: .background, lease: lease) }
    try await until { await self.source.callCount == 1 }
    coordinator.startManualSync()
    coordinator.startManualSync()
    background.cancel()
    await source.release()
    let result = await background.value
    XCTAssertEqual(result, .canceled)
    try await until { !self.coordinator.hasActiveSyncExecution }
    let calls = await source.callCount
    XCTAssertEqual(calls, 1)
    XCTAssertEqual(health.savedConcentrations, [.u100])
    XCTAssertEqual(metadata.metadata.lastImportedCount, 1)
    XCTAssertEqual(coordinator.attemptStore.history.count, 1)
    XCTAssertFalse(lease.isValid)
  }

  func testLeavingTheForegroundRevokesEveryManualTapButNotTheNextImport() async throws {
    try await prepare(samples: [sample("one")], held: true)
    coordinator.startManualSync()
    coordinator.startManualSync()
    try await until { await self.source.callCount == 1 }
    coordinator.setForegroundActive(false)
    await source.release()
    try await until { !self.coordinator.hasActiveSyncExecution }
    XCTAssertTrue(health.savedSamples.isEmpty)
    XCTAssertNil(metadata.metadata.syncWatermark)
    coordinator.setForegroundActive(true)
    coordinator.startManualSync()
    try await until { !self.coordinator.hasActiveSyncExecution }
    let calls = await source.callCount
    XCTAssertEqual(calls, 2)
    XCTAssertEqual(health.savedConcentrations, [.u100])
    XCTAssertEqual(metadata.metadata.lastImportedCount, 1)
  }

  func testCoalescedWaitersKeepDownloadAliveAfterInitialForegroundLeaseEnds() async throws {
    try await prepare(samples: [sample("coalesced")], held: true)
    let first = Task { await coordinator.run(reason: .manual) }
    try await until { await self.source.callCount > 0 }
    let background = Task { await coordinator.run(reason: .background, lease: grant()) }
    await Task.yield()
    coordinator.setForegroundActive(false)
    await source.release()
    let foregroundResult = await first.value
    let backgroundResult = await background.value
    XCTAssertEqual(foregroundResult, .canceled)
    XCTAssertEqual(backgroundResult, .completed)
    let calls = await source.callCount
    XCTAssertEqual(calls, 1)
    XCTAssertEqual(metadata.metadata.lastImportedCount, 1)
  }

  func testRealAdapterChecksExecutionLeaseAtFinalHealthSubmission() async throws {
    try await prepare(samples: [sample("late")])
    let lease = grant()
    let old = Date().addingTimeInterval(-AppConstants.automaticSyncInterval - 1)
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(account.accountId))
    metadata.recordSuccess(sampleCount: 0, importedCount: 0, completedAt: old, watermark: old, owner: owner)
    let recording = SubmissionRecordingHealthPersistence()
    var checks = 0
    let concentration = InsulinConcentrationStore(defaults: try preferences())
    concentration.confirm(.u100)
    let adapter = HealthKitService(insulinConcentrationStore: concentration, currentContext: {
      checks += 1
      if checks == 2 { lease.revoke() }
      return self.account.currentImportSnapshot
    }, persistence: recording)
    coordinator = try makeCoordinator(health: adapter, ledger: ledger)
    let result = await coordinator.run(reason: .background, lease: lease)
    XCTAssertEqual(result, .deferred(.executionLeaseExpired))
    XCTAssertEqual(checks, 2)
    XCTAssertTrue(recording.saved.isEmpty)
    XCTAssertEqual(metadata.metadata.syncWatermark, old)
  }

  func testCancellationAfterHealthSubmissionLedgersConfirmedWritesWithoutAdvancingHistory() async throws {
    try await prepare(samples: [sample("submitted")])
    health.suspendsSave = true
    let running = Task { await coordinator.run(reason: .manual) }
    try await until { !self.health.savedSamples.isEmpty }
    coordinator.setForegroundActive(false)
    health.resumeSave()
    let result = await running.value
    XCTAssertEqual(result, .canceled)
    let unseen = try await ledger.filterUnseen([sample("submitted")])
    XCTAssertTrue(unseen.isEmpty)
    XCTAssertNil(metadata.metadata.lastSuccessfulSyncAt)
    XCTAssertEqual(coordinator.attemptStore.history.first?.importCheckpoint, .ledgerCommitCompleted)
  }

  func testCredentialRevisionChangeWhileFilteringStopsBeforeHealthSubmission() async throws {
    try await prepare(samples: [sample("stale")])
    let account = try XCTUnwrap(account)
    let oldRevision = account.revision
    let nextValidation = try XCTUnwrap(account.validatedAt).addingTimeInterval(1)
    let filtering = ControlledSyncSampleLedger()
    filtering.onFilter = { [credentials] in try await account.saveValidated(credentials, validatedAt: nextValidation) }
    coordinator = try makeCoordinator(health: health, ledger: filtering)

    let outcome = await coordinator.run(reason: .manual)

    XCTAssertNotEqual(account.revision, oldRevision)
    XCTAssertEqual(outcome, .contextReplaced)
    XCTAssertTrue(health.savedConcentrations.isEmpty)
    XCTAssertTrue(filtering.commits.isEmpty)
    XCTAssertNil(metadata.metadata.syncWatermark)
    XCTAssertNil(metadata.metadata.lastSuccessfulSyncAt)
  }

  func testLeaseRevokedDuringLedgerCommitRetainsWritesWithoutAdvancingHistory() async throws {
    let submitted = sample("submitted")
    try await prepare(samples: [submitted])
    let lease = SyncExecutionLease(kind: .foreground)
    let committing = ControlledSyncSampleLedger()
    committing.onCommit = { lease.revoke() }
    coordinator = try makeCoordinator(health: health, ledger: committing)

    let outcome = await coordinator.run(reason: .manual, lease: lease)

    XCTAssertEqual(outcome, .canceled)
    XCTAssertEqual(committing.commits, [[submitted]])
    XCTAssertTrue(metadata.metadata.hasSavedRecords)
    XCTAssertNil(metadata.metadata.syncWatermark)
    XCTAssertNil(metadata.metadata.lastSuccessfulSyncAt)
    XCTAssertEqual(coordinator.attemptStore.history.first?.importCheckpoint, .ledgerCommitCompleted)
  }

  func testDeduplicationAndPartialAccessKeepDistinctCountsAndPreserveTheWindow() async throws {
    let alreadySaved = sample("earlier")
    let allowed = sample("allowed")
    let denied = sample("denied")
    try await prepare(samples: [alreadySaved, allowed, denied, allowed])
    try await ledger.recordImported([alreadySaved])
    health.droppedExternalIds = [denied.externalId]

    let result = await coordinator.run(reason: .manual)

    XCTAssertEqual(result, .completed)
    let attempt = try XCTUnwrap(coordinator.attemptStore.history.first)
    XCTAssertEqual(attempt.returnedCount, 4)
    XCTAssertEqual(attempt.duplicateCount, 2)
    XCTAssertEqual(attempt.importedCount, 1)
    XCTAssertEqual(attempt.permissionSkippedCount, 1)
    let remaining = try await ledger.filterUnseen([alreadySaved, allowed, denied])
    XCTAssertEqual(remaining, [denied])
    XCTAssertEqual(metadata.metadata.syncWatermark, boundary.addingTimeInterval(-86400))
  }

  func testLedgerFailureAfterHealthSaveDoesNotPublishSuccess() async throws {
    try await prepare(samples: [sample("confirmed")])
    let failing = ControlledSyncSampleLedger()
    failing.onCommit = { throw KeychainStoreError.invalidData }
    coordinator = try makeCoordinator(health: health, ledger: failing)
    let result = await coordinator.run(reason: .manual)
    XCTAssertEqual(result, .failed)
    XCTAssertEqual(failing.commits, [[sample("confirmed")]])
    XCTAssertNil(metadata.metadata.lastSuccessfulSyncAt)
    XCTAssertTrue(metadata.metadata.hasSavedRecords, "Apple Health kept the records, so the screen must not say none were saved")
    XCTAssertEqual(coordinator.attemptStore.history.first?.importCheckpoint, .ledgerCommitStarted)
  }
}
