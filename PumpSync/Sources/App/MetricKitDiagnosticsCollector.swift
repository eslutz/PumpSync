import Foundation
import MetricKit

/// Owns exactly one ingestion path. Retaining this object retains its listener;
/// releasing it unregisters the legacy subscriber or cancels both async tasks.
final class MetricKitDiagnosticsCollector {
  private let implementation: AnyObject?

  init(store: NativeDiagnosticsStore, bundle: Bundle = .main, isEnabled: Bool = true) {
    if !isEnabled {
      implementation = nil
    } else if #available(iOS 27.0, *) {
      implementation = AsyncMetricKitCollector(store: store)
      NativePerformance.metricCollectorStarted(modern: true)
    } else {
      implementation = LegacyMetricKitCollector(store: store)
      NativePerformance.metricCollectorStarted(modern: false)
    }
  }

  static func reportSummary(_ report: NativeDiagnosticReport) -> String {
    let keys = ["Foreground time", "CPU time", "Wi-Fi downloaded", "Disk writes"]
    let available = keys.filter { report.measurements[$0] != nil }
    let ordered = available + report.measurements.keys.filter { !keys.contains($0) }.sorted()
    let rows = ordered.prefix(4).compactMap { key in report.measurements[key].map { "\(key): \($0)" } }
    if !rows.isEmpty { return rows.joined(separator: " · ") }
    return report.hasRetainedData ? "Measurements are available in the report data." : "No supported summary measurements in this report."
  }

  /// Select leaf names before redacting. A compact summary needs only its
  /// scalar measurements, not every bucket or call-stack field in the report.
  static func flatten(_ value: Any, selecting fields: Set<String>? = nil) -> [String: String] {
    var result: [String: String] = [:]
    func visit(_ value: Any, path: String, field: String) {
      if let dictionary = value as? [String: Any] {
        for (key, child) in dictionary {
          visit(child, path: path.isEmpty ? key : "\(path).\(key)", field: key)
        }
      } else if let array = value as? [Any] {
        for (index, child) in array.enumerated() {
          visit(child, path: "\(path)[\(index)]", field: "")
        }
      } else if !path.isEmpty, fields?.contains(field) != false, result[path] == nil {
        if let number = value as? NSNumber {
          result[path] = number.stringValue
        } else if let string = value as? String, !string.isEmpty {
          result[path] = DiagnosticsLogStore.redacted(string)
        }
      }
    }
    visit(value, path: "", field: "")
    return result
  }

}

@available(iOS 27.0, *)
private final class AsyncMetricKitCollector {
  private let manager: MetricManager
  private let metricTask: Task<Void, Never>
  private let diagnosticTask: Task<Void, Never>

  init(store: NativeDiagnosticsStore) {
    let manager = MetricManager()
    self.manager = manager
    metricTask = Task.detached(priority: .utility) { [manager, store] in
      for await report in manager.metricReports {
        guard !Task.isCancelled else { return }
        let entry = NativePerformance.measure("Normalize MetricKit report") { MetricKitReportAdapter.performanceEntry(report) }
        guard !Task.isCancelled else { return }
        await store.record(entry)
      }
    }
    diagnosticTask = Task.detached(priority: .utility) { [manager, store] in
      for await report in manager.diagnosticReports {
        guard !Task.isCancelled else { return }
        let entry = NativePerformance.measure("Normalize MetricKit diagnostic") { MetricKitReportAdapter.diagnosticEntry(report) }
        guard !Task.isCancelled else { return }
        await store.record(entry)
      }
    }
  }

  deinit {
    metricTask.cancel()
    diagnosticTask.cancel()
  }
}

// Keeping the legacy types inside their supported OS range avoids deprecation
// warnings without disabling warnings or subscribing twice on newer systems.
@available(iOS, introduced: 13.0, obsoleted: 27.0)
private final class LegacyMetricKitCollector: NSObject, MXMetricManagerSubscriber {
  private let store: NativeDiagnosticsStore

  init(store: NativeDiagnosticsStore) {
    self.store = store
    super.init()
    MXMetricManager.shared.add(self)
  }

  deinit { MXMetricManager.shared.remove(self) }

  func didReceive(_ payloads: [MXMetricPayload]) {
    for payload in payloads {
      let json = (try? JSONSerialization.jsonObject(with: payload.jsonRepresentation())) ?? [:]
      let report = NativeDiagnosticReport.make(from: json, windowStart: payload.timeStampBegin, windowEnd: payload.timeStampEnd)
      let entry = NativeDiagnosticEntry(
        timestamp: payload.timeStampEnd, kind: .performance, title: "Performance metrics",
        summary: MetricKitDiagnosticsCollector.reportSummary(report),
        appVersion: payload.latestApplicationVersion + (payload.includesMultipleApplicationVersions ? " (multiple versions)" : ""),
        buildNumber: payload.metaData?.applicationBuildVersion ?? "Not reported", report: report
      )
      Task { [store] in await store.record(entry) }
    }
  }

  func didReceive(_ payloads: [MXDiagnosticPayload]) {
    for payload in payloads {
      let json = (try? JSONSerialization.jsonObject(with: payload.jsonRepresentation())) as? [String: Any] ?? [:]
      let report = NativeDiagnosticReport.make(from: json, windowStart: payload.timeStampBegin, windowEnd: payload.timeStampEnd)
      let kind: NativeDiagnosticKind
      let title: String
      if !(payload.crashDiagnostics ?? []).isEmpty {
        kind = .crash; title = "Crash diagnostic"
      } else if !(payload.hangDiagnostics ?? []).isEmpty {
        kind = .hang; title = "Hang diagnostic"
      } else if !(payload.cpuExceptionDiagnostics ?? []).isEmpty {
        kind = .cpuException; title = "CPU exception diagnostic"
      } else {
        kind = .diagnostic; title = "Native diagnostic"
      }
      let entry = NativeDiagnosticEntry(
        timestamp: payload.timeStampEnd, kind: kind, title: title,
        summary: "MetricKit delivered a native diagnostic report. Open details for retained fields.",
        appVersion: "Not reported", buildNumber: "Not reported", report: report
      )
      Task { [store] in await store.record(entry) }
    }
  }
}
