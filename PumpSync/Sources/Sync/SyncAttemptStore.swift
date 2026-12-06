import Foundation
import Observation

enum SyncAttemptStage: String, Codable { case recovering, validating, downloading, updatingHealth, terminal }
enum SyncImportCheckpoint: String, Codable {
  case healthSaveStarted, healthSaveCompleted, ledgerCommitStarted, ledgerCommitCompleted, metadataCommitted
}

enum SyncAttemptOutcome: String, Codable { case completed, skipped, blocked, deferred, canceled, contextReplaced, failed, interrupted }
/// The associated value in a persisted recovery reason was a string enum.
enum LegacyRecoveryReason: String, Codable {
  case uncertainSubmission, commitPending, invalidationIncomplete, storageUnavailable, networkUnavailable
  case appAttestUnavailable, appAttestTimedOut, proofOperationInProgress, missingEntitlement
  case interactiveRecoveryRequired, configurationInvalid, connectionReplaced, authenticationRejected
  case deviceProofRejected, backendRejected, invalidDeviceKey, unverifiedSource, unavailable
}

enum SyncAttemptReason: Codable, Equatable {
  case completed, fresh, credentials, healthPermission, unverifiedSource, executionLeaseExpired
  case rateLimited, canceled, contextReplaced, requestFailed, proofUnavailable, processInterrupted, awaitingSetup
  case recovery(LegacyRecoveryReason)

  var description: String {
    switch self {
    case .recovery(let reason): return reason.rawValue
    case .completed: return "completed"
    case .fresh: return "fresh"
    case .credentials: return "credentials"
    case .healthPermission: return "healthPermission"
    case .unverifiedSource: return "unverifiedSource"
    case .executionLeaseExpired: return "executionLeaseExpired"
    case .canceled: return "canceled"
    case .contextReplaced: return "contextReplaced"
    case .requestFailed: return "requestFailed"
    case .rateLimited: return "rateLimited"
    case .proofUnavailable: return "proofUnavailable"
    case .processInterrupted: return "processInterrupted"
    case .awaitingSetup: return "awaitingSetup"
    }
  }
}

/// Only operation-local IDs and allowlisted categories enter this record.
/// Account/connection IDs, request payloads and error descriptions have no field.
struct SyncAttempt: Codable, Equatable {
  let operationID: UUID
  let trigger: SyncTriggerReason
  let startedAt: Date
  var stage: SyncAttemptStage
  var outcome: SyncAttemptOutcome?
  var reason: SyncAttemptReason?
  var durationSeconds: TimeInterval?
  var backendCorrelationID: String?
  var requestLinks: [SyncRequestLink] = []
  var droppedRequestLinkCount = 0
  var historyScopeID: UUID? = nil
  var completedAt: Date? = nil
  var returnedCount: Int? = nil
  var importedCount: Int? = nil
  var permissionSkippedCount: Int? = nil
  var retrievedWindow: DateInterval? = nil
  var duplicateCount: Int? = nil
  /// The kind of failure shown to people; no error text is kept.
  var failureKind: SyncFailureKind? = nil
  var importCheckpoint: SyncImportCheckpoint? = nil
  var lastObservedAt: Date? = nil
  var interruptionDetectedAt: Date? = nil
  var protectedDataAvailable: Bool? = nil
}

