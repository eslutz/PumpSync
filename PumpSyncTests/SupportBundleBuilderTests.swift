import XCTest
@testable import PumpSync

final class SupportBundleBuilderTests: XCTestCase {
  func testAttemptHistoryExplainsEarlyFailuresEvenWhenLogTailIsEmpty() {
    let attempt = SyncAttempt(operationID: UUID(), trigger: .background, startedAt: Date(timeIntervalSince1970: 0), stage: .validating, outcome: .blocked, reason: .credentials, durationSeconds: 2)
    let context = SupportBundleContext(bundleInfo: AppBundleInfo(version: "1.0.0", build: "37"), systemVersion: "27", deviceModel: "iPhone", syncMetadata: SyncMetadata(lastAttemptAt: nil, lastSuccessfulSyncAt: nil, lastSampleCount: 0, lastImportedCount: 0, lastErrorMessage: nil), appDiagnostics: [], nativeDiagnostics: [], syncAttempts: [attempt])
    let bundle = SupportBundleBuilder.build(context: context)
    XCTAssertTrue(bundle.contains("## Owned sync attempts"))
    XCTAssertTrue(bundle.contains("startedAt=1970-01-01T00:00:00Z"))
    XCTAssertTrue(bundle.contains("trigger=background stage=validating outcome=blocked reason=credentials"))
    XCTAssertTrue(bundle.contains("Last error: See owned attempt history"))
    XCTAssertFalse(bundle.contains("Last error: None"))
  }

