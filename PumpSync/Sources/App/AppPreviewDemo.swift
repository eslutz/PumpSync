#if DEBUG
import Foundation

/// Debug-only data and pacing for the App Store preview recordings.
///
/// Enabled with `--pumpsync-app-preview` on top of screenshot mode. It never reaches
/// Tandem, HealthKit or the import ledger: the sync it drives only updates the
/// on-screen state and the attempt history, so the recording shows realistic
/// volume at a pace a viewer can follow.
enum AppPreviewDemo {
  static var isEnabled: Bool {
    AppLaunchEnvironment.isScreenshotMode
      && ProcessInfo.processInfo.arguments.contains("--pumpsync-app-preview")
  }

  /// Seconds each visible sync stage stays on screen.
  static let preparingSeconds: Double = 0.9
  static let downloadingSeconds: Double = 2.4
  static let savingSeconds: Double = 2.2

  /// A later Sync now picks up what the pump logged since the first import.
  static let followUpRecordCount = 6

  /// Pump history between two dates: 30-minute basal segments, about five boluses
  /// and four carb entries a day. Values and times repeat each day so every
  /// recording shows the same numbers.
  static func samples(from start: Date, to end: Date, calendar: Calendar = .current) -> [SampleDTO] {
    guard start < end else { return [] }
    let source = SourceDTO(deviceId: "Synthetic pump", eventIds: [])
    let basalRates: [Decimal] = [0.35, 0.35, 0.3, 0.3, 0.3, 0.4, 0.45, 0.45, 0.4, 0.35, 0.35, 0.4]
    // (minutes after midnight, bolus units, carbs grams)
    let meals: [(Int, Decimal, Decimal?)] = [
      (7 * 60 + 10, 4.2, 42), (10 * 60 + 30, 1.0, nil), (12 * 60 + 25, 5.1, 55),
      (15 * 60 + 40, 1.5, 18), (18 * 60 + 50, 6.0, 64)
    ]
    var result: [SampleDTO] = []
    var day = calendar.startOfDay(for: start)
    while day < end {
      let key = Int(day.timeIntervalSince1970 / 86_400)
      for slot in 0..<48 {
        let segmentStart = day.addingTimeInterval(Double(slot) * 1_800)
        let segmentEnd = segmentStart.addingTimeInterval(1_800)
        guard segmentStart >= start, segmentEnd <= end else { continue }
        let rate = basalRates[(slot / 4) % basalRates.count]
        result.append(.init(externalId: "preview-basal-\(key)-\(slot)", type: "insulin.basal", value: rate / 2,
                            unit: "IU", startAt: segmentStart, endAt: segmentEnd, metadata: [:], source: source))
      }
      for (index, meal) in meals.enumerated() {
        let at = day.addingTimeInterval(Double(meal.0) * 60)
        guard at >= start, at <= end else { continue }
        result.append(.init(externalId: "preview-bolus-\(key)-\(index)", type: "insulin.bolus", value: meal.1,
                            unit: "IU", startAt: at, endAt: at, metadata: [:], source: source))
        if let carbs = meal.2 {
          result.append(.init(externalId: "preview-carbs-\(key)-\(index)", type: "nutrition.carbohydrates",
                              value: carbs, unit: "g", startAt: at, endAt: at, metadata: [:], source: source))
        }
      }
      guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
      day = next
    }
    return result.sorted { $0.startAt > $1.startAt }
  }

  /// Records the first import would bring in for the chosen range.
  static func firstImportCount(range: InitialImportRange, now: Date = Date()) -> Int {
    let start = range.minimumDate(relativeTo: now)
    // "Start from now" still shows a little activity so the stages are visible.
    guard start < now.addingTimeInterval(-60) else { return followUpRecordCount }
    return samples(from: start, to: now).count
  }
}
#endif
