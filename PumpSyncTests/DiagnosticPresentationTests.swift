import XCTest
@testable import PumpSync

final class DiagnosticPresentationTests: XCTestCase {
  func testDayGroupingUsesTheLocalCalendarAndKeepsOneOperationTogetherAcrossMidnight() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: -5 * 3_600))
    let midnight = Date(timeIntervalSince1970: 5 * 3_600)
    let attempt = SyncAttempt(operationID: UUID(), trigger: .background, startedAt: midnight.addingTimeInterval(-10),
                              stage: .downloading)
    let earlier = DiagnosticEntry(timestamp: midnight.addingTimeInterval(-10), source: .sync, severity: .info,
                                  title: "Downloading", message: nil, syncAttempt: attempt)
    let latest = DiagnosticEntry(timestamp: midnight.addingTimeInterval(2), source: .sync, severity: .info,
                                 title: "Finishing", message: nil, syncAttempt: attempt)
    let unrelated = DiagnosticEntry(timestamp: midnight.addingTimeInterval(-20), source: .health,
                                    severity: .info, title: "Permission", message: nil)
    let days = DiagnosticEventDay.days(from: [earlier, unrelated, latest], calendar: calendar)
    XCTAssertEqual(days.map(\.id), [midnight, midnight.addingTimeInterval(-86_400)])
    XCTAssertEqual(days.first?.groups.first?.entries, [latest, earlier])
    XCTAssertEqual(days.last?.groups.first?.entries, [unrelated])
  }

  func testSingleRecordsHaveSingularDescriptions() {
    var attempt = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: .now, stage: .updatingHealth)
    attempt.returnedCount = 1
    attempt.importedCount = 1
    let entry = DiagnosticEntry(source: .sync, severity: .info, title: "Sync", message: nil, syncAttempt: attempt)
    XCTAssertEqual(DiagnosticPresentation.summary(for: entry), "1 record received · 1 sample saved")
    let preview = DiagnosticEntry(source: .sync, severity: .info, title: "Import preview", message: nil,
                                  importPreview: ImportPreviewDiagnostic(status: .ready, source: .tandemSource, recordCount: 1))
    XCTAssertEqual(DiagnosticPresentation.summary(for: preview), "Preview ready · 1 record available")
  }

  func testLegacyImportPreviewHasReadableFieldsWhileExportRetainsLog() throws {
    let message = "purpose=real state=ready source=tandemSource count=233"
    let entry = DiagnosticEntry(source: .sync, severity: .info, title: "Import preview", message: message)
    let preview = try XCTUnwrap(DiagnosticPresentation.importPreview(for: entry))
    XCTAssertEqual(preview, ImportPreviewDiagnostic(status: .ready, source: .tandemSource, recordCount: 233))
    XCTAssertEqual(DiagnosticPresentation.previewStatus(preview.status), "Ready")
    XCTAssertEqual(DiagnosticPresentation.previewSource(try XCTUnwrap(preview.source)), "Tandem")
    XCTAssertEqual(DiagnosticPresentation.summary(for: entry), "Preview ready · 233 records available")
    XCTAssertTrue(DiagnosticPresentation.export(entry).contains(message))
  }

  func testLegacyPreviewParsingRejectsUnknownOrAmbiguousMetadata() {
    for message in [
      "purpose=real state=ready source=newProvider count=2",
      "purpose=real state=ready source=tandemSource count=-1",
      "purpose=real state=ready source=tandemSource count=02",
      "purpose=real state=ready source=tandemSource count=2 extra=1",
      "purpose=demo state=ready source=tandemSource count=2"
    ] {
      let entry = DiagnosticEntry(source: .sync, severity: .info, title: "Import preview", message: message)
      XCTAssertNil(DiagnosticPresentation.importPreview(for: entry), message)
      XCTAssertNil(DiagnosticPresentation.summary(for: entry))
      XCTAssertTrue(DiagnosticPresentation.export(entry).contains(message))
    }
    let unrelated = DiagnosticEntry(source: .auth, severity: .info, title: "Import preview",
      message: "purpose=real state=loading")
    XCTAssertNil(DiagnosticPresentation.importPreview(for: unrelated))
  }

  func testStructuredPreviewMetadataIsPreferredAndDoesNotExposeArbitraryLogText() {
    let entry = DiagnosticEntry(source: .sync, severity: .info, title: "Import preview",
      message: "future-format password=private-marker user@example.com",
      importPreview: ImportPreviewDiagnostic(status: .ready, source: .tandemSource, recordCount: 0))
    XCTAssertEqual(DiagnosticPresentation.summary(for: entry), "Preview ready · 0 records available")
    XCTAssertFalse(DiagnosticPresentation.export(entry).contains("private-marker"))
    XCTAssertFalse(DiagnosticPresentation.export(entry).contains("user@example.com"))
    XCTAssertTrue(DiagnosticPresentation.export(entry).hasSuffix("purpose=real state=ready source=tandemSource count=0"))
    let states: [(ImportPreviewDiagnostic.Status, String)] = [
      (.idle, "state=idle"), (.loading, "state=loading"), (.ready, "state=ready"),
      (.failed, "state=failed reason=previewUnavailable")
    ]
    for (status, expected) in states {
      let event = DiagnosticEntry(source: .sync, severity: .info, title: "Import preview", message: nil,
                                  importPreview: ImportPreviewDiagnostic(status: status))
      XCTAssertTrue(DiagnosticPresentation.export(event).hasSuffix("purpose=real " + expected))
    }
    let loading = DiagnosticEntry(source: .sync, severity: .info, title: "Import preview",
      message: "purpose=real state=loading")
    XCTAssertEqual(DiagnosticPresentation.summary(for: loading), "Loading source records for inspection.")
    let failed = DiagnosticEntry(source: .sync, severity: .info, title: "Import preview",
      message: "purpose=real state=failed reason=previewUnavailable")
    XCTAssertEqual(DiagnosticPresentation.summary(for: failed), "The preview could not be loaded.")
  }

  func testReportPreservesWindowAndUnitsButExcludesUnrecognizedFields() throws {
    let report = NativeDiagnosticReport.make(from: [
      "timeStampBegin": "2026-11-05T00:00:00Z", "timeStampEnd": "2026-11-06T00:00:00Z",
      "applicationTimeMetrics": ["cumulativeForegroundTime": "15 sec"],
      "cpuMetrics": ["cumulativeCPUTime": "1 sec", "privateMarker": "12345", "password": "secret-marker"],
      "applicationLaunchMetrics": ["histogrammedTimeToFirstDraw": ["histogramValue": ["bucket0": ["bucketStart": "0 ms", "bucketEnd": "309 ms", "bucketCount": 1]]]],
      "rawHealthData": ["insulin": 12]
    ])
    let start = try XCTUnwrap(report.windowStart)
    XCTAssertEqual(report.windowEnd?.timeIntervalSince(start), 24 * 60 * 60)
    XCTAssertEqual(report.measurements["Foreground time"], "15 sec")
    XCTAssertEqual(report.measurements["CPU time"], "1 sec")
    XCTAssertFalse(report.measurements.keys.contains { $0.localizedCaseInsensitiveContains("average") })
    XCTAssertTrue(report.json.contains("309 ms"))
    for value in ["privateMarker", "12345", "secret-marker", "password", "rawHealthData"] { XCTAssertFalse(report.json.contains(value), value) }
  }

  @MainActor
  func testReportStorageStaysCompactWhileDetailsAndExportsFilterLegacyData() async throws {
    let payload: [String: Any] = [
      "hangDiagnostics": [["duration": "2.5 sec", "callStackTree": [
        "callStacks": [["callStackRootFrames": [["address": 100, "subFrames": [["address": 101]]]]]]
      ], "account": "private-marker"]],
      "rawHealthData": ["insulin": 12]
    ]
    let stored = NativeDiagnosticReport.make(from: payload)
    XCTAssertFalse(stored.json.contains("\n"), "Indentation grows with every stack frame")
    let legacy = NativeDiagnosticReport(windowStart: nil, windowEnd: nil, measurements: [:],
      json: String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]), as: UTF8.self))
    let entry = NativeDiagnosticEntry(kind: .hang, title: "Hang", summary: "Sample",
      appVersion: "1", buildNumber: "1", report: legacy)
    let snapshot = DiagnosticLogSnapshot.performance([entry])
    let prepared = try await snapshot.text()
    XCTAssertEqual(prepared.ids, [entry.id])
    let text = prepared.value
    XCTAssertEqual(text, DiagnosticPresentation.export(entry))
    XCTAssertTrue(text.contains("2.5 sec"))
    XCTAssertFalse(text.contains("private-marker"))
    XCTAssertFalse(text.contains("rawHealthData"))
    let start = try XCTUnwrap(text.firstIndex(of: "{"))
    let json = text[start...]
    XCTAssertTrue(json.contains("\n"), "The readable report should still be indented")
    let exported = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
    XCTAssertEqual(exported, try JSONSerialization.jsonObject(with: Data(stored.json.utf8)) as? NSDictionary)
  }

  func testOnlySingleLineUnitsAndCompleteDiagnosticIdentifiersSurvive() throws {
    let id = "11111111-1111-1111-1111-111111111111"
    let invalid = ["3 sec\n", "4\nms", "1\t\nMB", "SIGABRT\r\n", id + "\u{0}private", "23 sec private"]
    for text in invalid {
      let report = NativeDiagnosticReport.make(from: ["cpuMetrics": ["cumulativeCPUTime": text]])
      XCTAssertNil(report.measurements["CPU time"])
      XCTAssertFalse(report.hasRetainedData)
    }
    for text in ["3 sec", "1.25 ms", "-3.5", "0xABC123", "SIGABRT", "EXC_BAD_ACCESS", id] {
      let report = NativeDiagnosticReport.make(from: ["crashDiagnostics": [["terminationReason": text]]])
      let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(report.json.utf8)) as? [String: Any])
      let crashes = try XCTUnwrap(payload["crashDiagnostics"] as? [[String: String]])
      XCTAssertEqual(crashes.first?["terminationReason"], text)
    }
  }

  func testSummaryUsesDeterministicPathsAndIgnoresNestedHistogramValues() {
    let report = NativeDiagnosticReport.make(from: [
      "cpuMetrics": ["cumulativeCPUTime": "2 sec"],
      "applicationTimeMetrics": ["cumulativeCPUTime": "1 sec", "cumulativeForegroundTime": "20 sec"],
      "applicationLaunchMetrics": ["histogrammedTimeToFirstDraw": ["histogramBuckets": [
        ["bucketStart": "1 sec", "bucketEnd": "3 sec", "bucketCount": 8]
      ]]]
    ])
    XCTAssertEqual(report.measurements, ["CPU time": "1 sec", "Foreground time": "20 sec"])
    XCTAssertTrue(report.json.contains("bucketCount"))
  }

  func testReportDoesNotEchoStringsWithTimestampPrefixes() {
    let report = NativeDiagnosticReport.make(from: [
      "timeStampBegin": "2026-11-05T00:00:00Zprivate-marker",
      "cpuMetrics": ["cumulativeCPUTime": "2026-11-05T00:00:00.123+02:00 private-marker"]
    ])
    XCTAssertNil(report.windowStart)
    XCTAssertFalse(report.json.contains("private-marker"))
    XCTAssertTrue(report.measurements.isEmpty)
  }

  func testTimestampOnlyReportDoesNotInventZeroMeasurements() {
    let report = NativeDiagnosticReport.make(from: ["timeStampBegin": "2026-11-05T00:00:00Z", "timeStampEnd": "2026-11-06T00:00:00Z"])
    XCTAssertTrue(report.measurements.isEmpty)
    XCTAssertTrue(MetricKitDiagnosticsCollector.reportSummary(report).contains("No supported summary measurements"))
  }

  func testLegacyAttemptDecodesMissingCountsAndScopeAsUnavailable() throws {
    let legacy = #"{"operationID":"11111111-1111-1111-1111-111111111111","trigger":"manual","startedAt":0,"stage":"recovering"}"#
    let attempt = try JSONDecoder().decode(SyncAttempt.self, from: Data(legacy.utf8))
    XCTAssertNil(attempt.historyScopeID)
    XCTAssertNil(attempt.returnedCount)
    XCTAssertNil(attempt.importedCount)
    let entry = DiagnosticEntry(source: .sync, severity: .info, title: "Owned sync attempt", message: nil, syncAttempt: attempt)
    XCTAssertEqual(DiagnosticPresentation.title(for: entry), "Manual sync recovering")
    XCTAssertEqual(DiagnosticPresentation.summary(for: entry), "Counts not recorded for this stage.")
  }

  func testHistorySeparatesLatestScopedAttemptFromLastSuccess() {
    let metadata = SyncMetadata(lastAttemptAt: Date(timeIntervalSince1970: 10), lastSuccessfulSyncAt: Date(timeIntervalSince1970: 20), lastSampleCount: 4, lastImportedCount: 3, lastErrorMessage: nil)
    var current = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: Date(timeIntervalSince1970: 30), stage: .terminal, outcome: .failed)
    current.historyScopeID = metadata.historyScopeID
    var other = current
    other.historyScopeID = UUID()
    let summary = SyncHistoryPresentation(metadata: metadata, attempts: [other, current])
    XCTAssertEqual(summary.lastAttempt, current.startedAt)
    XCTAssertEqual(summary.lastSuccess, metadata.lastSuccessfulSyncAt)
    XCTAssertEqual(summary.imported, 3)
    XCTAssertEqual(summary.returned, 4)
    XCTAssertEqual(DiagnosticPresentation.counts(returned: summary.returned, imported: summary.imported, skipped: summary.permissionSkipped),
      "4 records received · 3 samples saved")
    var partial = metadata
    partial.lastPermissionSkippedCount = 1
    let blocked = SyncHistoryPresentation(metadata: partial, attempts: [current])
    XCTAssertEqual(blocked.permissionSkipped, 1)
    XCTAssertEqual(DiagnosticPresentation.counts(returned: blocked.returned, imported: blocked.imported, skipped: blocked.permissionSkipped),
      "4 records received · 3 samples saved · 1 awaiting Apple Health access")
  }
}

