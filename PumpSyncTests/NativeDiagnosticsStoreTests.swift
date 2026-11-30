import XCTest
@testable import PumpSync

@MainActor
final class NativeDiagnosticsStoreTests: XCTestCase {
  func testRecordKeepsNewestEntriesFirstAndCapsAtFifty() {
    let suiteName = "NativeDiagnosticsStoreTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = NativeDiagnosticsStore(defaults: defaults)

    for index in 0..<55 {
      store.record(NativeDiagnosticEntry(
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

  func testPerformanceHistoryDistinguishesEmptyReportsFromRetainedMetrics() {
    let suiteName = "NativeDiagnosticsStoreTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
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
    store.record(empty)

    let histogram = entry(["applicationLaunchMetrics": ["histogrammedTimeToFirstDraw": [
      "histogramNumBuckets": 1, "histogramBuckets": [["bucketStart": "0 sec", "bucketEnd": "1 sec", "bucketCount": 2]]
    ]]])
    XCTAssertTrue(histogram.report?.measurements.isEmpty == true)
    XCTAssertTrue(histogram.shouldShowInPerformanceLog)
    store.record(histogram)

    let scalar = entry(["memoryMetrics": ["peakMemoryUsage": "24 MB"], "gpuMetrics": ["cumulativeGPUTime": "0 sec"]])
    XCTAssertEqual(scalar.report?.measurements["Peak memory"], "24 MB")
    XCTAssertEqual(scalar.report?.measurements["GPU time"], "0 sec")
    store.record(scalar)
    XCTAssertEqual(NativeDiagnosticsStore(defaults: defaults).entries.map(\.id), [scalar.id, histogram.id])
  }

  func testClearRemovesPersistedEntries() {
    let suiteName = "NativeDiagnosticsStoreTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = NativeDiagnosticsStore(defaults: defaults)

    store.record(NativeDiagnosticEntry(
      kind: .crash,
      title: "Crash",
      summary: "Signal 11",
      appVersion: "1.0.0",
      buildNumber: "1"
    ))
    store.clear()

    XCTAssertTrue(store.entries.isEmpty)
    XCTAssertTrue(NativeDiagnosticsStore(defaults: defaults).entries.isEmpty)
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
