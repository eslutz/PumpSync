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
  var failureKind: SyncFailureKind? = nil

  var duplicates: Int? {
    if let duplicateCount { return duplicateCount }
    if returned == 0 { return 0 }
    guard outcome == .completed, let returned, let saved, let permissionSkipped,
          returned >= 0, saved >= 0, saved <= returned,
          permissionSkipped >= 0, permissionSkipped <= returned - saved else { return nil }
    return returned - saved - permissionSkipped
  }

  var retrievalSummary: String? {
    guard let returned, returned > 0 else { return nil }
    let received = String(localized: "\(returned, format: .number) received")
    guard let duplicates, duplicates > 0 else { return received }
    let skipped = AttributedString(localized: "^[\(duplicates, format: .number) duplicate](inflect: true) skipped")
    return received + " · " + String(skipped.inflected().characters)
  }

  /// Why a run didn't finish, in a few words for its history row.
  var failureSummary: String? {
    guard outcome == .failed, let failureKind else { return nil }
    return switch failureKind {
    case .network: String(localized: "Couldn’t reach Tandem")
    case .signIn: String(localized: "Tandem sign-in needs updating")
    case .healthAccess: String(localized: "Apple Health access is off")
    case .rateLimited: String(localized: "Tandem is busy")
    case .other: nil
    }
  }

  /// A completed check that found nothing; consecutive ones fold into one history row.
  var isNothingNew: Bool { outcome == .completed && returned == 0 && (permissionSkipped ?? 0) == 0 }

  var triggerTitle: String? {
    switch trigger {
    case .background: String(localized: "Started in the background")
    case .appOpen: String(localized: "Started when the app opened")
    case .manual: String(localized: "Started from Sync now")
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
    let skipped = permissionSkipped ?? 0
    if saved > 0 && skipped > 0 {
      return String(localized: "\(saved, format: .number) saved, \(skipped, format: .number) skipped")
    }
    if saved > 0 {
      let text = AttributedString(localized: "^[\(saved, format: .number) record](inflect: true) saved")
      return String(text.inflected().characters)
    }
    if returned == 0 { return String(localized: "No new records") }
    if let returned, returned > 0, duplicates == returned { return String(localized: "Only duplicates received") }
    return String(localized: "No records saved")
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
                  duplicateCount: attempt.duplicateCount, failureKind: attempt.failureKind)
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
    // A retained operation can occur only once in navigation and in SwiftUI's ForEach.
    var seen = Set<ID>()
    return rows.sorted { $0.date > $1.date }.filter { seen.insert($0.id).inserted }
  }
}

/// One row in the Sync history: a single run, or several checks in a row that found nothing new.
enum RecentSyncEntry: Identifiable, Equatable {
  case run(RecentSync)
  case quiet(newest: RecentSync, oldest: Date, count: Int)

  var id: RecentSync.ID { newest.id }

  /// The run a row opens: the newest one it covers.
  var newest: RecentSync {
    switch self {
    case .run(let run), .quiet(let run, _, _): run
    }
  }

  /// Fold adjacent checks without building an array for every quiet spell.
  /// The input is already ordered newest first.
  static func entries(for runs: [RecentSync]) -> [Self] {
    var entries: [Self] = []
    for run in runs {
      guard run.isNothingNew else { entries.append(.run(run)); continue }
      switch entries.last {
      case .run(let previous) where previous.isNothingNew:
        entries[entries.count - 1] = .quiet(newest: previous, oldest: run.date, count: 2)
      case .quiet(let newest, _, let count):
        entries[entries.count - 1] = .quiet(newest: newest, oldest: run.date, count: count + 1)
      default:
        entries.append(.run(run))
      }
    }
    return entries
  }
}

struct RecentSyncDay: Identifiable {
  let id: Date
  let entries: [RecentSyncEntry]
  let firstRow: Int

  static func groups(for runs: [RecentSync], calendar: Calendar) -> [Self] {
    let grouped = Dictionary(grouping: runs) { calendar.startOfDay(for: $0.date) }
    var offset = 0
    return grouped.sorted { $0.key > $1.key }.map { day, runs in
      let entries = RecentSyncEntry.entries(for: runs)
      defer { offset += entries.count }
      return Self(id: day, entries: entries, firstRow: offset)
    }
  }

  func title(now: Date, calendar: Calendar) -> String {
    if calendar.isDate(id, inSameDayAs: now) { return String(localized: "Today") }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
       calendar.isDate(id, inSameDayAs: yesterday) { return String(localized: "Yesterday") }
    return id.formatted(date: .abbreviated, time: .omitted)
  }
}