@MainActor
final class ProtectedNativeDiagnosticsTests: XCTestCase {
  func testFirstWriteFailureCanResumeMigrationWithoutRestarting() async throws {
    let suite = "RecoverDiagnostics.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    let legacy = NativeDiagnosticEntry(kind: .performance, title: "Preserve", summary: "legacy", appVersion: "1", buildNumber: "1")
    defaults.set(try JSONEncoder().encode([legacy]), forKey: "native-diagnostics")
    try Data("block directory creation".utf8).write(to: directory)
    let store = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    await store.waitForPendingChanges()
    XCTAssertNotNil(store.storageMessage)
    XCTAssertNotNil(defaults.data(forKey: "native-diagnostics"))
    try FileManager.default.removeItem(at: directory)
    store.reloadIfUnavailable()
    await store.waitForPendingChanges()
    XCTAssertNil(store.storageMessage)
    XCTAssertEqual(store.entries.count, 1)
    XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("reports.json").path))
    XCTAssertNil(defaults.data(forKey: "native-diagnostics"))
  }

  func testLegacyMigrationAndClearPreserveOtherStores() async throws {
    let suite = "ProtectedDiagnostics.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    let legacy = NativeDiagnosticEntry(kind: .performance, title: "Legacy", summary: "password=private-marker", appVersion: "1", buildNumber: "1")
    defaults.set(try JSONEncoder().encode([legacy]), forKey: "native-diagnostics")
    defaults.set("keep", forKey: "sync-metadata-test")
    let events = DiagnosticsLogStore(defaults: defaults)
    events.record(source: .sync, title: "Keep event")
    let store = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    await store.waitForPendingChanges()
    XCTAssertEqual(store.entries.count, 1)
    XCTAssertNil(store.entries[0].report)
    XCTAssertNil(defaults.data(forKey: "native-diagnostics"))
    XCTAssertTrue(DiagnosticPresentation.export(store.entries[0]).contains("Only the summary"))
    XCTAssertFalse(DiagnosticPresentation.export(store.entries[0]).contains("private-marker"))
    XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    let before = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    await before.waitForPendingChanges()
    XCTAssertEqual(before.entries.count, 1)
    store.clear()
    await store.waitForPendingChanges()
    let after = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    await after.waitForPendingChanges()
    XCTAssertTrue(after.entries.isEmpty)
    XCTAssertEqual(defaults.string(forKey: "sync-metadata-test"), "keep")
    XCTAssertEqual(DiagnosticsLogStore(defaults: defaults).entries.count, 1)
  }
}
