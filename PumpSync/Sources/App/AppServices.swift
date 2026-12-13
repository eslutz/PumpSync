import Foundation
import HealthKit
import Observation

@MainActor
@Observable
final class AppServices {
  let preferences: UserDefaults
  let appRecords: ProtectedAppRecords
  let previewSource: DataSourceMode
  let dataSource: any TandemDataSource
  let credentialStore: TandemCredentialStore
  let diagnosticsLogStore: DiagnosticsLogStore
  let nativeDiagnosticsStore: NativeDiagnosticsStore
  let insulinConcentrationStore: InsulinConcentrationStore
  let healthKitService: HealthKitService
  let syncMetadataStore: SyncMetadataStore
  let syncCoordinator: SyncCoordinator
  let foregroundRecovery: ForegroundRecoveryController
  private let metricKitDiagnosticsCollector: MetricKitDiagnosticsCollector

  private init(dataSource: any TandemDataSource, ledger: ImportedSampleLedger,
               credentialStore: TandemCredentialStore, defaults: UserDefaults,
               appRecords: ProtectedAppRecords, scheduler: BackgroundSyncScheduler,
               fixturePersistence: HealthSamplePersisting? = nil) {
    preferences = defaults
    self.appRecords = appRecords
    previewSource = fixturePersistence == nil ? .tandemSource : .syntheticDemo
    self.dataSource = dataSource
    self.credentialStore = credentialStore
    let metadata = SyncMetadataStore(defaults: appRecords)
    syncMetadataStore = metadata
    let diagnostics = DiagnosticsLogStore(defaults: appRecords) { metadata.metadata.historyScopeID }
    diagnosticsLogStore = diagnostics
    let nativeDiagnostics = NativeDiagnosticsStore(defaults: defaults)
    nativeDiagnosticsStore = nativeDiagnostics
    let concentration = InsulinConcentrationStore(
      defaults: appRecords, hasPreviousSync: metadata.metadata.lastSuccessfulSyncAt != nil
    )
    insulinConcentrationStore = concentration
    let context = { @MainActor in
      appRecords.isAvailable ? credentialStore.currentImportSnapshot : nil
    }
    let health: HealthKitService
    if let fixturePersistence {
      health = HealthKitService(insulinConcentrationStore: concentration, diagnostics: diagnostics,
                                currentContext: context, persistence: fixturePersistence)
    } else {
      health = HealthKitService(insulinConcentrationStore: concentration, diagnostics: diagnostics, currentContext: context)
    }
    healthKitService = health
    let sync = SyncCoordinator(dataSource: dataSource, credentialStore: credentialStore, healthKitService: health,
                               importedSampleLedger: ledger, syncMetadataStore: metadata, diagnostics: diagnostics,
                               attemptStore: SyncAttemptStore(defaults: appRecords, diagnostics: diagnostics))
    syncCoordinator = sync
    metricKitDiagnosticsCollector = MetricKitDiagnosticsCollector(store: nativeDiagnostics, isEnabled: fixturePersistence == nil)
    foregroundRecovery = ForegroundRecoveryController(setVisible: sync.setForegroundActive) {
      guard fixturePersistence == nil else { return }
      await credentialStore.refreshStatus()
      guard !Task.isCancelled else { return }
      nativeDiagnostics.reloadIfUnavailable()
      health.refreshAuthorizationStatus()
      scheduler.updateSchedule(trigger: "appActive")
      guard credentialStore.hasValidatedCredentials else { return }
      do { _ = try await ledger.migrateHmacKeyForBackgroundAccess() }
      catch {
        diagnostics.record(source: .sync, severity: .warning, title: "Ledger key migration deferred")
        return
      }
      guard !Task.isCancelled else { return }
      _ = await sync.reconcileForegroundRecovery()
    }
  }

  /// An inaccessible Keychain is distinct from an empty, signed-out account.
  /// Never expose the previous scope while credential ownership is unresolved.
  var diagnosticMetadata: SyncMetadata? {
    let metadata = syncMetadataStore.metadata
    guard appRecords.isAvailable, !credentialStore.isUpdating, credentialStore.ownershipAvailable,
          credentialStore.accountId == metadata.owner?.accountId else { return nil }
    return metadata
  }

  var visibleDiagnosticEvents: [DiagnosticEntry] {
    let metadata = diagnosticMetadata
    return diagnosticsLogStore.entries.filter { $0.isVisible(in: metadata) }
  }