extension SyncAttempt {
  private enum CodingKeys: String, CodingKey {
    case retrievedWindow, duplicateCount, failureKind
    case operationID, trigger, startedAt, stage, outcome, reason, durationSeconds, backendCorrelationID, requestLinks, droppedRequestLinkCount, historyScopeID, completedAt, returnedCount, importedCount, permissionSkippedCount, importCheckpoint, lastObservedAt, interruptionDetectedAt, protectedDataAvailable
  }

  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    protectedDataAvailable = try values.decodeIfPresent(Bool.self, forKey: .protectedDataAvailable)
    importCheckpoint = try values.decodeIfPresent(SyncImportCheckpoint.self, forKey: .importCheckpoint)
    lastObservedAt = try values.decodeIfPresent(Date.self, forKey: .lastObservedAt)
    interruptionDetectedAt = try values.decodeIfPresent(Date.self, forKey: .interruptionDetectedAt)
    historyScopeID = try values.decodeIfPresent(UUID.self, forKey: .historyScopeID)
    completedAt = try values.decodeIfPresent(Date.self, forKey: .completedAt)
    returnedCount = try values.decodeIfPresent(Int.self, forKey: .returnedCount)
    retrievedWindow = try values.decodeIfPresent(DateInterval.self, forKey: .retrievedWindow)
    duplicateCount = try values.decodeIfPresent(Int.self, forKey: .duplicateCount)
    failureKind = try values.decodeIfPresent(SyncFailureKind.self, forKey: .failureKind)
    importedCount = try values.decodeIfPresent(Int.self, forKey: .importedCount)
    permissionSkippedCount = try values.decodeIfPresent(Int.self, forKey: .permissionSkippedCount)
    operationID = try values.decode(UUID.self, forKey: .operationID)
    trigger = try values.decode(SyncTriggerReason.self, forKey: .trigger)
    startedAt = try values.decode(Date.self, forKey: .startedAt)
    stage = try values.decode(SyncAttemptStage.self, forKey: .stage)
    outcome = try values.decodeIfPresent(SyncAttemptOutcome.self, forKey: .outcome)
    reason = try values.decodeIfPresent(SyncAttemptReason.self, forKey: .reason)
    durationSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .durationSeconds)
    backendCorrelationID = SyncRequestLink.safeReference(try values.decodeIfPresent(String.self, forKey: .backendCorrelationID))
    let legacyLinks = try values.decodeIfPresent([SyncRequestLink].self, forKey: .requestLinks) ?? []
    requestLinks = legacyLinks.prefix(32).compactMap { legacy in
      guard UUID(uuidString: legacy.requestID) != nil else { return nil }
      var link = legacy
      link.backendCorrelationID = SyncRequestLink.safeReference(legacy.backendCorrelationID)
      link.traceID = SyncRequestLink.safeTrace(legacy.traceID)
      return link
    }
    droppedRequestLinkCount = max(0, try values.decodeIfPresent(Int.self, forKey: .droppedRequestLinkCount) ?? 0)
  }
}

@MainActor
@Observable
final class SyncAttemptStore {
  private struct State: Codable { var history: [SyncAttempt] = []; var active: SyncAttempt? }
  private static let key = "sync-attempt-history-v1"
  static let retentionDays = 30

  private static func retainedHistory(_ history: [SyncAttempt], now: Date) -> [SyncAttempt] {
    let calendar = Calendar.current
    guard let cutoff = calendar.date(byAdding: .day, value: 1 - retentionDays, to: calendar.startOfDay(for: now))
    else { return history }
    return history.filter { ($0.completedAt ?? $0.startedAt) >= cutoff }
  }
  private let defaults: UserDefaults
  private let diagnostics: DiagnosticsLogStore?
  private(set) var history: [SyncAttempt]
  private(set) var active: SyncAttempt?

  init(defaults: UserDefaults = .standard, diagnostics: DiagnosticsLogStore? = nil, now: Date = Date()) {
    self.defaults = defaults
    self.diagnostics = diagnostics
    let state = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    history = Self.retainedHistory(state.history, now: now)
    active = state.active
    if let interrupted = active {
      finish(operationID: interrupted.operationID, outcome: .interrupted, reason: .processInterrupted, at: now)
    } else if history.count != state.history.count {
      persist()
    }
  }

  func begin(operationID: UUID, trigger: SyncTriggerReason, at: Date = Date(), historyScopeID: UUID? = nil) {
    guard active == nil else { return }
    active = SyncAttempt(operationID: operationID, trigger: trigger, startedAt: at, stage: .validating)
    active?.lastObservedAt = at
    active?.historyScopeID = historyScopeID
    persistAndLog()
  }

  func advance(operationID: UUID, stage: SyncAttemptStage, at: Date = Date()) {
    guard active?.operationID == operationID else { return }
    active?.stage = stage
    active?.lastObservedAt = at
    persistAndLog()
  }

  func checkpoint(operationID: UUID, checkpoint: SyncImportCheckpoint, at: Date = Date()) {
    guard active?.operationID == operationID else { return }
    active?.protectedDataAvailable = AppSystemServices.isProtectedDataAvailable
    active?.importCheckpoint = checkpoint
    active?.lastObservedAt = at
    persistAndLog()
  }

  func recordRetrieval(operationID: UUID, window: DateInterval, returned: Int, duplicates: Int) {
    guard active?.operationID == operationID else { return }
    active?.returnedCount = returned
    active?.retrievedWindow = window
    active?.duplicateCount = duplicates
    persist()
  }

  func recordCounts(operationID: UUID, returned: Int, imported: Int?, permissionSkipped: Int?) {
    guard active?.operationID == operationID else { return }
    active?.returnedCount = returned
    active?.importedCount = imported
    active?.permissionSkippedCount = permissionSkipped
    persist()
  }