  func testBundleFiltersActiveAndRetainedAttemptsAndEventsBeforeApplyingLimits() {
    let metadata = SyncMetadata(lastAttemptAt: nil, lastSuccessfulSyncAt: Date(timeIntervalSince1970: 20),
                                lastSampleCount: 4, lastImportedCount: 3, lastErrorMessage: nil,
                                owner: TandemSyncOwner(accountId: UUID()))
    let own = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: Date(timeIntervalSince1970: 10),
                          stage: .terminal, outcome: .completed, reason: .completed, historyScopeID: metadata.historyScopeID)
    var previous = SyncAttempt(operationID: UUID(), trigger: .background, startedAt: Date(timeIntervalSince1970: 25),
                               stage: .terminal, outcome: .failed, reason: .requestFailed, historyScopeID: UUID())
    previous.returnedCount = 999
    let oldActive = SyncAttempt(operationID: UUID(), trigger: .background, startedAt: Date(timeIntervalSince1970: 26),
                                stage: .downloading, historyScopeID: previous.historyScopeID)
    var unowned = previous
    unowned.historyScopeID = nil
    let appEvents = [previous, unowned, own].map {
      DiagnosticEntry(source: .sync, severity: .info, title: "Owned sync attempt", message: nil, syncAttempt: $0)
    }
    let context = SupportBundleContext(bundleInfo: AppBundleInfo(version: "1", build: "7"), systemVersion: "27",
      deviceModel: "iPad", syncMetadata: metadata, appDiagnostics: appEvents, nativeDiagnostics: [],
      syncAttempts: Array(repeating: previous, count: 21) + [unowned, own], activeSyncAttempt: oldActive)
    let bundle = SupportBundleBuilder.build(context: context)
    XCTAssertFalse(bundle.contains(previous.operationID.uuidString))
    XCTAssertFalse(bundle.contains(oldActive.operationID.uuidString))
    XCTAssertFalse(bundle.contains("returned=999"))
    XCTAssertTrue(bundle.contains("- operation=\(own.operationID)"))
    XCTAssertTrue(bundle.contains("Last error: None"))
    XCTAssertFalse(bundle.contains("Last error: See owned attempt history"))
  }

  func testAccountUnavailableOmitsAttemptsAndPreviewButPreservesDeviceDiagnostics() {
    let scope = UUID()
    let attempt = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: .now,
                              stage: .updatingHealth, historyScopeID: scope)
    let context = SupportBundleContext(bundleInfo: AppBundleInfo(version: "1", build: "7"), systemVersion: "27",
      deviceModel: "iPad", syncMetadata: nil, appDiagnostics: [
        DiagnosticEntry(source: .health, severity: .info, title: "Permissions unavailable", message: nil),
        DiagnosticEntry(source: .sync, severity: .info, title: "Import preview", message: "count=999",
                        historyScopeID: scope)
      ], nativeDiagnostics: [], activeSyncAttempt: attempt)
    let bundle = SupportBundleBuilder.build(context: context)
    XCTAssertFalse(bundle.contains(attempt.operationID.uuidString))
    XCTAssertFalse(bundle.contains("count=999"))
    XCTAssertFalse(bundle.contains("Last success: Never"))
    XCTAssertTrue(bundle.contains("Account history unavailable."))
    XCTAssertTrue(bundle.contains("Permissions unavailable"))
  }

  func testSupportBundleIncludesExpectedMetadataAndRedactsSensitiveValues() {
    let context = SupportBundleContext(
      bundleInfo: AppBundleInfo(version: "1.0.0", build: "42"),
      systemVersion: "26.0",
      deviceModel: "iPhone",
      syncMetadata: SyncMetadata(
        lastAttemptAt: Date(timeIntervalSince1970: 10),
        lastSuccessfulSyncAt: Date(timeIntervalSince1970: 20),
        lastSampleCount: 12,
        lastImportedCount: 10,
        lastErrorMessage: "Failure for user@example.com with Bearer eyJhbGciOi.fake-token-value-1234567890.",
        initialImportRange: .pastWeek
      ),
      appDiagnostics: [
        DiagnosticEntry(
          timestamp: Date(timeIntervalSince1970: 30),
          source: .sync,
          severity: .error,
          title: "Sync failed",
          message: "JWS eyJaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbb.cccccccccccccccccccc"
        )
      ],
      nativeDiagnostics: [
        NativeDiagnosticEntry(
          timestamp: Date(timeIntervalSince1970: 40),
          kind: .performance,
          title: "Performance metrics",
          summary: "cumulativeHangTime: 0 ms",
          appVersion: "1.0.0",
          buildNumber: "42"
        )
      ]
    )

    let bundle = SupportBundleBuilder.build(context: context, generatedAt: Date(timeIntervalSince1970: 50))

    XCTAssertTrue(bundle.contains("App version: 1.0.0 (42)"))
    XCTAssertFalse(bundle.contains("Bundle Identifier"))
    XCTAssertFalse(bundle.contains("dev.ericslutz.PumpSync"))
    XCTAssertFalse(bundle.contains("Connection Host"))
    XCTAssertFalse(bundle.contains("api.example.com"))
    XCTAssertTrue(bundle.contains("Last returned count: 12"))
    XCTAssertTrue(bundle.contains("Performance metrics"))
    XCTAssertTrue(bundle.contains("Tandem Source (direct)"))
    XCTAssertFalse(bundle.contains("Device Proof:"))
    XCTAssertFalse(bundle.contains("user@example.com"))
    XCTAssertFalse(bundle.contains("fake-token-value"))
    XCTAssertFalse(bundle.contains("eyJaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"))
    XCTAssertTrue(bundle.contains("[redacted email]"))
    XCTAssertTrue(bundle.contains("[redacted token]"))
  }
}

