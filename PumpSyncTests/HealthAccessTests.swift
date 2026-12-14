import HealthKit
import XCTest
@testable import PumpSync

@MainActor
final class HealthAccessTests: XCTestCase {
  private func makeTestConcentration() throws -> InsulinConcentrationStore {
    let name = "HealthAccessTests.temporary.\(UUID())"
    let isolated = try XCTUnwrap(UserDefaults(suiteName: name))
    addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
    return InsulinConcentrationStore(defaults: isolated)
  }

  func testOnlyFreshSetupCanSuggestTheStandardConcentration() throws {
    let suiteName = "InsulinConcentrationTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let store = InsulinConcentrationStore(defaults: defaults)

    XCTAssertEqual(store.setupSelection, .u100)
    XCTAssertNil(store.concentration)
  }

  func testUnrecognizedStoredConcentrationNeedsAChoiceEvenAfterRelaunch() throws {
    let name = "InsulinConcentrationTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }

    for value in ["unknown", "", 300, ["invalid"]] as [Any] {
      defaults.set(value, forKey: "insulinConcentration")
      let store = InsulinConcentrationStore(defaults: defaults)
      XCTAssertFalse(store.isConfirmed)
      XCTAssertNil(store.concentration, "An unreadable choice must never silently become U-100")
      XCTAssertNil(store.setupSelection)
      XCTAssertNil(InsulinConcentrationStore(defaults: defaults).concentration)
      store.confirm(.u100)
      XCTAssertTrue(InsulinConcentrationStore(defaults: defaults).isConfirmed)
      XCTAssertEqual(InsulinConcentrationStore(defaults: defaults).concentration, .u100)
    }
  }

  func testUnboundPreferenceSurvivesMigrationButCannotBeUsedBeforeConfirmation() throws {
    let suite = "ConcentrationMigration.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fresh = InsulinConcentrationStore(defaults: defaults)
    fresh.requireReviewIfSaved()
    XCTAssertFalse(fresh.needsAccountReview)
    for original in InsulinConcentration.allCases {
      InsulinConcentrationStore(defaults: defaults).confirm(original)
      let migrated = InsulinConcentrationStore(defaults: defaults)
      migrated.requireReviewIfSaved()
      XCTAssertEqual(defaults.string(forKey: "insulinConcentration"), original.rawValue)
      XCTAssertTrue(migrated.needsAccountReview)
      XCTAssertNil(migrated.concentration)
      XCTAssertNil(migrated.setupSelection)
      XCTAssertFalse(migrated.isConfirmed)
      let reopened = InsulinConcentrationStore(defaults: defaults)
      XCTAssertNil(reopened.concentration)
      XCTAssertFalse(reopened.isConfirmed)
      reopened.confirm(original)
      let confirmed = InsulinConcentrationStore(defaults: defaults)
      XCTAssertEqual(confirmed.concentration, original)
      XCTAssertTrue(confirmed.isConfirmed)
      XCTAssertFalse(confirmed.needsAccountReview)
    }
    let pending = InsulinConcentrationStore(defaults: defaults)
    pending.requireReviewIfSaved()
    pending.resetForAccountChange()
    let disconnected = InsulinConcentrationStore(defaults: defaults)
    XCTAssertFalse(disconnected.needsAccountReview)
    XCTAssertFalse(disconnected.isConfirmed)
    XCTAssertEqual(disconnected.setupSelection, .u100)
    XCTAssertNil(disconnected.concentration)
  }

  func testInsulinConcentrationScalesInsulinForAppleHealth() {
    XCTAssertEqual(InsulinConcentration.u100.appleHealthValue(forPumpReportedValue: 1.25), 1.25)
    XCTAssertEqual(InsulinConcentration.u200.appleHealthValue(forPumpReportedValue: 1.25), 2.5)
    XCTAssertEqual(InsulinConcentration.u500.appleHealthValue(forPumpReportedValue: 1.25), 6.25)
  }