  static func live(scheduler: BackgroundSyncScheduler) async throws -> AppServices {
    let keychain = SecureKeychainStore(service: "dev.ericslutz.PumpSync")
    let appRecords = try await ProtectedAppRecords.prepareDevice(
      keychain: keychain, protectedDataAvailable: AppSystemServices.isProtectedDataAvailable
    )
    return AppServices(dataSource: DirectTandemDataSource(), ledger: ImportedSampleLedger(keychain: keychain),
                       credentialStore: TandemCredentialStore(pending: keychain), defaults: .standard,
                       appRecords: appRecords, scheduler: scheduler)
  }

#if DEBUG
  @concurrent
  private static func damageFixtureSignIn(_ keychain: SecureKeychainStore) async throws {
    try keychain.writeData(Data("invalid".utf8), account: "tandem-source-credentials")
  }

  static func screenshotFixture(scheduler: BackgroundSyncScheduler,
                                suite: String = "dev.ericslutz.PumpSync.screenshots") async throws -> AppServices {
    if ProcessInfo.processInfo.arguments.contains("--pumpsync-screenshot-protected-failure") {
      throw ProtectedAppRecords.Failure.cannotVerify
    }
    guard let defaults = UserDefaults(suiteName: suite) else {
      preconditionFailure("Could not open the isolated fixture preferences")
    }
    defaults.removePersistentDomain(forName: suite)
    let keychain = SecureKeychainStore(service: suite)
    let store = await TandemCredentialStore(keychain: keychain)
    let arguments = ProcessInfo.processInfo.arguments
    do {
      if store.readIssue == .invalidRecord { try await store.removeInvalidRecord() }
      else { try await store.delete() }
      if !arguments.contains("--pumpsync-screenshot-new-account") {
        let credentials = TandemCredentials(username: "demo@pumpsync.app", password: "synthetic-only", region: "us")
        try await store.saveValidated(credentials)
      }
    } catch { preconditionFailure("Could not prepare the isolated test account") }
    let invalidConcentration = arguments.contains("--pumpsync-screenshot-invalid-concentration")
    if invalidConcentration { defaults.set("unknown", forKey: "insulinConcentration") }
    if arguments.contains("--pumpsync-screenshot-unbound-concentration") {
      defaults.set(InsulinConcentration.u500.rawValue, forKey: "insulinConcentration")
      let legacy = Data(#"{"lastSampleCount":1,"lastImportedCount":1,"lastSuccessfulSyncAt":120,"syncWatermark":100}"#.utf8)
      defaults.set(legacy, forKey: "sync-metadata")
    }
    let services = AppServices(dataSource: ScreenshotDataSource(state: AppLaunchEnvironment.screenshotPreviewState),
                               ledger: ImportedSampleLedger(keychain: keychain, suiteName: suite),
                               credentialStore: store, defaults: defaults,
                               appRecords: try ProtectedAppRecords.fixture(defaults: defaults), scheduler: scheduler,
                               fixturePersistence: ScreenshotHealthPersistence(arguments: arguments))
    // Fixtures that walk through setup ask for the concentration; the rest start with it chosen.
    let asksConcentration = ["--pumpsync-screenshot-new-account", "--pumpsync-screenshot-health-setup",
                             "--pumpsync-screenshot-concentration-setup", "--pumpsync-screenshot-unbound-concentration"].contains { arguments.contains($0) }
    if !asksConcentration, !invalidConcentration { services.insulinConcentrationStore.confirm(.u100) }
    let limitedHealth = arguments.contains("--pumpsync-screenshot-sync-notice")
    services.healthKitService.refreshAuthorizationStatus()
    var metadata = SyncMetadata(lastAttemptAt: nil, lastSuccessfulSyncAt: nil, lastSampleCount: 0,
                                lastImportedCount: 0, lastErrorMessage: nil, initialImportRange: .default)
    metadata.owner = store.accountId.map { TandemSyncOwner(accountId: $0) }
    if !AppLaunchEnvironment.isScreenshotInitialSync && store.hasValidatedCredentials {
      let recent = Date().addingTimeInterval(-45 * 60)
      metadata.lastAttemptAt = recent
      metadata.lastSuccessfulSyncAt = recent
      metadata.syncWatermark = recent.addingTimeInterval(-24 * 60 * 60)
      metadata.lastSampleCount = 48
      metadata.lastPermissionSkippedCount = limitedHealth ? 2 : 0
      metadata.lastImportedCount = AppLaunchEnvironment.isScreenshotSyncSuccess ? 4
        : metadata.lastSampleCount - (metadata.lastPermissionSkippedCount ?? 0)
      metadata.hasSavedRecords = true
      if arguments.contains("--pumpsync-screenshot-ready") {
        // Setup finished from now: the first sync found nothing to copy.
        metadata.lastSampleCount = 0
        metadata.lastImportedCount = 0
        metadata.hasSavedRecords = false
        if arguments.contains("--pumpsync-screenshot-extended-history") {
          let failed = UUID()
          let date = recent.addingTimeInterval(-10 * 86_400)
          let attempts = services.syncCoordinator.attemptStore
          attempts.begin(operationID: failed, trigger: .manual, at: date, historyScopeID: metadata.historyScopeID)
          attempts.finish(operationID: failed, outcome: .failed, reason: .requestFailed, at: date)
        }
      }
    }
    if arguments.contains("--pumpsync-screenshot-recent-syncs"), metadata.lastSuccessfulSyncAt != nil {
      let calendar = Calendar.current
      let now = Date()
      let startOfToday = calendar.startOfDay(for: now)
      let priorToday = startOfToday.addingTimeInterval(now.timeIntervalSince(startOfToday) / 2)
      let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-86_400)
      let older = calendar.date(byAdding: .day, value: -2, to: now) ?? now.addingTimeInterval(-172_800)
      let attempts = services.syncCoordinator.attemptStore
      metadata.lastSuccessfulSyncAt = now
      metadata.lastImportedCount = 39
      let failed = UUID()
      let failedAt = calendar.date(byAdding: .day, value: -1, to: older) ?? older.addingTimeInterval(-86_400)
      attempts.begin(operationID: failed, trigger: .background, at: failedAt, historyScopeID: metadata.historyScopeID)
      attempts.recordFailureKind(operationID: failed, kind: .network)
      attempts.finish(operationID: failed, outcome: .failed, reason: .requestFailed, at: failedAt)
      var completed: [(Date, SyncTriggerReason, Int, Int)] = [
        (older, .background, 8, 7), (yesterday, .background, 19, 18),
        (priorToday, .appOpen, 0, 0), (now, .manual, 48, 39)
      ]
      if arguments.contains("--pumpsync-screenshot-extended-history") {
        for (daysAgo, count) in [(21, 21), (10, 10)] {
          if let date = calendar.date(byAdding: .day, value: -daysAgo, to: now) {
            completed.insert((date, .background, count, count), at: 0)
          }
        }
      }
      for (date, trigger, returned, saved) in completed.sorted(by: { $0.0 < $1.0 }) {
        let id = UUID()
        attempts.begin(operationID: id, trigger: trigger, at: date,
                       historyScopeID: metadata.historyScopeID)
        attempts.recordRetrieval(operationID: id, window: DateInterval(start: date.addingTimeInterval(-86_400), end: date),
                                 returned: returned, duplicates: returned - saved)
        attempts.recordCounts(operationID: id, returned: returned, imported: saved, permissionSkipped: 0)
        attempts.finish(operationID: id, outcome: .completed, reason: .completed, at: date)
      }
    }
    services.syncMetadataStore.applyScreenshotMetadata(metadata)
    if AppLaunchEnvironment.isScreenshotSyncing {
      services.syncCoordinator.applyScreenshotSyncing()
    } else if AppLaunchEnvironment.isScreenshotSyncSuccess {
      services.syncCoordinator.applyScreenshotSuccess(completedAt: metadata.lastSuccessfulSyncAt ?? Date(),
                                                      permissionSkipped: metadata.lastPermissionSkippedCount ?? 0)
    } else if AppLaunchEnvironment.isScreenshotSyncFailure {
      services.syncCoordinator.applyScreenshotFailure()
    } else if arguments.contains("--pumpsync-screenshot-settings-failure") || arguments.contains("--pumpsync-screenshot-connection-failure") {
      await store.invalidateValidation()
      services.syncCoordinator.applyScreenshotFailure(recovery: .account)
    }
    if arguments.contains("--pumpsync-screenshot-unreadable-account") {
      // Simulate damage to the isolated fixture after it has established its own history.
      do {
        try await damageFixtureSignIn(keychain)
        await store.refreshStatus()
      } catch { preconditionFailure("Could not prepare the isolated invalid sign-in") }
    }
    let diagnosticsLogStore = services.diagnosticsLogStore
    let nativeDiagnosticsStore = services.nativeDiagnosticsStore
    diagnosticsLogStore.record(source: .credential, title: "Tandem account validated")
    diagnosticsLogStore.record(source: .sync, title: "Sync completed", message: "Returned 48, imported 48.")
    nativeDiagnosticsStore.applyScreenshotEntries([
      NativeDiagnosticEntry(
        timestamp: Date().addingTimeInterval(-2 * 60 * 60),
        kind: .performance,
        title: "Performance metrics",
        summary: "cumulativeHangTime: 0 ms\nhistogrammedTimeToFirstDraw: nominal",
        appVersion: "1.0.0",
        buildNumber: "1"
      )
    ])
    if ProcessInfo.processInfo.arguments.contains("--pumpsync-screenshot-diagnostics") {
      let now = Date()
      let report = NativeDiagnosticReport.make(from: [
        "applicationTimeMetrics": ["cumulativeForegroundTime": "15 sec"],
        "cpuMetrics": ["cumulativeCPUTime": "1 sec"]
      ], windowStart: now.addingTimeInterval(-86_400), windowEnd: now)
      nativeDiagnosticsStore.applyScreenshotEntries([
        NativeDiagnosticEntry(timestamp: now, kind: .performance, title: "Performance metrics",
          summary: "CPU time: 1 sec", appVersion: "1.0.0", buildNumber: "54", report: report),
        NativeDiagnosticEntry(timestamp: now.addingTimeInterval(-86_400), kind: .performance,
          title: "Legacy performance metrics", summary: "Retained summary", appVersion: "1.0.0", buildNumber: "53")
      ])
      diagnosticsLogStore.clear()
      // A signed-out diagnostics fixture represents events retained from a previous account.
      let scope = store.accountId == nil ? UUID() : services.syncMetadataStore.metadata.historyScopeID
      var attempt = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: now.addingTimeInterval(-5),
                                stage: .recovering, historyScopeID: scope)
      diagnosticsLogStore.record(source: .sync, title: "Owned sync attempt", syncAttempt: attempt)
      attempt.stage = .downloading
      diagnosticsLogStore.record(source: .sync, title: "Owned sync attempt", syncAttempt: attempt)
      attempt.stage = .terminal
      attempt.outcome = .completed
      attempt.reason = .completed
      attempt.returnedCount = 48
      attempt.importedCount = 4
      attempt.completedAt = now
      attempt.durationSeconds = 5
      diagnosticsLogStore.record(source: .sync, title: "Owned sync attempt", syncAttempt: attempt)
    }
    return services
  }
