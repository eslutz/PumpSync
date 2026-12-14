import Foundation

/// Retain supported numeric fields and validated metadata instead of full crash payloads.
struct NativeDiagnosticReport: Codable, Equatable, Sendable {
  private static let groups: Set<String> = [
    "timeStampBegin", "timeStampEnd", "cpuMetrics", "memoryMetrics", "diskIOMetrics", "networkTransferMetrics",
    "applicationTimeMetrics", "applicationLaunchMetrics", "applicationResponsivenessMetrics",
    "cellularConditionMetrics", "applicationExitMetrics", "gpuMetrics", "displayMetrics", "animationMetrics",
    "locationActivityMetrics", "crashDiagnostics", "hangDiagnostics", "cpuExceptionDiagnostics",
    "diskWriteExceptionDiagnostics"
  ]
  private static let fields: Set<String> = [
    "exceptionType", "exceptionCode", "signal", "terminationReason", "callStackTree", "callStacks",
    "callStackRootFrames", "subFrames", "binaryUUID", "offsetIntoBinaryTextSegment", "address", "threadAttributed",
    "duration", "totalCPUTime", "totalSampledTime", "writesCaused",
    "cumulativeCPUTime", "cumulativeGPUTime", "cumulativeForegroundTime", "cumulativeBackgroundTime",
    "cumulativeHangTime", "cumulativeMemoryResourceLimitTime", "cumulativeLogicalWrites",
    "cumulativeCellularDownload", "cumulativeCellularUpload", "cumulativeWifiDownload", "cumulativeWifiUpload",
    "histogrammedTimeToFirstDraw", "histogrammedOptimizedTimeToFirstDraw", "histogrammedExtendedLaunch",
    "histogrammedApplicationResumeTime", "histogrammedAppLaunchTime", "histogrammedTimeToHang",
    "histogramNumBuckets", "histogramValue", "histogramBuckets", "bucketStart", "bucketEnd", "bucketCount",
    "averageSuspendedMemory", "peakMemoryUsage", "averagePixelLuminance", "cumulativeBestAccuracyTime",
    "cumulativeBestAccuracyForNavigationTime", "cumulativeNearestTenMetersAccuracyTime", "cumulativeHundredMetersAccuracyTime",
    "cumulativeKilometerAccuracyTime", "cumulativeThreeKilometersAccuracyTime", "averageMemory", "averageValue",
    "sampleCount", "standardDeviation", "foregroundExitData", "backgroundExitData",
    "cumulativeNormalAppExitCount", "cumulativeMemoryResourceLimitExitCount", "cumulativeAbnormalExitCount",
    "cumulativeBadAccessExitCount", "cumulativeIllegalInstructionExitCount", "cumulativeAppWatchdogExitCount",
    "cumulativeCPUResourceLimitExitCount", "cumulativeBackgroundTaskAssertionTimeoutExitCount",
    "cumulativeSuspendedWithLockedFileExitCount", "cumulativeMemoryPressureExitCount"
  ]

  private static let measurementNames = [
    "cumulativeForegroundTime": "Foreground time", "cumulativeBackgroundTime": "Background time",
    "cumulativeCPUTime": "CPU time", "cumulativeLogicalWrites": "Disk writes",
    "cumulativeWifiDownload": "Wi-Fi downloaded", "cumulativeWifiUpload": "Wi-Fi uploaded",
    "cumulativeGPUTime": "GPU time", "peakMemoryUsage": "Peak memory",
    "cumulativeCellularDownload": "Cellular data downloaded", "cumulativeCellularUpload": "Cellular data uploaded",
    "cumulativeHangTime": "Hang time"
  ]
  private static let measurementKeys = Set(measurementNames.keys)

  let windowStart: Date?
  let windowEnd: Date?
  let measurements: [String: String]
  let json: String

