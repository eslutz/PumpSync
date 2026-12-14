import XCTest
@testable import PumpSync

@MainActor
final class SyncAttemptStoreTests: XCTestCase {
  func testAttemptReportPreservesUTCTimesAndSafelyHandlesInvalidDurations() throws {
    let start = Date(timeIntervalSince1970: 0)
    var attempt = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: start, stage: .validating)
    XCTAssertTrue(SyncAttemptStore.description(attempt).contains("durationSeconds=pending"))
    attempt.outcome = .completed
    attempt.lastObservedAt = start.addingTimeInterval(0.75)
    attempt.completedAt = start.addingTimeInterval(1.5)
    attempt.durationSeconds = 1.5
    XCTAssertEqual(attempt.validDurationSeconds, 1.5)
    let report = SyncAttemptStore.description(attempt)
    XCTAssertTrue(report.contains("startedAt=1970-01-01T00:00:00Z"))
    XCTAssertTrue(report.contains("lastObservedAt=1970-01-01T00:00:00Z"))
    XCTAssertTrue(report.contains("completedAt=1970-01-01T00:00:01Z"))
    XCTAssertTrue(report.contains("durationSeconds=1 "))
    for duration in [-1, Double(Int.max), 1e200] {
      attempt.durationSeconds = duration
      let decoded = try JSONDecoder().decode(SyncAttempt.self, from: JSONEncoder().encode(attempt))
      XCTAssertEqual(decoded.operationID, attempt.operationID)
      XCTAssertNil(decoded.validDurationSeconds)
      XCTAssertTrue(SyncAttemptStore.description(decoded).contains("durationSeconds=unknown"))
    }
  }

  func testRestartInterruptsActiveAttempt() throws {
    let suite = "AttemptRestart.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SyncAttemptStore(defaults: defaults)
    let id = UUID()
    store.begin(operationID: id, trigger: .background, at: Date(timeIntervalSince1970: 10))
    store.advance(operationID: id, stage: .recovering)
    let restarted = SyncAttemptStore(defaults: defaults, now: Date(timeIntervalSince1970: 12))
    XCTAssertNil(restarted.active)
    XCTAssertEqual(restarted.history.first?.operationID, id)
    XCTAssertEqual(restarted.history.first?.outcome, .interrupted)
    XCTAssertEqual(restarted.history.first?.reason, .processInterrupted)
    XCTAssertNil(restarted.history.first?.durationSeconds)
    XCTAssertNil(restarted.history.first?.completedAt)
    XCTAssertEqual(restarted.history.first?.interruptionDetectedAt, Date(timeIntervalSince1970: 12))
  }

  func testProgressKeepsCompletedHistorySeparateAndAStaleCheckpointCannotUndoSuccess() throws {
    let suite = "AttemptCheckpoint.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SyncAttemptStore(defaults: defaults)
    let previous = UUID()
    store.begin(operationID: previous, trigger: .manual)
    store.finish(operationID: previous, result: .completed)
    let history = try XCTUnwrap(defaults.data(forKey: "sync-attempt-history-v1"))

    let next = UUID()
    store.begin(operationID: next, trigger: .background)
    store.advance(operationID: next, stage: .updatingHealth)
    let window = DateInterval(start: Date(timeIntervalSince1970: 1), duration: 7)
    store.recordRetrieval(operationID: next, window: window, returned: 8, duplicates: 3)
    store.recordCounts(operationID: next, returned: 8, imported: 5, permissionSkipped: 0)
    store.checkpoint(operationID: next, checkpoint: .metadataCommitted)
    XCTAssertEqual(defaults.data(forKey: "sync-attempt-history-v1"), history)
    let checkpoint = try XCTUnwrap(defaults.data(forKey: "sync-attempt-active-v1"))
    XCTAssertEqual(try JSONDecoder().decode(SyncAttempt.self, from: checkpoint), store.active)

    store.finish(operationID: next, result: .completed)
    XCTAssertNil(defaults.object(forKey: "sync-attempt-active-v1"))
    // Model termination between saving a finished attempt and clearing its checkpoint.
    defaults.set(checkpoint, forKey: "sync-attempt-active-v1")
    let restarted = SyncAttemptStore(defaults: defaults)
    XCTAssertNil(restarted.active)
    XCTAssertEqual(restarted.history.map(\.operationID), [next, previous])
    XCTAssertEqual(restarted.history.first?.outcome, .completed)
    XCTAssertEqual(restarted.history.first?.retrievedWindow, window)
    XCTAssertNil(defaults.object(forKey: "sync-attempt-active-v1"))
  }

  func testOneUnreadableAttemptDoesNotDiscardOtherOutcomesOrAnInterruptedCheckpoint() throws {
    let suite = "PartialHistory.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_000_000)
    let finished = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: now,
                               stage: .terminal, outcome: .completed, historyScopeID: UUID())
    let pending = SyncAttempt(operationID: UUID(), trigger: .background, startedAt: now,
                              stage: .updatingHealth, historyScopeID: UUID())
    let valid = String(decoding: try JSONEncoder().encode(finished), as: UTF8.self)
    let active = String(decoding: try JSONEncoder().encode(pending), as: UTF8.self)
    let history = #"{"history":[{"stage":"unknown"},\#(valid)],"active":\#(active)}"#
    defaults.set(Data(history.utf8), forKey: "sync-attempt-history-v1")
    let store = SyncAttemptStore(defaults: defaults, now: now)
    XCTAssertEqual(store.history.map(\.operationID), [pending.operationID, finished.operationID])
    XCTAssertEqual(store.history.first?.outcome, .interrupted)
    XCTAssertEqual(store.history.last, finished)
    XCTAssertEqual(SyncAttemptStore(defaults: defaults, now: now).history, store.history)
  }

  func testUpgradeRecoversAnInterruptedAttemptInCombinedHistoryExactlyOnce() throws {
    struct PreviousState: Encodable {
      let history: [SyncAttempt]
      let active: SyncAttempt
    }

    let suite = "AttemptUpgrade.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 2_000_000)
    let finished = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: now,
                               stage: .terminal, outcome: .completed)
    let pending = SyncAttempt(operationID: UUID(), trigger: .background, startedAt: now,
                              stage: .updatingHealth, historyScopeID: UUID(), importCheckpoint: .healthSaveCompleted)
    let data = try JSONEncoder().encode(PreviousState(history: [finished], active: pending))
    defaults.set(data, forKey: "sync-attempt-history-v1")
    for _ in 0..<2 {
      let store = SyncAttemptStore(defaults: defaults, now: now)
      XCTAssertNil(store.active)
      XCTAssertEqual(store.history.map(\.operationID), [pending.operationID, finished.operationID])
      XCTAssertEqual(store.history.first?.outcome, .interrupted)
      XCTAssertEqual(store.history.first?.historyScopeID, pending.historyScopeID)
      XCTAssertEqual(store.history.first?.importCheckpoint, .healthSaveCompleted)
      XCTAssertEqual(store.history.last, finished)
    }
  }

  func testFailedAttemptKeepsItsFailureKindAcrossLaunch() throws {
    let suite = "AttemptFailureKind.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SyncAttemptStore(defaults: defaults)
    let id = UUID()
    store.begin(operationID: id, trigger: .manual)
    store.recordFailureKind(operationID: id, kind: .network)
    store.finish(operationID: id, result: .failed)
    let relaunched = SyncAttemptStore(defaults: defaults)
    XCTAssertEqual(relaunched.history.first?.failureKind, .network)
    XCTAssertEqual(relaunched.history.first?.reason, .requestFailed)
  }

  func testRestartPreservesEachImportCheckpointAndCountsWithoutInventingDuration() throws {
    for checkpoint in [SyncImportCheckpoint.healthSaveStarted, .healthSaveCompleted, .ledgerCommitStarted, .ledgerCommitCompleted, .metadataCommitted] {
      let suite = "Checkpoint.\(UUID())"
      let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = SyncAttemptStore(defaults: defaults)
      let id = UUID()
      store.begin(operationID: id, trigger: .background, at: Date(timeIntervalSince1970: 10))
      store.advance(operationID: id, stage: .updatingHealth, at: Date(timeIntervalSince1970: 11))
      store.recordCounts(operationID: id, returned: 12, imported: 4, permissionSkipped: 0)
      store.checkpoint(operationID: UUID(), checkpoint: .metadataCommitted)
      XCTAssertNil(store.active?.importCheckpoint)
      store.checkpoint(operationID: id, checkpoint: checkpoint, at: Date(timeIntervalSince1970: 12))
      let restarted = SyncAttemptStore(defaults: defaults, now: Date(timeIntervalSince1970: 60_000))
      let attempt = try XCTUnwrap(restarted.history.first)
      XCTAssertEqual(attempt.importCheckpoint, checkpoint)
      XCTAssertEqual(attempt.lastObservedAt, Date(timeIntervalSince1970: 12))
      XCTAssertEqual(attempt.importedCount, 4)
      XCTAssertNotNil(attempt.protectedDataAvailable)
      XCTAssertNil(attempt.durationSeconds)
      XCTAssertTrue(SyncAttemptStore.description(attempt).contains("durationSeconds=unknown"))
      XCTAssertEqual(SyncAttemptStore(defaults: defaults, now: Date(timeIntervalSince1970: 60_000)).history, restarted.history)
    }
  }

  func testHistoryRetainsThirtyDaysAcrossLaunchWithoutTheOldCountCap() throws {
    let suite = "AttemptBound.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SyncAttemptStore(defaults: defaults)
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: .now)
    let cutoff = try XCTUnwrap(calendar.date(byAdding: .day, value: -29, to: today))
    let expired = cutoff.addingTimeInterval(-1)
    let expiredID = UUID()
    store.begin(operationID: expiredID, trigger: .manual, at: expired)
    store.finish(operationID: expiredID, outcome: .blocked, reason: .healthPermission, at: expired)
    for _ in 0..<25 {
      let id = UUID()
      store.begin(operationID: id, trigger: .manual, at: cutoff)
      store.finish(operationID: id, outcome: .blocked, reason: .healthPermission, at: cutoff)
    }
    XCTAssertEqual(store.history.count, 26)
    XCTAssertEqual(SyncAttemptStore(defaults: defaults, now: today).history.count, 25)
    let id = UUID()
    store.begin(operationID: id, trigger: .background)
    store.finish(operationID: UUID(), outcome: .completed, reason: .completed)
    XCTAssertEqual(store.active?.operationID, id)
    store.finish(operationID: id, outcome: .completed, reason: .completed, at: today)
    XCTAssertEqual(store.history.count, 26)
    XCTAssertFalse(store.history.contains { $0.operationID == expiredID })
  }
}
