import Foundation

enum SyncHistoryRange: Int, CaseIterable {
  case sevenDays = 7
  case fourteenDays = 14
  case thirtyDays = 30

  static let preferenceKey = "sync-history-range"
  static let defaultRange = Self.sevenDays

  var title: String { String(localized: "Past \(rawValue) days") }

  func includes(_ date: Date, relativeTo now: Date, calendar: Calendar) -> Bool {
    expiration(for: date, calendar: calendar).map { now < $0 } ?? true
  }

  func expiration(for date: Date, calendar: Calendar) -> Date? {
    calendar.date(byAdding: .day, value: rawValue, to: calendar.startOfDay(for: date))
  }
}

struct RecentSync: Identifiable, Equatable {
  enum ID: Hashable {
    case attempt(scope: UUID, operation: UUID)
    case latestSuccess(scope: UUID, completedAt: Date)
  }

  let id: ID
  let date: Date
  let completedAt: Date?
  let trigger: SyncTriggerReason?
  let outcome: SyncAttemptOutcome
  let returned: Int?
  let saved: Int?
  let permissionSkipped: Int?
  var retrievedWindow: DateInterval? = nil
  var duplicateCount: Int? = nil

  var duplicates: Int? {
    if let duplicateCount { return duplicateCount }
    if returned == 0 { return 0 }
    guard outcome == .completed, let returned, let saved, let permissionSkipped,
          returned >= 0, saved >= 0, saved <= returned,
          permissionSkipped >= 0, permissionSkipped <= returned - saved else { return nil }
    return returned - saved - permissionSkipped
  }

  var retrievalSummary: String? {
    guard let returned else { return nil }
    if let duplicates {
      let text = AttributedString(localized: "\(returned, format: .number) retrieved · ^[\(duplicates, format: .number) duplicate](inflect: true)")
      return String(text.inflected().characters)
    }
    return String(localized: "\(returned, format: .number) retrieved · duplicates unavailable")
  }

  var triggerTitle: String? {
    switch trigger {
    case .background: String(localized: "Background")
    case .appOpen: String(localized: "App open")
    case .manual: String(localized: "Manual")
    case nil: nil
    }
  }

  var status: String {
    switch outcome {
    case .completed: String(localized: "Completed")
    case .failed: String(localized: "Sync failed")
    case .interrupted: String(localized: "Sync interrupted")
    case .skipped: String(localized: "Sync skipped")
    case .blocked: String(localized: "Sync blocked")
    case .deferred: String(localized: "Sync deferred")
    case .canceled: String(localized: "Sync canceled")
    case .contextReplaced: String(localized: "Sync stopped after account or settings changed")
    }
  }

  var systemImage: String {
    switch outcome {
    case .completed:
      (permissionSkipped ?? 0) > 0 ? "exclamationmark.circle.fill" : "checkmark.circle.fill"
    case .failed, .interrupted, .blocked: "exclamationmark.circle.fill"
    case .skipped, .deferred: "clock.fill"
    case .canceled, .contextReplaced: "minus.circle.fill"
    }
  }

  var summary: String {
    guard outcome == .completed else { return status }
    guard let saved else { return String(localized: "Saved count unavailable") }
    if saved > 0 {
      let text = AttributedString(localized: "^[\(saved, format: .number) sample](inflect: true) saved")
      return String(text.inflected().characters)
    }
    if returned == 0 { return String(localized: "No new samples") }
    if let returned, returned > 0, duplicates == returned { return String(localized: "All samples already imported") }
    return String(localized: "No samples saved")
  }

  static func retained(metadata: SyncMetadata, attempts: [SyncAttempt]) -> [Self] {
    let scope = metadata.historyScopeID
    let scoped = attempts.filter { $0.historyScopeID == scope }
    var rows = scoped.compactMap { attempt -> Self? in
      guard let outcome = attempt.outcome else { return nil }
      return Self(id: .attempt(scope: scope, operation: attempt.operationID),
                  date: attempt.completedAt ?? attempt.startedAt, completedAt: attempt.completedAt,
                  trigger: attempt.trigger, outcome: outcome,
                  returned: attempt.returnedCount, saved: attempt.importedCount,
                  permissionSkipped: attempt.permissionSkippedCount, retrievedWindow: attempt.retrievedWindow,
                  duplicateCount: attempt.duplicateCount)
    }
    if let success = metadata.lastSuccessfulSyncAt,
       !scoped.contains(where: { attempt in
         // The metadata write precedes the terminal attempt timestamp.
         guard attempt.outcome == .completed, let completedAt = attempt.completedAt else { return false }
         return attempt.startedAt <= success && success <= completedAt
       }) {
      rows.append(Self(id: .latestSuccess(scope: scope, completedAt: success), date: success,
                       completedAt: success, trigger: nil, outcome: .completed,
                       returned: metadata.lastSampleCount, saved: metadata.lastImportedCount,
                       permissionSkipped: metadata.lastPermissionSkippedCount))
    }
    return rows.sorted { $0.date > $1.date }
  }
}

struct RecentSyncDay: Identifiable {
  let id: Date
  let runs: [RecentSync]

  static func groups(for runs: [RecentSync], calendar: Calendar) -> [Self] {
    let grouped = Dictionary(grouping: runs) { calendar.startOfDay(for: $0.date) }
    return grouped.keys.sorted(by: >).map { Self(id: $0, runs: grouped[$0, default: []]) }
  }

  func title(now: Date, calendar: Calendar) -> String {
    if calendar.isDate(id, inSameDayAs: now) { return String(localized: "Today") }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
       calendar.isDate(id, inSameDayAs: yesterday) { return String(localized: "Yesterday") }
    return id.formatted(date: .abbreviated, time: .omitted)
  }
}