  func recordFailureKind(operationID: UUID, kind: SyncFailureKind) {
    guard active?.operationID == operationID else { return }
    active?.failureKind = kind
    persist()
  }

  func finish(operationID: UUID, outcome: SyncAttemptOutcome, reason: SyncAttemptReason, at: Date = Date()) {
    guard var attempt = active, attempt.operationID == operationID else { return }
    // Restart detection is not an observed end time. Preserve the last durable
    // checkpoint and keep execution duration unknown rather than including downtime.
    if outcome == .interrupted {
      attempt.interruptionDetectedAt = at
      attempt.completedAt = nil
      attempt.durationSeconds = nil
    } else {
      attempt.completedAt = at
      attempt.durationSeconds = max(0, at.timeIntervalSince(attempt.startedAt))
    }
    attempt.outcome = outcome
    attempt.reason = reason
    history.insert(attempt, at: 0)
    history = Self.retainedHistory(history, now: at)
    active = nil
    persist()
    log(attempt)
  }

  func finish(operationID: UUID, result: SyncRunOutcome) {
    switch result {
    case .completed: finish(operationID: operationID, outcome: .completed, reason: .completed)
    case .skippedFresh: finish(operationID: operationID, outcome: .skipped, reason: .fresh)
    case .blocked(let reason):
      switch reason {
      case .credentials: finish(operationID: operationID, outcome: .blocked, reason: .credentials)
      case .healthPermission: finish(operationID: operationID, outcome: .blocked, reason: .healthPermission)
      case .unverifiedSource: finish(operationID: operationID, outcome: .blocked, reason: .unverifiedSource)
      }
    case .deferred(let reason):
      switch reason {
      case .rateLimited: finish(operationID: operationID, outcome: .deferred, reason: .rateLimited)
      case .executionLeaseExpired: finish(operationID: operationID, outcome: .deferred, reason: .executionLeaseExpired)
      case .awaitingSetup: finish(operationID: operationID, outcome: .deferred, reason: .awaitingSetup)
      }
    case .canceled: finish(operationID: operationID, outcome: .canceled, reason: .canceled)
    case .contextReplaced: finish(operationID: operationID, outcome: .contextReplaced, reason: .contextReplaced)
    case .failed: finish(operationID: operationID, outcome: .failed, reason: .requestFailed)
    }
  }

  private func persistAndLog() { persist(); if let active { log(active) } }
  private func persist() {
    if let data = try? JSONEncoder().encode(State(history: history, active: active)) { defaults.set(data, forKey: Self.key) }
  }
  private func log(_ attempt: SyncAttempt) {
    diagnostics?.record(source: .sync, title: "Owned sync attempt", message: Self.description(attempt), syncAttempt: attempt)
  }
  nonisolated static func description(_ attempt: SyncAttempt) -> String {
    let links = attempt.requestLinks.map {
      "request=\($0.requestID),endpoint=\($0.endpoint.rawValue),backend=\($0.backendCorrelationID ?? "unavailable"),trace=\($0.traceID ?? "unavailable")"
    }.joined(separator: ";")
    var description = "operation=\(attempt.operationID) startedAt=\(ISO8601DateFormatter().string(from: attempt.startedAt)) trigger=\(attempt.trigger.rawValue) stage=\(attempt.stage.rawValue) outcome=\(attempt.outcome?.rawValue ?? "active") reason=\(attempt.reason?.description ?? "inProgress") durationSeconds=\(attempt.durationSeconds.map { String(Int($0)) } ?? (attempt.outcome == .interrupted ? "unknown" : "pending")) protectedDataAvailable=\(attempt.protectedDataAvailable.map(String.init) ?? "unavailable") checkpoint=\(attempt.importCheckpoint?.rawValue ?? "unavailable") lastObservedAt=\(attempt.lastObservedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "unavailable") interruptionDetectedAt=\(attempt.interruptionDetectedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "unavailable") completedAt=\(attempt.completedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "unavailable") scope=\(attempt.historyScopeID?.uuidString ?? "unrecorded") returned=\(attempt.returnedCount.map(String.init) ?? "unavailable") imported=\(attempt.importedCount.map(String.init) ?? "unavailable") permissionSkipped=\(attempt.permissionSkippedCount.map(String.init) ?? "unavailable")"
    if let reference = attempt.backendCorrelationID { description += " correlation=\(reference)" }
    if !links.isEmpty { description += " requestLinks=[\(links)]" }
    if attempt.droppedRequestLinkCount > 0 { description += " droppedRequestLinks=\(attempt.droppedRequestLinkCount)" }
    return description
  }
}
