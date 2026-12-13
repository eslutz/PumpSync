import XCTest
@testable import PumpSync

@MainActor
final class SyncHistoryOwnershipTests: XCTestCase {
  func testRecentSyncsUseScopedAttemptsWithoutDuplicatingTheMetadataResult() throws {
    let success = Date(timeIntervalSince1970: 120)
    var metadata = SyncMetadata(lastAttemptAt: nil, lastSuccessfulSyncAt: success, lastSampleCount: 5,
                                lastImportedCount: 4, lastErrorMessage: nil, initialImportRange: .pastTwoWeeks)
    let scope = metadata.historyScopeID
    let latest = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: success.addingTimeInterval(-2),
                             stage: .terminal, outcome: .completed, historyScopeID: scope,
                             completedAt: success.addingTimeInterval(1), returnedCount: 5, importedCount: 4)
    var earlier = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: success.addingTimeInterval(-30),
                              stage: .terminal, outcome: .completed, historyScopeID: scope,
                              completedAt: success.addingTimeInterval(-20), returnedCount: 0, importedCount: 0)
    let failed = SyncAttempt(operationID: UUID(), trigger: .background, startedAt: success.addingTimeInterval(-42),
                             stage: .downloading, outcome: .failed, historyScopeID: scope,
                             completedAt: success.addingTimeInterval(-40))
    let interrupted = SyncAttempt(operationID: UUID(), trigger: .background, startedAt: success.addingTimeInterval(-60),
                                  stage: .updatingHealth, outcome: .interrupted, historyScopeID: scope,
                                  interruptionDetectedAt: success.addingTimeInterval(90))
    var differentAccount = earlier
    differentAccount.historyScopeID = UUID()
    let attempts = [earlier, failed, interrupted, differentAccount, latest]
    let rows = RecentSync.retained(metadata: metadata, attempts: attempts)
    XCTAssertEqual(rows.map(\.id), [
      .attempt(scope: scope, operation: latest.operationID), .attempt(scope: scope, operation: earlier.operationID),
      .attempt(scope: scope, operation: failed.operationID), .attempt(scope: scope, operation: interrupted.operationID)
    ])
    XCTAssertEqual(rows.map(\.summary), ["4 records saved", "No new records", "Sync failed", "Sync interrupted"])
    XCTAssertEqual(rows.map(\.duplicates), [nil, 0, nil, nil])
    XCTAssertNil(rows.first?.retrievedWindow)
    XCTAssertEqual(rows.map(\.triggerTitle), [
      "Started manually", "Started manually", "Started in the background", "Started in the background"
    ])
    XCTAssertEqual(RecentSync.retained(metadata: metadata, attempts: attempts + [latest, earlier]), rows)
    XCTAssertEqual(rows.last?.date, interrupted.startedAt)
    XCTAssertNil(rows.last?.completedAt)
    XCTAssertEqual(RecentSync.retained(metadata: metadata, attempts: [earlier]).first?.id,
                   .latestSuccess(scope: scope, completedAt: success))

    earlier.importedCount = nil
    XCTAssertEqual(RecentSync.retained(metadata: metadata, attempts: [earlier]).last?.summary, "Saved count unavailable")
    metadata.historyScopeID = UUID()
    metadata.lastSuccessfulSyncAt = nil
    XCTAssertTrue(RecentSync.retained(metadata: metadata, attempts: attempts).isEmpty)
  }

  func testHistoryRangesIncludeTodayAndExpireAtLocalMidnight() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
    let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 5, hour: 12)))
    for range in SyncHistoryRange.allCases {
      let cutoff = try XCTUnwrap(calendar.date(byAdding: .day, value: 1 - range.rawValue, to: calendar.startOfDay(for: now)))
      XCTAssertTrue(range.includes(now, relativeTo: now, calendar: calendar))
      XCTAssertTrue(range.includes(cutoff, relativeTo: now, calendar: calendar))
      XCTAssertFalse(range.includes(cutoff.addingTimeInterval(-1), relativeTo: now, calendar: calendar))
      let expiration = try XCTUnwrap(range.expiration(for: cutoff, calendar: calendar))
      XCTAssertFalse(range.includes(cutoff, relativeTo: expiration, calendar: calendar))
    }
  }

  func testRecentSyncDayGroupsUseLocalMidnight() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
    let midnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 22)))
    let now = midnight.addingTimeInterval(60)
    let scope = UUID()
    let runs = [now, midnight.addingTimeInterval(-60), midnight.addingTimeInterval(-90)].map {
      RecentSync(id: .attempt(scope: scope, operation: UUID()), date: $0, completedAt: $0,
                 trigger: .background, outcome: .completed, returned: 0,
                 saved: 0, permissionSkipped: 0)
    }
    let days = RecentSyncDay.groups(for: runs, calendar: calendar)
    XCTAssertEqual(days.map { $0.title(now: now, calendar: calendar) }, ["Today", "Yesterday"])
    XCTAssertEqual(days.map(\.entries), [[.run(runs[0])], [.quiet(newest: runs[1], oldest: runs[2].date, count: 2)]])
    XCTAssertEqual(days.map(\.firstRow), [0, 1])
  }

  func testSavedRecordsOutliveAttemptRetentionAndResetWithTheAccount() throws {
    let suite = "SavedRecords.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let owner = TandemSyncOwner(accountId: UUID())
    let store = SyncMetadataStore(defaults: defaults)
    store.reconcileOwner(owner)
    store.recordSuccess(sampleCount: 0, importedCount: 0, completedAt: Date(), watermark: Date(), owner: owner)
    XCTAssertFalse(store.metadata.hasSavedRecords)
    store.recordSuccess(sampleCount: 5, importedCount: 4, completedAt: Date(), watermark: Date(), owner: owner)
    // Later syncs that save nothing, and the attempts expiring, don't undo it.
    store.recordSuccess(sampleCount: 0, importedCount: 0, completedAt: Date(), watermark: Date(), owner: owner)
    XCTAssertTrue(SyncMetadataStore(defaults: defaults).metadata.hasSavedRecords)
    store.setInitialImportRange(.pastTwoWeeks)
    store.reconcileOwner(TandemSyncOwner(accountId: UUID()))
    XCTAssertFalse(store.metadata.hasSavedRecords)
    XCTAssertEqual(store.metadata.initialImportRange, .startFromNow)
  }

  func testInstallsFromBeforeSavedRecordsWasStoredKeepShowingHistory() throws {
    let suite = "SavedRecordsMigration.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let owner = #""owner":{"accountId":"\#(UUID().uuidString)"}"#
    defaults.set(Data(#"{"lastSampleCount":0,"lastImportedCount":0,"lastSuccessfulSyncAt":100,\#(owner)}"#.utf8), forKey: "sync-metadata")
    XCTAssertTrue(SyncMetadataStore(defaults: defaults).metadata.hasSavedRecords)
    defaults.set(Data(#"{"lastSampleCount":0,"lastImportedCount":0,\#(owner)}"#.utf8), forKey: "sync-metadata")
    XCTAssertFalse(SyncMetadataStore(defaults: defaults).metadata.hasSavedRecords)
  }

  func testLegacyFailureWithoutOwnershipIsNeverAssignedToANewAccount() throws {
    let suite = "UnboundError.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(Data(#"{"lastSampleCount":0,"lastImportedCount":0,"lastErrorMessage":"Earlier failure"}"#.utf8), forKey: "sync-metadata")
    let store = SyncMetadataStore(defaults: defaults)
    store.reconcileOwner(TandemSyncOwner(accountId: UUID()))
    XCTAssertNil(store.metadata.latestFailure)
    XCTAssertEqual(store.metadata.cursorResetReason, .legacyUnbound)
  }

  func testLegacyCursorMigrationBeforeAndAfterCredentialReplacementPreservesLiveLedgerAndPreferences() async throws {
    for replaceBeforeMigration in [false, true] {
      let suite = "HistoryMigration.\(UUID().uuidString)"
      let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let keychain = SecureKeychainStore(service: suite)
      defer { try? keychain.deleteAll() }
      let credentials = await TandemCredentialStore(keychain: keychain)
      try await credentials.saveValidated(.init(username: "original", password: "fixture", region: "us"))
      let ledgerBytes = ["existing-digest": 123.0]
      defaults.set(ledgerBytes, forKey: "imported-sample-ledger")
      let concentration = InsulinConcentrationStore(defaults: defaults)
      concentration.concentration = .u500
      let preference = defaults.string(forKey: "insulinConcentration")
      // This is the actual pre-ownership on-disk shape, not a newly bound fixture.
      defaults.set(Data(#"{"lastAttemptAt":10,"lastSuccessfulSyncAt":20,"lastSampleCount":7,"lastImportedCount":6,"syncWatermark":15,"initialImportRange":"pastTwoWeeks"}"#.utf8), forKey: "sync-metadata")
      if replaceBeforeMigration { try await credentials.saveValidated(.init(username: "replacement", password: "fixture", region: "us")) }
      let metadata = SyncMetadataStore(defaults: defaults)
      let owner = TandemSyncOwner(accountId: try XCTUnwrap(credentials.accountId))
      metadata.reconcileOwner(owner)
      XCTAssertNil(metadata.metadata.syncWatermark)
      XCTAssertNil(metadata.metadata.lastSuccessfulSyncAt)
      XCTAssertEqual(metadata.metadata.lastSampleCount, 0)
      XCTAssertEqual(metadata.metadata.lastImportedCount, 0)
      XCTAssertEqual(metadata.metadata.initialImportRange, .pastTwoWeeks)
      XCTAssertEqual(metadata.metadata.cursorResetReason, .legacyUnbound)
      XCTAssertEqual(defaults.dictionary(forKey: "imported-sample-ledger") as? [String: Double], ledgerBytes)
      XCTAssertEqual(defaults.string(forKey: "insulinConcentration"), preference)
      XCTAssertEqual(InsulinConcentrationStore(defaults: defaults).concentration, .u500)
      XCTAssertNil(SyncMetadataStore(defaults: defaults).metadata.syncWatermark)
    }
  }

  func testDurablyBoundCursorSurvivesRestartAndSameOwnerReconciliation() throws {
    let suite = "BoundHistory.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let owner = TandemSyncOwner(accountId: UUID())
    let store = SyncMetadataStore(defaults: defaults)
    store.recordSuccess(sampleCount: 4, importedCount: 3, completedAt: Date(timeIntervalSince1970: 100), watermark: Date(timeIntervalSince1970: 90), owner: owner)
    let persisted = try XCTUnwrap(defaults.data(forKey: "sync-metadata"))
    let restarted = SyncMetadataStore(defaults: defaults)
    restarted.reconcileOwner(owner)
    XCTAssertEqual(restarted.metadata, store.metadata)
    XCTAssertEqual(defaults.data(forKey: "sync-metadata"), persisted)
  }
}
