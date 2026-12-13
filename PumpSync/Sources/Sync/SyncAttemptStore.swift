import Foundation
import Observation

enum SyncAttemptStage: String, Codable { case recovering, validating, downloading, updatingHealth, terminal }
enum SyncImportCheckpoint: String, Codable {
  case healthSaveStarted, healthSaveCompleted, ledgerCommitStarted, ledgerCommitCompleted, metadataCommitted
}

enum SyncAttemptOutcome: String, Codable { case completed, skipped, blocked, deferred, canceled, contextReplaced, failed, interrupted }
enum SyncAttemptReason: Codable, Equatable {
  case completed, fresh, credentials, healthPermission, unverifiedSource, executionLeaseExpired
  case rateLimited, canceled, contextReplaced, requestFailed, processInterrupted, awaitingSetup

  var description: String {
    switch self {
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

  /// Both Duration and the whole-second support log need a representable value.
  /// A damaged optional field should not make the rest of the attempt unreadable.
  var validDurationSeconds: TimeInterval? {
    guard let durationSeconds, durationSeconds >= 0, durationSeconds < Double(Int.max) else { return nil }
    return durationSeconds
  }
}

@MainActor
@Observable
final class SyncAttemptStore {
  private struct State: Codable {
    let history: [SyncAttempt]
    let active: SyncAttempt?

    init(history: [SyncAttempt] = []) {
      self.history = history
      active = nil
    }

    init(from decoder: Decoder) throws {
      let values = try decoder.container(keyedBy: CodingKeys.self)
      history = try values.decode([StoredDiagnostic<SyncAttempt>].self, forKey: .history).compactMap(\.value)
      // Earlier releases stored the active operation alongside completed history.
      active = try? values.decodeIfPresent(SyncAttempt.self, forKey: .active)
    }
  }

  private static let key = "sync-attempt-history-v1"
  private static let activeKey = "sync-attempt-active-v1"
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
    let checkpoint = defaults.data(forKey: Self.activeKey)
    let pending = checkpoint.flatMap { try? JSONDecoder().decode(SyncAttempt.self, from: $0) } ?? state.active
    // A process can exit after saving the outcome but before removing its
    // checkpoint. A recorded outcome always wins over a stale checkpoint.
    if let pending, pending.outcome == nil, !state.history.contains(where: { $0.operationID == pending.operationID }) {
      active = pending
      finish(operationID: pending.operationID, outcome: .interrupted, reason: .processInterrupted, at: now)
    } else if history.count != state.history.count || state.active != nil {
      persistHistory()
    } else if checkpoint != nil {
      defaults.removeObject(forKey: Self.activeKey)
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
    persistActive()
  }

  func recordCounts(operationID: UUID, returned: Int, imported: Int?, permissionSkipped: Int?) {
    guard active?.operationID == operationID else { return }
    active?.returnedCount = returned
    active?.importedCount = imported
    active?.permissionSkippedCount = permissionSkipped
    persistActive()
  }

  func recordFailureKind(operationID: UUID, kind: SyncFailureKind) {
    guard active?.operationID == operationID else { return }
    active?.failureKind = kind
    persistActive()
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
    persistHistory()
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

  private func persistAndLog() {
    persistActive()
    if let active { log(active) }
  }

  // Avoid encoding 30 days of history at every progress and Health checkpoint.
  private func persistActive() {
    guard let active, let data = try? JSONEncoder().encode(active) else { return }
    defaults.set(data, forKey: Self.activeKey)
  }

  private func persistHistory() {
    guard let data = try? JSONEncoder().encode(State(history: history)) else { return }
    defaults.set(data, forKey: Self.key)
    defaults.removeObject(forKey: Self.activeKey)
  }

  private func log(_ attempt: SyncAttempt) {
    diagnostics?.record(source: .sync, title: "Owned sync attempt", syncAttempt: attempt)
  }

  nonisolated static func description(_ attempt: SyncAttempt) -> String {
    let duration = attempt.validDurationSeconds.map { String(Int($0)) }
    return [
      "operation=\(attempt.operationID)",
      "startedAt=\(attempt.startedAt.formatted(.iso8601))",
      "trigger=\(attempt.trigger.rawValue)",
      "stage=\(attempt.stage.rawValue)",
      "outcome=\(attempt.outcome?.rawValue ?? "active")",
      "reason=\(attempt.reason?.description ?? "inProgress")",
      "durationSeconds=\(duration ?? (attempt.outcome == nil ? "pending" : "unknown"))",
      "protectedDataAvailable=\(attempt.protectedDataAvailable.map(String.init) ?? "unavailable")",
      "checkpoint=\(attempt.importCheckpoint?.rawValue ?? "unavailable")",
      "lastObservedAt=\(attempt.lastObservedAt?.formatted(.iso8601) ?? "unavailable")",
      "interruptionDetectedAt=\(attempt.interruptionDetectedAt?.formatted(.iso8601) ?? "unavailable")",
      "completedAt=\(attempt.completedAt?.formatted(.iso8601) ?? "unavailable")",
      "scope=\(attempt.historyScopeID?.uuidString ?? "unrecorded")",
      "returned=\(attempt.returnedCount.map(String.init) ?? "unavailable")",
      "imported=\(attempt.importedCount.map(String.init) ?? "unavailable")",
      "permissionSkipped=\(attempt.permissionSkippedCount.map(String.init) ?? "unavailable")"
    ].joined(separator: " ")
  }
}
