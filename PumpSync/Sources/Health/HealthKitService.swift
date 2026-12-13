import Foundation
import HealthKit
import Observation

enum InsulinConcentration: String, CaseIterable, Identifiable {
  case u100
  case u200
  case u500

  var id: String { rawValue }

  var title: String {
    switch self {
    case .u100:
      return "U-100"
    case .u200:
      return "U-200"
    case .u500:
      return "U-500"
    }
  }

  var healthMultiplierFactor: Int {
    switch self {
    case .u100:
      return 1
    case .u200:
      return 2
    case .u500:
      return 5
    }
  }

  var healthMultiplier: Decimal {
    Decimal(healthMultiplierFactor)
  }

  func appleHealthValue(forPumpReportedValue value: Decimal) -> Decimal {
    value * healthMultiplier
  }
}

@MainActor
@Observable
final class InsulinConcentrationStore {
  private static let defaultsKey = "insulinConcentration"

  private let defaults: UserDefaults

  private var selection: InsulinConcentration? {
    didSet { defaults.set(selection?.rawValue, forKey: Self.defaultsKey) }
  }

  var concentration: InsulinConcentration {
    get { selection ?? .u100 }
    set { selection = newValue }
  }

  /// Setup must explicitly confirm even the default value before the first import.
  var isConfirmed: Bool { selection != nil }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    selection = defaults.string(forKey: Self.defaultsKey).flatMap(InsulinConcentration.init(rawValue:))
  }

  func resetForAccountChange() {
    selection = nil
  }

  /// Saves the choice made in setup, the standard U-100 included.
  func confirm(_ concentration: InsulinConcentration) {
    self.concentration = concentration
  }
}

@MainActor
@Observable
final class HealthKitService {
  private let currentContext: @MainActor () -> ImportSessionSnapshot?
  private let persistence: HealthSamplePersisting
  private let insulinConcentrationStore: InsulinConcentrationStore
  private let diagnostics: DiagnosticsLogStore?

  private(set) var isRequestingAccess = false
  private(set) var writePermissions = HealthWritePermission.defaultWritePermissions()
  private(set) var errorMessage: String?

  var isAvailable: Bool {
    writePermissions.contains { $0.status != .unavailable }
  }

  var canRequestAccess: Bool {
    writePermissions.contains { $0.status == .notDetermined }
  }

  var hasAnyWritePermission: Bool {
    writePermissions.contains { $0.status == .sharingAuthorized }
  }

  init(
    insulinConcentrationStore: InsulinConcentrationStore = InsulinConcentrationStore(),
    diagnostics: DiagnosticsLogStore? = nil,
    currentContext: @escaping @MainActor () -> ImportSessionSnapshot? = { nil },
    persistence: HealthSamplePersisting = HealthStorePersistence()
  ) {
    self.insulinConcentrationStore = insulinConcentrationStore
    self.diagnostics = diagnostics
    self.currentContext = currentContext
    self.persistence = persistence
  }

  func refreshAuthorizationStatus() {
    let available = persistence.isHealthDataAvailable
    let permissions = HealthWriteSampleKind.allCases.map { kind in
      let status = available
        ? HealthWriteAccessStatus(healthKitStatus: persistence.authorizationStatus(for: kind.quantityType))
        : .unavailable
      return HealthWritePermission(kind: kind, status: status)
    }
    if permissions != writePermissions { writePermissions = permissions }
    if !canRequestAccess { errorMessage = nil }
  }

