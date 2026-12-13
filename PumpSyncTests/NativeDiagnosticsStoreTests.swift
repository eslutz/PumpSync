import XCTest
@testable import PumpSync

@MainActor
final class NativeDiagnosticsStoreTests: XCTestCase {
  func testRecordKeepsNewestEntriesFirstAndCapsAtFifty() async throws {
    let suiteName = "NativeDiagnosticsStoreTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = NativeDiagnosticsStore(defaults: defaults)

    for index in 0..<55 {
      await store.record(NativeDiagnosticEntry(
        timestamp: Date(timeIntervalSince1970: TimeInterval(index)),
        kind: .performance,
        title: "Entry \(index)",
        summary: "Summary \(index)",
        appVersion: "1.0.0",
        buildNumber: "1"
      ))
    }

    XCTAssertEqual(store.entries.count, 50)
    XCTAssertEqual(store.entries.first?.title, "Entry 54")
    XCTAssertEqual(store.entries.last?.title, "Entry 5")
  }

  func testPerformanceHistoryDistinguishesEmptyReportsFromRetainedMetrics() async throws {
    let suiteName = "NativeDiagnosticsStoreTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = NativeDiagnosticsStore(defaults: defaults)
    func entry(_ payload: [String: Any]) -> NativeDiagnosticEntry {
      let report = NativeDiagnosticReport.make(from: payload, windowStart: .distantPast, windowEnd: .now)
      return NativeDiagnosticEntry(kind: .performance, title: "Performance metrics",
        summary: MetricKitDiagnosticsCollector.reportSummary(report), appVersion: "1", buildNumber: "1", report: report)
    }

    let empty = entry(["cpuMetrics": [:], "memoryMetrics": [
      "averageSuspendedMemory": ["averageValue": "0 B", "sampleCount": 0]
    ]])
    XCTAssertFalse(empty.shouldShowInPerformanceLog)
    await store.record(empty)

    let histogram = entry(["applicationLaunchMetrics": ["histogrammedTimeToFirstDraw": [
      "histogramNumBuckets": 1, "histogramBuckets": [["bucketStart": "0 sec", "bucketEnd": "1 sec", "bucketCount": 2]]
    ]]])
    XCTAssertTrue(histogram.report?.measurements.isEmpty == true)
    XCTAssertTrue(histogram.shouldShowInPerformanceLog)
    await store.record(histogram)

    let scalar = entry(["memoryMetrics": ["peakMemoryUsage": "24 MB"], "gpuMetrics": ["cumulativeGPUTime": "0 sec"]])
    XCTAssertEqual(scalar.report?.measurements["Peak memory"], "24 MB")
    XCTAssertEqual(scalar.report?.measurements["GPU time"], "0 sec")
    await store.record(scalar)
    let restored = NativeDiagnosticsStore(defaults: defaults)
    await restored.waitForPendingChanges()
    XCTAssertEqual(restored.entries.map(\.id), [scalar.id, histogram.id])
    XCTAssertEqual(restored.visibleEntries, restored.entries)
  }

  func testClearRemovesPersistedEntries() async throws {
    let suiteName = "NativeDiagnosticsStoreTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = NativeDiagnosticsStore(defaults: defaults)

    await store.record(NativeDiagnosticEntry(
      kind: .crash,
      title: "Crash",
      summary: "Signal 11",
      appVersion: "1.0.0",
      buildNumber: "1"
    ))
    store.clear()
    await store.waitForPendingChanges()

    XCTAssertTrue(store.entries.isEmpty)
    let restored = NativeDiagnosticsStore(defaults: defaults)
    await restored.waitForPendingChanges()
    XCTAssertTrue(restored.entries.isEmpty)
  }

