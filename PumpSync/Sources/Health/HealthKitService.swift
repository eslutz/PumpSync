import Foundation
import HealthKit
import Observation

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

  var concentration: InsulinConcentration? { insulinConcentrationStore.concentration }
  var isConcentrationConfirmed: Bool { insulinConcentrationStore.isConfirmed }

  func reviewUnboundConcentration() {
    insulinConcentrationStore.requireReviewIfSaved()
  }

  func resetConcentrationForAccountChange() {
    insulinConcentrationStore.resetForAccountChange()
  }

  private var authorizedKinds: Set<HealthWriteSampleKind> {
    Set(writePermissions.compactMap { $0.status == .sharingAuthorized ? $0.kind : nil })
  }

  /// Return only confirmed writes so a later permission grant can backfill
  /// omitted samples. An import must never trigger the authorization sheet.
  func save(batch: HealthImportBatch) async throws -> [SampleDTO] {
    let interval = NativePerformance.begin("Health submission")
    defer { NativePerformance.end("Health submission", interval) }
    try HealthImportPolicy.validate(batch: batch, current: currentContext())
    try Task.checkCancellation()
    guard !batch.plan.samples.isEmpty else { return [] }
    guard hasAnyWritePermission else { throw HealthKitError.authorizationDenied }

    let prepared = try await PreparedHealthSamples.make(from: batch.plan, allowed: authorizedKinds)
    do {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        // Keep these checks and the actual HealthKit submission synchronous.
        // The account, permissions or execution lease can change during preparation.
        do {
          try HealthImportPolicy.validate(batch: batch, current: currentContext())
          refreshAuthorizationStatus()
          guard hasAnyWritePermission, prepared.kinds.isSubset(of: authorizedKinds) else {
            throw HealthKitError.authorizationDenied
          }
          try Task.checkCancellation()
          guard batch.executionIsValid() else { throw CancellationError() }
        } catch {
          continuation.resume(throwing: error)
          return
        }
        guard !prepared.objects.isEmpty else {
          continuation.resume()
          return
        }
        persistence.save(prepared.objects) { success, error in
          if let error {
            continuation.resume(throwing: error)
          } else if success {
            continuation.resume()
          } else {
            continuation.resume(throwing: HealthKitError.writeFailed)
          }
        }
      }
    } catch let error as HKError where error.code == .errorAuthorizationDenied || error.code == .errorAuthorizationNotDetermined {
      refreshAuthorizationStatus()
      throw HealthKitError.authorizationDenied
    }
    return prepared.originals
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

extension HealthWriteSampleKind {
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