  func testInsulinConcentrationStorePersistsSelection() throws {
    let suiteName = "InsulinConcentrationTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }
    let store = InsulinConcentrationStore(defaults: defaults)

    store.concentration = .u500

    XCTAssertEqual(InsulinConcentrationStore(defaults: defaults).concentration, .u500)
  }

  func testInsulinConcentrationNeedsConfirmingUntilChosen() throws {
    let suiteName = "InsulinConcentrationTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }
    let store = InsulinConcentrationStore(defaults: defaults)
    XCTAssertFalse(store.isConfirmed, "The U-100 default is not a choice")
    XCTAssertFalse(InsulinConcentrationStore(defaults: defaults).isConfirmed)

    store.confirm(.u100)

    XCTAssertTrue(store.isConfirmed)
    let reloaded = InsulinConcentrationStore(defaults: defaults)
    XCTAssertTrue(reloaded.isConfirmed, "Confirming the standard value persists too")
    XCTAssertEqual(reloaded.concentration, .u100)
  }

  func testInsulinConcentrationChosenInSettingsCountsAsConfirmed() throws {
    let suiteName = "InsulinConcentrationTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }
    InsulinConcentrationStore(defaults: defaults).concentration = .u200

    let reloaded = InsulinConcentrationStore(defaults: defaults)

    XCTAssertTrue(reloaded.isConfirmed)
    XCTAssertEqual(reloaded.concentration, .u200)
  }

  func testAccountChangeClearsConcentrationConfirmationAcrossRelaunch() throws {
    let name = "InsulinConcentrationTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = InsulinConcentrationStore(defaults: defaults)
    store.confirm(.u500)
    store.resetForAccountChange()
    XCTAssertFalse(store.isConfirmed)
    let reopened = InsulinConcentrationStore(defaults: defaults)
    XCTAssertFalse(reopened.isConfirmed)
    XCTAssertEqual(reopened.setupSelection, .u100)
    XCTAssertNil(reopened.concentration)
  }

  func testWritePermissionRowsDescribeAccess() {
    let permissions = HealthWritePermission.defaultWritePermissions(
      statuses: [
        .insulinDelivery: .sharingAuthorized,
        .dietaryCarbohydrates: .sharingDenied
      ]
    )

    XCTAssertEqual(permissions.map(\.title), ["Insulin delivery", "Carbohydrates"])
    XCTAssertEqual(permissions.map(\.statusDescription), ["Allowed", "Off"])
    XCTAssertEqual(HealthAccessCopy.footer(for: permissions),
                   "Carbohydrate records are skipped while this is off. PumpSync never reads Apple Health data.")
  }

  func testHealthAccessInstructionsAreReadableSteps() {
    for (device, profile) in [
      (DeviceCopy.Device.iPhone, "In Apple Health, tap Summary, then your picture or initials."),
      (.iPad, "In Apple Health, tap Summary in the sidebar, then Profile.")
    ] {
      let steps = [profile, "Tap Apps under Privacy, then PumpSync."]
      XCTAssertEqual(DeviceCopy.healthAppInstructions(device, for: .settings), steps + ["Turn each permission on or off."])
      XCTAssertEqual(DeviceCopy.healthAppInstructions(device, for: .setup),
                     steps + ["Turn on Insulin Delivery, Carbohydrates, or both."])
    }
  }