  func testFullPerformanceHistoryRetainsReportsAndMeasurementsOnRelaunch() async throws {
    let suite = "NativeDiagnosticsStoreTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let buckets: [[String: Any]] = (0..<20).map { index in
      ["bucketStart": "\(index) ms", "bucketEnd": "\(index + 1) ms", "bucketCount": index]
    }
    let report = NativeDiagnosticReport.make(from: [
      "applicationLaunchMetrics": ["histogrammedTimeToFirstDraw": [
        "histogramNumBuckets": buckets.count, "histogramBuckets": buckets
      ]],
      "cpuMetrics": ["cumulativeCPUTime": "5 sec"]
    ])
    let history = (0..<50).map { index in
      NativeDiagnosticEntry(kind: .performance, title: "Report \(index)", summary: "CPU time",
                            appVersion: "1", buildNumber: "2", report: report)
    }
    let data = try JSONEncoder().encode(history)
    try data.write(to: directory.appendingPathComponent("reports.json"), options: .atomic)
    let began = ContinuousClock.now
    let store = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    let initialized = ContinuousClock.now
    XCTAssertTrue(store.isLoading)
    await store.waitForPendingChanges()
    XCTAssertFalse(store.isLoading)
    print("DIAGNOSTICS_RESTORE bytes=\(data.count) init=\(began.duration(to: initialized)) total=\(began.duration(to: .now))")
    XCTAssertEqual(store.entries.count, history.count)
    XCTAssertEqual(store.entries.map(\.id), history.map(\.id))
    XCTAssertTrue(store.entries.allSatisfy { $0.report?.measurements["CPU time"] == "5 sec" })
    XCTAssertEqual(store.entries.last?.report?.json, report.json)
    XCTAssertNil(store.storageMessage)
  }

  func testEmptyLaunchAndUnchangedProtectedReportsDoNotRewriteFiles() async throws {
    let suite = "NativeDiagnosticsStoreTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    let file = directory.appendingPathComponent("reports.json")
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    let store = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    await store.waitForPendingChanges()
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

    let report = NativeDiagnosticReport.make(from: ["memoryMetrics": ["peakMemoryUsage": "24 MB"]])
    let entry = NativeDiagnosticEntry(kind: .performance, title: "Performance", summary: "Peak memory",
                                      appVersion: "1", buildNumber: "2", report: report)
    await store.record(entry)
    let original = Date(timeIntervalSince1970: 1_800_000)
    try FileManager.default.setAttributes([.modificationDate: original], ofItemAtPath: file.path)
    let relaunched = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    await relaunched.waitForPendingChanges()
    XCTAssertNil(relaunched.storageMessage)
    XCTAssertEqual(relaunched.entries, [entry])
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    XCTAssertEqual(attributes[.modificationDate] as? Date, original)
    let protection = try file.resourceValues(forKeys: [.fileProtectionKey]).fileProtection
#if !targetEnvironment(simulator)
    XCTAssertNotNil(protection)
#endif
    if let protection { XCTAssertEqual(protection, .completeUntilFirstUserAuthentication) }
    XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
  }

  func testPendingOrFailedClearHidesReportsUntilStorageRecovers() async throws {
    let suite = "NativeDiagnosticsStoreTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(suite)
    let directory = root.appendingPathComponent("reports")
    let backup = root.appendingPathComponent("original")
    defer { defaults.removePersistentDomain(forName: suite); try? files.removeItem(at: root) }
    let store = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    let entry = NativeDiagnosticEntry(kind: .hang, title: "Report", summary: "Hang", appVersion: "1", buildNumber: "2")
    await store.record(entry)
    XCTAssertEqual(store.visibleEntries, [entry])

    // Simulate loss of write access without changing the saved report.
    try files.moveItem(at: directory, to: backup)
    try Data("blocked".utf8).write(to: directory)
    store.clear()
    XCTAssertTrue(store.visibleEntries.isEmpty)
    await store.waitForPendingChanges()
    XCTAssertNotNil(store.storageMessage)
    XCTAssertTrue(store.visibleEntries.isEmpty)
    XCTAssertEqual(store.entries, [entry])

    try files.removeItem(at: directory)
    try files.moveItem(at: backup, to: directory)
    store.reloadIfUnavailable()
    await store.waitForPendingChanges()
    XCTAssertNil(store.storageMessage)
    XCTAssertEqual(store.visibleEntries, [entry])
    store.clear()
    store.clear()
    XCTAssertTrue(store.visibleEntries.isEmpty)
    await store.waitForPendingChanges()
    XCTAssertTrue(store.entries.isEmpty)
    XCTAssertTrue(store.visibleEntries.isEmpty)
  }

  func testMalformedLegacyReportsRemainAvailableForRecovery() async throws {
    let suite = "NativeDiagnosticsStoreTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    let key = "native-diagnostics"
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    let malformed = Data("incomplete".utf8)
    defaults.set(malformed, forKey: key)
    let store = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    await store.waitForPendingChanges()
    XCTAssertNotNil(store.storageMessage)
    XCTAssertEqual(defaults.data(forKey: key), malformed)
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("reports.json").path))
    let recovered = NativeDiagnosticEntry(kind: .hang, title: "Recovered", summary: "Hang", appVersion: "1", buildNumber: "2")
    defaults.set(try JSONEncoder().encode([recovered]), forKey: key)
    store.reloadIfUnavailable()
    await store.waitForPendingChanges()
    XCTAssertNil(store.storageMessage)
    XCTAssertEqual(store.entries, [recovered])
    XCTAssertNil(defaults.data(forKey: key))
  }

  func testIncomingReportAndClearRespectPendingRestoreAndFileOrder() async throws {
    let suite = "NativeDiagnosticsStoreTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    func report(_ title: String) -> NativeDiagnosticEntry {
      NativeDiagnosticEntry(kind: .hang, title: title, summary: "Hang", appVersion: "1", buildNumber: "2")
    }
    let first = report("First")
    let next = report("Second")
    let last = report("Third")
    defaults.set(try JSONEncoder().encode([first]), forKey: "native-diagnostics")
    let store = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    XCTAssertTrue(store.isLoading)
    await store.record(next)
    XCTAssertFalse(store.isLoading)
    XCTAssertEqual(store.entries.map(\.id), [next.id, first.id])
    XCTAssertNil(defaults.object(forKey: "native-diagnostics"))

    let reopening = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    XCTAssertTrue(reopening.isLoading)
    reopening.clear()
    await reopening.record(last)
    XCTAssertEqual(reopening.entries.map(\.id), [last.id])
    XCTAssertEqual(reopening.visibleEntries, reopening.entries)
    let restored = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    await restored.waitForPendingChanges()
    XCTAssertEqual(restored.entries, [last])
  }

  func testDamagedFilePreservesBothCopiesUntilTheFileCanBeRead() async throws {
    let suite = "NativeDiagnosticsStoreTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    let file = directory.appendingPathComponent("reports.json")
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let entry = NativeDiagnosticEntry(kind: .crash, title: "Recovered", summary: "Hang", appVersion: "1", buildNumber: "2")
    let corrupt = Data("not a report".utf8)
    let legacy = try JSONEncoder().encode([NativeDiagnosticEntry]())
    defaults.set(legacy, forKey: "native-diagnostics")
    try corrupt.write(to: file)
    let store = NativeDiagnosticsStore(defaults: defaults, directory: directory)
    store.clear()
    await store.record(entry)
    XCTAssertNotNil(store.storageMessage)
    XCTAssertEqual(try Data(contentsOf: file), corrupt)
    XCTAssertEqual(defaults.data(forKey: "native-diagnostics"), legacy)
    try JSONEncoder().encode([entry]).write(to: file)
    store.reloadIfUnavailable()
    await store.waitForPendingChanges()
    XCTAssertNil(store.storageMessage)
    XCTAssertEqual(store.entries, [entry])
    XCTAssertNil(defaults.data(forKey: "native-diagnostics"))
  }

  func testMetricKitFlattenRedactsSensitiveValues() {
    let flattened = MetricKitDiagnosticsCollector.flatten([
      "diagnosticMetaData": [
        "message": "Failure for support@example.com with Bearer eyJhbGciOi.fake-token-value-1234567890"
      ]
    ])

    let value = flattened.values.joined(separator: " ")
    XCTAssertFalse(value.contains("support@example.com"))
    XCTAssertFalse(value.contains("fake-token-value"))
    XCTAssertTrue(value.contains("[redacted email]"))
    XCTAssertTrue(value.contains("Bearer [redacted token]"))
  }
}
