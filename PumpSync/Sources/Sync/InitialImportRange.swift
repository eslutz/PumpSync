import Foundation

enum InitialImportRange: String, CaseIterable, Codable, Identifiable {
  case startFromNow
  case pastTwoDays
  case pastWeek
  case pastTwoWeeks

  static let `default`: InitialImportRange = .startFromNow

  var id: String { rawValue }

  var title: String {
    switch self {
    case .startFromNow:
      return "Start from now"
    case .pastTwoDays:
      return "Past 2 days"
    case .pastWeek:
      return "Past 7 days"
    case .pastTwoWeeks:
      return "Past 14 days"
    }
  }

  /// Shown under the option in the first-run history list.
  var detail: String? {
    switch self {
    case .startFromNow: return String(localized: "Records ending now or later")
    case .pastTwoWeeks: return String(localized: "The most Tandem history PumpSync imports")
    case .pastTwoDays, .pastWeek: return nil
    }
  }

  func minimumDate(relativeTo now: Date, calendar: Calendar = .current) -> Date {
    switch self {
    case .startFromNow:
      return now
    case .pastTwoDays:
      return startOfDay(daysBeforeNow: 2, relativeTo: now, calendar: calendar)
    case .pastWeek:
      return startOfDay(daysBeforeNow: 7, relativeTo: now, calendar: calendar)
    case .pastTwoWeeks:
      // Align the first request with the actual window. A normal 14-day
      // selection at midday must not produce a warning about missing history.
      return max(startOfDay(daysBeforeNow: 14, relativeTo: now, calendar: calendar),
                 TandemSyncRequest.earliestStart(relativeTo: now))
    }
  }

  private func startOfDay(daysBeforeNow days: Int, relativeTo now: Date, calendar: Calendar) -> Date {
    let startOfToday = calendar.startOfDay(for: now)
    return calendar.date(byAdding: .day, value: -days, to: startOfToday) ?? startOfToday
  }
}