#endif
}

#if DEBUG
private struct ScreenshotDataSource: TandemDataSource {
  let state: String?

  /// Typing this password shows how setup handles a sign-in Tandem rejects.
  static let rejectedPassword = "fixture-rejected"

  func load(_ request: TandemSyncRequest) async throws -> TandemSyncResponse {
    if request.tandem.password == Self.rejectedPassword { throw DirectTandemError.credentialsRejected }
    if state == "loading" { try await Task.sleep(for: .seconds(120)) }
    if AppPreviewDemo.isEnabled {
      let end = request.maxDate ?? Date()
      let start = request.minDate ?? end.addingTimeInterval(-86_400)
      return .init(samples: AppPreviewDemo.samples(from: start, to: end), effectiveMinDate: start, effectiveMaxDate: end,
                   dataSourceMode: .syntheticDemo)
    }
    let start = Date(timeIntervalSince1970: 1_791_158_400)
    let end = start.addingTimeInterval(30 * 60)
    let source = SourceDTO(deviceId: "Synthetic pump", eventIds: [])
    let samples: [SampleDTO] = state == "empty" ? [] : [
      .init(externalId: "fixture-basal", type: "insulin.basal", value: 0.25, unit: "IU",
            startAt: start, endAt: end, metadata: [:], source: source),
      .init(externalId: "fixture-bolus", type: "insulin.bolus", value: 1.2, unit: "IU",
            startAt: end, endAt: end, metadata: [:], source: source),
      .init(externalId: "fixture-carbs", type: "nutrition.carbohydrates", value: 24, unit: "g",
            startAt: end, endAt: end, metadata: [:], source: source)
    ]
    return .init(samples: samples, effectiveMinDate: start, effectiveMaxDate: start.addingTimeInterval(86400),
                 dataSourceMode: .syntheticDemo)
  }
}