@MainActor
extension SupportBundleBuilderTests {
    func testPendingLogDetailAndBundleCannotShareOldCountsAfterDisconnect() async throws {
        let services = try await exportFixture()
        let selected = services.visibleDiagnosticEvents
        let entry = try XCTUnwrap(selected.first { $0.source == .sync })
        let selection = DiagnosticEventGroup.ID(entry)
        XCTAssertNotNil(DiagnosticEventGroup.selected(selection, from: services.visibleDiagnosticEvents))
        let detail = DiagnosticsLogExport(snapshot: .events([entry]), services: services)
        let log = DiagnosticsLogExport(snapshot: .events(selected), services: services)
        let bundle = SupportBundleExport(services: services)
        services.diagnosticsLogStore.record(source: .credential, title: "Later event")
        let text = String(decoding: try await log.data(), as: UTF8.self)
        XCTAssertEqual(text, selected.map(DiagnosticPresentation.export).joined(separator: "\n\n"))
        XCTAssertTrue(text.contains("Returned 48"))
        XCTAssertFalse(text.contains("Later event"))
        let original = String(decoding: try await bundle.data(), as: UTF8.self)
        XCTAssertTrue(original.contains("Returned 48"))
        XCTAssertTrue(detail.isAvailable)

        try await services.credentialStore.delete()
        XCTAssertNil(DiagnosticEventGroup.selected(selection, from: services.visibleDiagnosticEvents))
        XCTAssertFalse(detail.isAvailable)
        await assertCancelled { try await detail.data() }
        await assertCancelled { try await log.data() }
        await assertCancelled { try await bundle.data() }
        let fresh = SupportBundleExport(services: services)
        let current = String(decoding: try await fresh.data(), as: UTF8.self)
        XCTAssertFalse(current.contains("Returned 48"))
        XCTAssertTrue(current.contains("Later event"))
    }

    func testClearingEitherLogCancelsItsOwnPendingShare() async throws {
        let services = try await exportFixture()
        let log = DiagnosticsLogExport(snapshot: .events(services.visibleDiagnosticEvents), services: services)
        let selected = services.nativeDiagnosticsStore.visibleEntries
        let reports = DiagnosticsLogExport(snapshot: .performance(selected), services: services)
        services.diagnosticsLogStore.clear()
        await assertCancelled { try await log.data() }
        let report = String(decoding: try await reports.data(), as: UTF8.self)
        XCTAssertEqual(report, try DiagnosticPresentation.export(XCTUnwrap(selected.first)))
        services.nativeDiagnosticsStore.clear()
        XCTAssertFalse(reports.isAvailable, "A queued clear must immediately revoke access to the old reports")
        XCTAssertTrue(SupportBundleBuilder.snapshot(services: services).nativeDiagnostics.isEmpty)
        // Start exporting immediately while the archive may still be writing.
        await assertCancelled { try await reports.data() }
        XCTAssertFalse(reports.isAvailable)
    }

    func testUnreadableProtectedRecordsRevokePreviouslyVisibleSyncExports() async throws {
        let services = try await exportFixture()
        let log = DiagnosticsLogExport(snapshot: .events(services.visibleDiagnosticEvents), services: services)
        let bundle = SupportBundleExport(services: services)
        XCTAssertTrue(log.isAvailable)
        services.preferences.set(Data([0]), forKey: AppRecordKey.events.protectedName)
        XCTAssertNil(services.appRecords.object(forKey: .events))
        XCTAssertNil(services.diagnosticMetadata)
        await assertCancelled { try await log.data() }
        await assertCancelled { try await bundle.data() }
    }

    private func exportFixture(for test: StaticString = #function) async throws -> AppServices {
        let suite = "dev.ericslutz.PumpSyncTests.exports.\(test)"
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try SecureKeychainStore(service: suite).deleteAll()
        }
        let scheduler = BackgroundSyncScheduler(identifier: suite, shouldSchedule: { false }, client: RefreshClientStub())
        return try await AppServices.screenshotFixture(scheduler: scheduler, suite: suite)
    }

    private func assertCancelled(file: StaticString = #filePath, line: UInt = #line,
                                 _ operation: () async throws -> Data) async {
        do {
            _ = try await operation()
            XCTFail("Expected a stale share to be cancelled", file: file, line: line)
        } catch is CancellationError {
            return
        } catch {
            XCTFail("Unexpected transfer error: \(error)", file: file, line: line)
        }
    }
}