  var hasRetainedData: Bool {
    if !measurements.isEmpty { return true }
    guard let payload = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return false }
    let metrics = payload.filter { $0.key != "timeStampBegin" && $0.key != "timeStampEnd" }
    let values = MetricKitDiagnosticsCollector.flatten(metrics)
    return values.contains { path, value in
      switch path.split(separator: ".").last {
      case "histogramNumBuckets", "bucketStart", "bucketEnd": return false
      case "bucketCount", "sampleCount": return (Int(value) ?? 0) > 0
      case "averageValue", "averageMemory", "standardDeviation":
        let group = path.split(separator: ".").dropLast().joined(separator: ".")
        return values[group + ".sampleCount"] != "0"
      default: return true
      }
    }
  }

  static func make(from payload: Any, windowStart: Date? = nil, windowEnd: Date? = nil) -> NativeDiagnosticReport {
    let source = payload as? [String: Any] ?? [:]
    var safe = sanitizedGroups(source)
    if let windowStart { safe["timeStampBegin"] = DiagnosticPresentation.exactTime(windowStart) }
    if let windowEnd { safe["timeStampEnd"] = DiagnosticPresentation.exactTime(windowEnd) }
    let data = (try? JSONSerialization.data(withJSONObject: safe, options: [.sortedKeys])) ?? Data("{}".utf8)
    let selected = MetricKitDiagnosticsCollector.flatten(safe, selecting: measurementKeys)
    var measurements: [String: String] = [:]
    for (path, value) in selected.sorted(by: { $0.key < $1.key }) {
      guard let field = path.split(separator: ".").last, let label = measurementNames[String(field)],
            measurements[label] == nil else { continue }
      measurements[label] = value
    }
    return NativeDiagnosticReport(windowStart: windowStart ?? date(source["timeStampBegin"]), windowEnd: windowEnd ?? date(source["timeStampEnd"]), measurements: measurements, json: String(decoding: data, as: UTF8.self))
  }

  // Only indent the report when someone asks to see or share it. Nested
  // call stacks can otherwise occupy much more space than the data itself.
  var exportJSON: String? {
    guard let source = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
          let data = try? JSONSerialization.data(withJSONObject: Self.sanitizedGroups(source),
                                                 options: [.sortedKeys, .prettyPrinted]) else { return nil }
    return String(decoding: data, as: UTF8.self)
  }

  private static func sanitizedGroups(_ source: [String: Any]) -> [String: Any] {
    source.filter { groups.contains($0.key) }.compactMapValues(sanitize)
  }

  private static func date(_ value: Any?) -> Date? {
    guard let string = value as? String else { return nil }
    return JSONCodec.parseDate(string)
  }

  // Reuse the allowlist across all histogram buckets. Horizontal spacing is
  // valid inside a measurement, but extra lines and trailing text are not.
  private static let typedValue = try? NSRegularExpression(
    pattern: #"\A(?:0x[0-9a-fA-F]+|SIG[A-Z0-9]+|EXC_[A-Z_]+|-?[0-9]+(?:\.[0-9]+)?(?:\h*(?:ms|s|sec|min|hr|h|B|kB|MB|GB|bytes|kilobytes|megabytes|percent|%|apl))?)\z"#
  )

  private static func sanitize(_ value: Any) -> Any? {
    if let number = value as? NSNumber { return number.doubleValue.isFinite ? number : nil }
    if let dictionary = value as? [String: Any] {
      return dictionary.filter { fields.contains($0.key) || $0.key.wholeMatch(of: /bucket[0-9]+/) != nil }.compactMapValues(sanitize)
    }
    if let array = value as? [Any] { return array.compactMap(sanitize) }
    guard let string = value as? String else { return nil }
    let length = string.utf8.count
    // UUID(uuidString:) can accept a valid prefix before an embedded NUL.
    if length == 36, UUID(uuidString: string) != nil { return string }
    if length >= 20, date(string) != nil { return string }
    let range = NSRange(string.startIndex..., in: string)
    guard typedValue?.firstMatch(in: string, range: range)?.range == range else { return nil }
    return string
  }
}