@MainActor
private final class ScreenshotHealthPersistence: HealthSamplePersisting {
  let isHealthDataAvailable: Bool
  private var failNextRequest: Bool
  private var status: HKAuthorizationStatus
  private let deniesCarbohydrates: Bool

  init(arguments: [String]) {
    isHealthDataAvailable = !arguments.contains("--pumpsync-screenshot-health-unavailable")
    failNextRequest = arguments.contains("--pumpsync-screenshot-health-error")
    deniesCarbohydrates = arguments.contains("--pumpsync-screenshot-sync-notice")
    if arguments.contains("--pumpsync-screenshot-health-off") {
      status = .sharingDenied
    } else {
      status = arguments.contains("--pumpsync-screenshot-health-setup") ? .notDetermined : .sharingAuthorized
    }
  }

  func requestWriteAuthorization(for _: Set<HKSampleType>) throws {
    if failNextRequest {
      failNextRequest = false
      throw HealthKitError.authorizationDenied
    }
    status = .sharingAuthorized
  }

  func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
    deniesCarbohydrates && type.identifier == HKQuantityTypeIdentifier.dietaryCarbohydrates.rawValue
      ? .sharingDenied : status
  }

  func save(_: [HKQuantitySample], completion: @escaping @Sendable (Bool, Error?) -> Void) {
    completion(false, HealthKitError.writeFailed)
  }
}
#endif