  func testHealthWritesKeepOnlyStableIdentifiersAndDeliveryReasons() async throws {
    // The original rate is in the pump report's scale. It cannot describe
    // the quantity after a concentration conversion.
    let data = Data(#"""
    {"events":[
      {"eventCode":3,"sequenceNumber":1,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"commandedBasalRate":1}},
      {"eventCode":64,"sequenceNumber":2,"pumpDateTime":"2026-11-01T08:15:00","eventProperties":{"bolusId":9,"carbAmount":12}},
      {"eventCode":20,"sequenceNumber":3,"pumpDateTime":"2026-11-01T08:20:00","eventProperties":{"bolusId":9,"insulinDelivered":1}},
      {"eventCode":3,"sequenceNumber":4,"pumpDateTime":"2026-11-01T09:00:00","eventProperties":{"commandedBasalRate":0}}
    ]}
    """#.utf8)
    let start = try XCTUnwrap(JSONCodec.parseDate("2026-11-01T08:00:00Z"))
    let end = start.addingTimeInterval(3_600)
    let samples = try TandemPumpReports.samples(data, pump: "private-assignment", zone: .gmt, window: start...end)
    let response = TandemSyncResponse(samples: samples, effectiveMinDate: start, effectiveMaxDate: end, dataSourceMode: .tandemSource)
    let context = ImportSessionSnapshot(accountId: UUID(), credentialRevision: 1)
    let plan = try ImportPlanner.makePlan(response: response, context: context, concentration: .u200)
    let prepared = try await PreparedHealthSamples.make(from: plan, allowed: [.insulinDelivery, .dietaryCarbohydrates])

    XCTAssertEqual(prepared.originals, samples, "Duplicate checks need the original source identities")
    XCTAssertEqual(samples.map(\.type), ["insulin.basal", "nutrition.carbohydrates", "insulin.bolus"])
    XCTAssertEqual(prepared.objects.count, 3)
    for (source, object) in zip(prepared.originals, prepared.objects) {
      let metadata = try XCTUnwrap(object.metadata)
      var expected: Set<String> = [HKMetadataKeySyncIdentifier, HKMetadataKeySyncVersion, HKMetadataKeyExternalUUID]
      if source.type == "nutrition.carbohydrates" {
        XCTAssertEqual(object.quantity.doubleValue(for: .gram()), 12)
      } else {
        XCTAssertEqual(object.quantity.doubleValue(for: .internationalUnit()), 2)
        expected.insert(HKMetadataKeyInsulinDeliveryReason)
      }
      if source.type == "insulin.basal" {
        XCTAssertEqual(source.metadata["rateIUPerHour"], "1")
        XCTAssertNil(metadata["PumpSync_rateIUPerHour"])
      }
      XCTAssertEqual(metadata[HKMetadataKeyExternalUUID] as? String, source.externalId)
      XCTAssertEqual(metadata[HKMetadataKeySyncIdentifier] as? String, "pumpsync.\(source.type).\(source.externalId)")
      XCTAssertEqual(metadata[HKMetadataKeySyncVersion] as? Int, 1)
      XCTAssertEqual(Set(metadata.keys), expected, source.type)
    }
  }

  func testHealthSampleMetadataUsesStableSyncIdentity() {
    let sample = SampleDTO(
      externalId: "event-123",
      type: "nutrition.carbohydrates",
      value: 12,
      unit: "g",
      startAt: Date(timeIntervalSince1970: 1_000),
      endAt: Date(timeIntervalSince1970: 1_000),
      metadata: ["futureField": "local-only"],
      source: SourceDTO(deviceId: "pump-1", eventIds: ["event-123"])
    )

    let metadata = HealthSampleMetadata.values(for: sample)

    XCTAssertEqual(Set(metadata.keys), [HKMetadataKeySyncIdentifier, HKMetadataKeySyncVersion, HKMetadataKeyExternalUUID])
    XCTAssertEqual(metadata[HKMetadataKeySyncIdentifier] as? String, "pumpsync.nutrition.carbohydrates.event-123")
    XCTAssertEqual(metadata[HKMetadataKeySyncVersion] as? Int, 1)
  }
}

@MainActor
private final class RecordingHealthPersistence: HealthSamplePersisting {
  var saved: [HKQuantitySample] = []
  var permitsInsulin = true
  var permitsCarbs = false
  var saveError: Error?
  var onSave: (() -> Void)?
  var isHealthDataAvailable = true
  var isUndecided = false
  var requestError: Error?
  var onRequest: (() async -> Void)?
  var requestedTypes: [Set<HKSampleType>] = []

  func requestWriteAuthorization(for types: Set<HKSampleType>) async throws {
    requestedTypes.append(types)
    await onRequest?()
    if let requestError { throw requestError }
    isUndecided = false
  }

  func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
    if isUndecided { return .notDetermined }
    switch type.identifier {
    case HKQuantityTypeIdentifier.insulinDelivery.rawValue: return permitsInsulin ? .sharingAuthorized : .sharingDenied
    case HKQuantityTypeIdentifier.dietaryCarbohydrates.rawValue: return permitsCarbs ? .sharingAuthorized : .sharingDenied
    default: return .sharingDenied
    }
  }
  func save(_ samples: [HKQuantitySample], completion: @escaping @Sendable (Bool, Error?) -> Void) {
    onSave?()
    if let saveError { return completion(false, saveError) }
    saved.append(contentsOf: samples)
    completion(true, nil)
  }
}

extension HealthAccessTests {
  func testUnavailableHealthNeverPromptsAndCanRecover() async throws {
    let store = RecordingHealthPersistence()
    store.isHealthDataAvailable = false
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), persistence: store)
    await service.manageWriteAccess()
    XCTAssertFalse(service.isAvailable)
    XCTAssertFalse(service.canRequestAccess)
    XCTAssertFalse(service.hasAnyWritePermission)
    XCTAssertTrue(service.writePermissions.allSatisfy { $0.status == .unavailable })
    XCTAssertTrue(store.requestedTypes.isEmpty)
    store.isHealthDataAvailable = true
    service.refreshAuthorizationStatus()
    XCTAssertTrue(service.isAvailable)
    XCTAssertTrue(service.hasAnyWritePermission)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testFailedAuthorizationIsVisibleAndCanRetryWithoutLeakingDetails() async throws {
    let store = RecordingHealthPersistence()
    store.isUndecided = true
    store.requestError = NSError(domain: "test", code: 42, userInfo: [NSLocalizedDescriptionKey: "private-marker"])
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), persistence: store)
    await service.manageWriteAccess()
    XCTAssertTrue(service.canRequestAccess)
    XCTAssertFalse(service.isRequestingAccess)
    XCTAssertNotNil(service.errorMessage)
    XCTAssertFalse(service.errorMessage?.contains("private-marker") ?? true)

    store.requestError = nil
    await service.manageWriteAccess()
    XCTAssertNil(service.errorMessage)
    XCTAssertEqual(store.requestedTypes.count, 2)
    XCTAssertEqual(store.requestedTypes.first?.map(\.identifier).sorted(),
                   [HKQuantityTypeIdentifier.insulinDelivery.rawValue, HKQuantityTypeIdentifier.dietaryCarbohydrates.rawValue].sorted())
    XCTAssertEqual(service.writePermissions.map(\.status), [.sharingAuthorized, .sharingDenied])
    XCTAssertTrue(service.hasAnyWritePermission)
    XCTAssertFalse(service.canRequestAccess)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testDiagnosticsTreatEitherHealthWritePermissionAsUsable() async throws {
    let name = "HealthAccessTests.permissions.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let log = DiagnosticsLogStore(defaults: defaults)
    let store = RecordingHealthPersistence()
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), diagnostics: log, persistence: store)
    for (insulin, carbs) in [(false, true), (true, false), (true, true), (false, false)] {
      store.isUndecided = true
      store.permitsInsulin = insulin
      store.permitsCarbs = carbs
      await service.manageWriteAccess()
      let entry = try XCTUnwrap(log.entries.first)
      XCTAssertEqual(service.hasAnyWritePermission, insulin || carbs)
      XCTAssertEqual(entry.severity, insulin || carbs ? .info : .warning)
      let expected = insulin || carbs ? "Apple Health write access granted" : "No Apple Health write access granted"
      XCTAssertEqual(entry.title, expected)
    }
    XCTAssertEqual(log.entries.count, 4)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testAuthorizationDoesNotReenterOrPromptAfterDenial() async throws {
    let store = RecordingHealthPersistence()
    store.isUndecided = true
    store.permitsInsulin = false
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), persistence: store)
    store.onRequest = { [weak service, weak store] in
      store?.onRequest = nil
      XCTAssertTrue(service?.isRequestingAccess == true)
      await service?.manageWriteAccess()
    }
    await service.manageWriteAccess()
    XCTAssertFalse(service.isRequestingAccess)
    XCTAssertFalse(service.hasAnyWritePermission)
    XCTAssertFalse(service.canRequestAccess)
    XCTAssertNil(service.errorMessage)
    await service.manageWriteAccess()
    XCTAssertEqual(store.requestedTypes.count, 1)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testForegroundReturnRefreshesChangedWritePermissionsWithoutSaving() async throws {
    let persistence = RecordingHealthPersistence()
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), persistence: persistence)
    var refreshes = 0
    let recovery = ForegroundRecoveryController(setVisible: { _ in }) {
      service.refreshAuthorizationStatus()
      refreshes += 1
    }
    recovery.setScenePhase(.active)
    let firstDeadline = Date().addingTimeInterval(2)
    while refreshes < 1, Date() < firstDeadline { await Task.yield() }
    XCTAssertTrue(service.hasAnyWritePermission)
    recovery.setScenePhase(.background)
    persistence.permitsInsulin = false
    recovery.setScenePhase(.active)
    let secondDeadline = Date().addingTimeInterval(2)
    while refreshes < 2, Date() < secondDeadline { await Task.yield() }
    XCTAssertEqual(refreshes, 2)
    XCTAssertFalse(service.hasAnyWritePermission)
    XCTAssertTrue(persistence.saved.isEmpty)
  }

  func testAdapterOmitsDeniedTypeAndOnlyReturnsConfirmedAuthorizedSamples() async throws {
    let context = ImportSessionSnapshot(accountId: UUID(), credentialRevision: 1, dataSourceMode: .tandemSource)
    let insulin = SampleDTO(externalId: "insulin", type: "insulin.bolus", value: 1, unit: "IU", startAt: Date(timeIntervalSince1970: 100), endAt: Date(timeIntervalSince1970: 100), metadata: [:], source: SourceDTO(deviceId: "pump", eventIds: ["insulin"]))
    let carbs = SampleDTO(externalId: "carbs", type: "nutrition.carbohydrates", value: 12, unit: "g", startAt: Date(timeIntervalSince1970: 100), endAt: Date(timeIntervalSince1970: 100), metadata: [:], source: SourceDTO(deviceId: "pump", eventIds: ["carbs"]))
    let plan = try ImportPlanner.makePlan(response: TandemSyncResponse(samples: [insulin, carbs], effectiveMinDate: .distantPast, effectiveMaxDate: .distantFuture, dataSourceMode: .tandemSource), context: context, concentration: .u100)
    let persistence = RecordingHealthPersistence()
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), currentContext: { context }, persistence: persistence)
    service.refreshAuthorizationStatus()
    let written = try await service.save(batch: HealthImportPolicy.authorize(plan: plan, current: context))
    XCTAssertEqual(written, [insulin])
    XCTAssertEqual(persistence.saved.count, 1)
  }

  func testAdapterRechecksTypePermissionsImmediatelyBeforeSubmitting() async throws {
    let persistence = RecordingHealthPersistence()
    persistence.permitsCarbs = true
    let batch = try makeMixedBatch()
    var contextReads = 0
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), currentContext: {
      contextReads += 1
      if contextReads == 2 { persistence.permitsInsulin = false }
      return batch.plan.context
    }, persistence: persistence)
    service.refreshAuthorizationStatus()

    do {
      _ = try await service.save(batch: batch)
      XCTFail("Do not submit a batch containing a newly denied type")
    } catch HealthKitError.authorizationDenied {}
    XCTAssertTrue(persistence.saved.isEmpty)
    XCTAssertTrue(service.hasAnyWritePermission)
    XCTAssertEqual(service.writePermissions.first { $0.kind == .insulinDelivery }?.status, .sharingDenied)
    XCTAssertTrue(persistence.requestedTypes.isEmpty)

    let retried = try await service.save(batch: batch)
    XCTAssertEqual(retried.map(\.externalId), ["carbs"])
    XCTAssertEqual(persistence.saved.count, 1)
    let carbs = try XCTUnwrap(persistence.saved.first { $0.quantityType == HKQuantityType(.dietaryCarbohydrates) })
    XCTAssertEqual(carbs.quantity.doubleValue(for: .gram()), 12)
  }

  func testNativeHealthAuthorizationErrorsRefreshPermissionsAndNeverPromptDuringSync() async throws {
    for code in [HKError.Code.errorAuthorizationDenied, .errorAuthorizationNotDetermined] {
      let persistence = RecordingHealthPersistence()
      persistence.saveError = NSError(domain: HKErrorDomain, code: code.rawValue)
      persistence.onSave = { [weak persistence] in persistence?.permitsInsulin = false }
      let batch = try makeMixedBatch()
      let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), currentContext: { batch.plan.context }, persistence: persistence)
      service.refreshAuthorizationStatus()
      do {
        _ = try await service.save(batch: batch)
        XCTFail("A failed Health submission must not be counted")
      } catch HealthKitError.authorizationDenied {}
      XCTAssertFalse(service.hasAnyWritePermission)
      XCTAssertTrue(persistence.saved.isEmpty)
      XCTAssertTrue(persistence.requestedTypes.isEmpty)
    }
  }

  func testHealthObjectsRetainUnitsReasonsAndStableMetadataAcrossConversion() async throws {
    let persistence = RecordingHealthPersistence()
    persistence.permitsCarbs = true
    let batch = try makeMixedBatch()
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), currentContext: { batch.plan.context }, persistence: persistence)
    service.refreshAuthorizationStatus()
    let written = try await service.save(batch: batch)
    XCTAssertEqual(written.map(\.externalId), ["basal", "bolus", "carbs"])
    XCTAssertEqual(persistence.saved.count, 3)
    for (original, saved) in zip(written, persistence.saved) {
      XCTAssertEqual(saved.startDate, original.startAt)
      XCTAssertEqual(saved.endDate, original.endAt)
      XCTAssertEqual(saved.metadata?[HKMetadataKeySyncIdentifier] as? String, "pumpsync.\(original.type).\(original.externalId)")
      XCTAssertEqual(saved.metadata?[HKMetadataKeySyncVersion] as? Int, 1)
      if original.type == "nutrition.carbohydrates" {
        XCTAssertEqual(saved.quantity.doubleValue(for: .gram()), 12)
        XCTAssertNil(saved.metadata?[HKMetadataKeyInsulinDeliveryReason])
      } else {
        let reason: HKInsulinDeliveryReason = original.type == "insulin.basal" ? .basal : .bolus
        XCTAssertEqual(saved.quantity.doubleValue(for: .internationalUnit()), 2.5)
        XCTAssertEqual(saved.metadata?[HKMetadataKeyInsulinDeliveryReason] as? Int, reason.rawValue)
      }
    }
  }

  private func makeMixedBatch() throws -> HealthImportBatch {
    let context = ImportSessionSnapshot(accountId: UUID(), credentialRevision: 1)
    let samples = ["basal", "bolus", "carbs"].map { id in
      let carbs = id == "carbs"
      return SampleDTO(externalId: id, type: carbs ? "nutrition.carbohydrates" : "insulin.\(id)",
                       value: carbs ? 12 : 1.25, unit: carbs ? "g" : "IU",
                       startAt: Date(timeIntervalSince1970: id == "basal" ? 50 : 100),
                       endAt: Date(timeIntervalSince1970: 100), metadata: [:],
                       source: SourceDTO(deviceId: "fixture", eventIds: [id]))
    }
    let response = TandemSyncResponse(samples: samples, effectiveMinDate: .distantPast,
                                      effectiveMaxDate: .distantFuture, dataSourceMode: .tandemSource)
    let plan = try ImportPlanner.makePlan(response: response, context: context, concentration: .u200)
    return try HealthImportPolicy.authorize(plan: plan, current: context)
  }

  func testAdapterRechecksContextAtFinalSubmissionAndDoesNotPersistStaleBatch() async throws {
    let context = ImportSessionSnapshot(accountId: UUID(), credentialRevision: 1, dataSourceMode: .tandemSource)
    let sample = SampleDTO(externalId: "one", type: "insulin.bolus", value: 1.25, unit: "IU", startAt: Date(timeIntervalSince1970: 100), endAt: Date(timeIntervalSince1970: 100), metadata: [:], source: SourceDTO(deviceId: "pump", eventIds: ["one"]))
    let plan = try ImportPlanner.makePlan(response: TandemSyncResponse(samples: [sample], effectiveMinDate: .distantPast, effectiveMaxDate: .distantFuture, dataSourceMode: .tandemSource), context: context, concentration: .u500)
    let batch = try HealthImportPolicy.authorize(plan: plan, current: context)
    let persistence = RecordingHealthPersistence()
    var reads = 0
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), currentContext: {
      reads += 1
      return reads == 1 ? context : nil
    }, persistence: persistence)
    service.refreshAuthorizationStatus()
    do { _ = try await service.save(batch: batch); XCTFail("Stale context must fail") } catch {}
    XCTAssertTrue(persistence.saved.isEmpty)
    XCTAssertEqual(reads, 2)
  }

  func testAdapterRechecksExecutionLeaseAfterConversionWithoutTaskCancellation() async throws {
    let context = ImportSessionSnapshot(accountId: UUID(), credentialRevision: 1, dataSourceMode: .tandemSource)
    let sample = SampleDTO(externalId: "one", type: "insulin.bolus", value: 1.25, unit: "IU", startAt: Date(timeIntervalSince1970: 100), endAt: Date(timeIntervalSince1970: 100), metadata: [:], source: SourceDTO(deviceId: "pump", eventIds: ["one"]))
    let plan = try ImportPlanner.makePlan(response: TandemSyncResponse(samples: [sample], effectiveMinDate: .distantPast, effectiveMaxDate: .distantFuture, dataSourceMode: .tandemSource), context: context, concentration: .u500)
    let lease = SyncExecutionLease(kind: .background, deadline: Date().addingTimeInterval(30))
    let batch = try HealthImportPolicy.authorize(plan: plan, current: context, executionIsValid: { lease.isValid })
    let persistence = RecordingHealthPersistence()
    var reads = 0
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), currentContext: {
      reads += 1
      if reads == 2 { lease.revoke() }
      return context
    }, persistence: persistence)
    service.refreshAuthorizationStatus()
    do {
      _ = try await service.save(batch: batch)
      XCTFail("A revoked execution must not submit new Health writes")
    } catch { XCTAssertTrue(error is CancellationError) }
    XCTAssertFalse(Task.isCancelled)
    XCTAssertEqual(reads, 2)
    XCTAssertTrue(persistence.saved.isEmpty)
  }

  func testAdapterPersistsCapturedConvertedValueExactlyOnceAndReturnsConfirmedOriginal() async throws {
    let context = ImportSessionSnapshot(accountId: UUID(), credentialRevision: 1, dataSourceMode: .tandemSource)
    let sample = SampleDTO(externalId: "one", type: "insulin.bolus", value: 1.25, unit: "IU", startAt: Date(timeIntervalSince1970: 100), endAt: Date(timeIntervalSince1970: 100), metadata: [:], source: SourceDTO(deviceId: "pump", eventIds: ["one"]))
    let plan = try ImportPlanner.makePlan(response: TandemSyncResponse(samples: [sample], effectiveMinDate: .distantPast, effectiveMaxDate: .distantFuture, dataSourceMode: .tandemSource), context: context, concentration: .u500)
    let persistence = RecordingHealthPersistence()
    let service = HealthKitService(insulinConcentrationStore: try makeTestConcentration(), currentContext: { context }, persistence: persistence)
    service.refreshAuthorizationStatus()
    let written = try await service.save(batch: HealthImportPolicy.authorize(plan: plan, current: context))
    XCTAssertEqual(written, [sample])
    XCTAssertEqual(persistence.saved.count, 1)
    XCTAssertEqual(persistence.saved.first?.quantity.doubleValue(for: .internationalUnit()), 6.25)
  }
}
