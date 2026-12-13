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