  /// Only an explicit action in setup or Settings can present the Health sheet.
  /// Both screens use the same request state, including across scene changes.
  func manageWriteAccess() async {
    guard !isRequestingAccess else { return }
    refreshAuthorizationStatus()
    guard canRequestAccess else { return }

    isRequestingAccess = true
    errorMessage = nil
    defer { isRequestingAccess = false }
    do {
      let types = Set<HKSampleType>(HealthWriteSampleKind.allCases.map(\.quantityType))
      try await persistence.requestWriteAuthorization(for: types)
      // A completed sheet says nothing about the user's individual choices.
      refreshAuthorizationStatus()
      let granted = writePermissions.allSatisfy { $0.status == .sharingAuthorized }
      diagnostics?.record(source: .health, severity: granted ? .info : .warning,
                          title: granted ? "Health write access authorized" : "Health authorization incomplete")
    } catch {
      refreshAuthorizationStatus()
      if canRequestAccess {
        errorMessage = String(localized: "PumpSync couldn’t request Apple Health access. Try again.")
      }
      diagnostics?.record(error: error, source: .health, title: "Health authorization request failed")
    }
  }

  var concentration: InsulinConcentration { insulinConcentrationStore.concentration }
  var isConcentrationConfirmed: Bool { insulinConcentrationStore.isConfirmed }

  func resetConcentrationForAccountChange() {
    insulinConcentrationStore.resetForAccountChange()
  }

  /// Returns the subset of samples actually written to Apple Health.
  /// Samples skipped for a missing per-type permission (or an unknown type)
  /// are NOT in the returned array, so callers must not mark them imported —
  /// they need to remain importable after the user later grants that
  /// permission. Authorization prompting deliberately does not happen here:
  /// this runs inside the sync path, including background syncs where system
  /// UI cannot be presented; prompting belongs to the explicit
  /// HealthAccessView flow.
  func save(batch: HealthImportBatch) async throws -> [SampleDTO] {
    let interval = NativePerformance.begin("Health submission")
    defer { NativePerformance.end("Health submission", interval) }
    try HealthImportPolicy.validate(batch: batch, current: currentContext())
    let samples = batch.plan.samples
    try Task.checkCancellation()
    guard !samples.isEmpty else {
      return []
    }

    guard hasAnyWritePermission else {
      throw HealthKitError.authorizationDenied
    }

    var objects: [HKQuantitySample] = []
    var writtenSamples: [SampleDTO] = []
    for sample in samples {
      if let object = makeHealthKitSample(from: sample.original, convertedValue: sample.convertedValue) {
        objects.append(object)
        writtenSamples.append(sample.original)
      }
    }

    guard !objects.isEmpty else {
      return []
    }

    try Task.checkCancellation()
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      do {
        try HealthImportPolicy.validate(batch: batch, current: currentContext())
        // Expiration revokes a lease synchronously, while cancellation of the
        // shared task may still be queued behind this actor's conversion work.
        try Task.checkCancellation()
        guard batch.executionIsValid() else { throw CancellationError() }
      } catch {
        continuation.resume(throwing: error)
        return
      }
      persistence.save(objects) { success, error in
        if let error {
          continuation.resume(throwing: error)
        } else if success {
          continuation.resume()
        } else {
          continuation.resume(throwing: HealthKitError.writeFailed)
        }
      }
    }

    return writtenSamples
  }

  private func makeHealthKitSample(from sample: SampleDTO, convertedValue: Decimal) -> HKQuantitySample? {
    switch sample.type {
    case "insulin.bolus":
      guard canWrite(.insulinDelivery) else {
        return nil
      }
      return insulinSample(sample, reason: .bolus, convertedValue: convertedValue)
    case "insulin.basal":
      guard canWrite(.insulinDelivery) else {
        return nil
      }
      return insulinSample(sample, reason: .basal, convertedValue: convertedValue)
    case "nutrition.carbohydrates":
      guard canWrite(.dietaryCarbohydrates) else {
        return nil
      }
      return carbohydrateSample(sample)
    default:
      return nil
    }
  }

  private func canWrite(_ kind: HealthWriteSampleKind) -> Bool {
    writePermissions.first { $0.kind == kind }?.status == .sharingAuthorized
  }

  private func insulinSample(_ sample: SampleDTO, reason: HKInsulinDeliveryReason, convertedValue: Decimal) -> HKQuantitySample? {
    let type = HealthWriteSampleKind.insulinDelivery.quantityType

    let quantity = HKQuantity(unit: .internationalUnit(), doubleValue: decimalToDouble(convertedValue))
    var metadata = healthKitMetadata(for: sample)
    metadata[HKMetadataKeyInsulinDeliveryReason] = reason.rawValue

    return HKQuantitySample(
      type: type,
      quantity: quantity,
      start: sample.startAt,
      end: sample.endAt,
      metadata: metadata
    )
  }

  private func carbohydrateSample(_ sample: SampleDTO) -> HKQuantitySample? {
    let type = HealthWriteSampleKind.dietaryCarbohydrates.quantityType

    let quantity = HKQuantity(unit: .gram(), doubleValue: decimalToDouble(sample.value))

    return HKQuantitySample(
      type: type,
      quantity: quantity,
      start: sample.startAt,
      end: sample.endAt,
      metadata: healthKitMetadata(for: sample)
    )
  }

  private func healthKitMetadata(for sample: SampleDTO) -> [String: Any] {
    HealthSampleMetadata.values(for: sample)
  }

  private func decimalToDouble(_ value: Decimal) -> Double {
    NSDecimalNumber(decimal: value).doubleValue
  }
}

enum HealthSampleMetadata {
  static func values(for sample: SampleDTO) -> [String: Any] {
    var metadata: [String: Any] = [
      HKMetadataKeyExternalUUID: sample.externalId,
      HKMetadataKeySyncIdentifier: "pumpsync.\(sample.type).\(sample.externalId)",
      HKMetadataKeySyncVersion: 1,
      "PumpSyncSourceDeviceId": sample.source.deviceId,
      "PumpSyncSourceEventIds": sample.source.eventIds.joined(separator: ",")
    ]

    for (key, value) in sample.metadata {
      metadata["PumpSync_\(key)"] = value
    }

    return metadata
  }
}

private extension HealthWriteAccessStatus {
  init(healthKitStatus: HKAuthorizationStatus) {
    switch healthKitStatus {
    case .notDetermined:
      self = .notDetermined
    case .sharingDenied:
      self = .sharingDenied
    case .sharingAuthorized:
      self = .sharingAuthorized
    @unknown default:
      self = .notDetermined
    }
  }
}

enum HealthKitError: LocalizedError {
  case authorizationDenied
  case writeFailed

  var errorDescription: String? {
    switch self {
    case .authorizationDenied:
      return "Apple Health authorization was not granted."
    case .writeFailed:
      return "Apple Health did not confirm the write."
    }
  }
}

private extension HealthWriteSampleKind {
  var quantityType: HKQuantityType {
    switch self {
    case .insulinDelivery: HKQuantityType(.insulinDelivery)
    case .dietaryCarbohydrates: HKQuantityType(.dietaryCarbohydrates)
    }
  }
}

/// Production persistence boundary; policy validation occurs on the caller's
/// main actor immediately before submission, with no suspension in between.
@MainActor
protocol HealthSamplePersisting {
  var isHealthDataAvailable: Bool { get }
  func requestWriteAuthorization(for types: Set<HKSampleType>) async throws
  func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus
  func save(_ samples: [HKQuantitySample], completion: @escaping @Sendable (Bool, Error?) -> Void)
}

@MainActor
private final class HealthStorePersistence: HealthSamplePersisting {
  private let store = HKHealthStore()
  var isHealthDataAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
  func requestWriteAuthorization(for types: Set<HKSampleType>) async throws {
    try await store.requestAuthorization(toShare: types, read: [])
  }
  func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus { store.authorizationStatus(for: type) }
  func save(_ samples: [HKQuantitySample], completion: @escaping @Sendable (Bool, Error?) -> Void) {
    store.save(samples, withCompletion: completion)
  }
}
