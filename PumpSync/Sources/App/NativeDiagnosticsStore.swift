import Foundation
import Observation

enum NativeDiagnosticKind: String, Codable, Sendable {
  case crash = "Crash"
  case performance = "Performance"
  case hang = "Hang"
  case cpuException = "CPU Exception"
  case diagnostic = "Diagnostic"
}

struct NativeDiagnosticEntry: Identifiable, Codable, Equatable, Sendable {
  let id: UUID
  let timestamp: Date
  let kind: NativeDiagnosticKind
  let title: String
  let summary: String
  let appVersion: String
  let buildNumber: String
  var report: NativeDiagnosticReport? = nil

  var shouldShowInPerformanceLog: Bool {
    guard kind == .performance else { return true }
    if let report { return report.hasRetainedData }
    return !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  init(
    id: UUID = UUID(),
    timestamp: Date = Date(),
    kind: NativeDiagnosticKind,
    title: String,
    summary: String,
    appVersion: String,
    buildNumber: String,
    report: NativeDiagnosticReport? = nil
  ) {
    self.id = id
    self.timestamp = timestamp
    self.kind = kind
    self.title = DiagnosticsLogStore.redacted(title)
    self.summary = DiagnosticsLogStore.redacted(summary)
    self.appVersion = DiagnosticsLogStore.redacted(appVersion)
    self.buildNumber = DiagnosticsLogStore.redacted(buildNumber)
    self.report = report
  }
}

@MainActor
@Observable
final class NativeDiagnosticsStore {
  private static let defaultsKey = "native-diagnostics"
  private let defaults: UserDefaults
  private var archive: NativeDiagnosticsArchive
  @ObservationIgnored private var pending: Task<Void, Never>?
  private var pendingClears = 0
  private(set) var isLoading = false

  var entries: [NativeDiagnosticEntry] { archive.entries }
  // A clear revokes permission to display, copy or share reports before
  // the queued disk write finishes. Preserve the archive for recovery.
  var visibleEntries: [NativeDiagnosticEntry] {
    guard pendingClears == 0, archive.recovery == nil else { return [] }
    return archive.visibleEntries
  }

  var storageMessage: String? {
    switch archive.recovery {
    case .restore: String(localized: "Performance diagnostics are temporarily unavailable. Existing reports have been preserved.")
    case .save: String(localized: "Performance diagnostics could not be saved. Existing reports have been preserved.")
    case nil: nil
    }
  }

  init(defaults: UserDefaults = .standard, directory: URL? = nil) {
    self.defaults = defaults
    let location = directory ?? (defaults === UserDefaults.standard
      ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("NativeDiagnostics", isDirectory: true) : nil)
    archive = NativeDiagnosticsArchive(directory: location)
    if location != nil || defaults.object(forKey: Self.defaultsKey) != nil {
      isLoading = true
      enqueue(.restore)
    }
  }

  /// Capture the tail at the time of a support export. A later report need
  /// not delay a share already requested by the person using the app.
  func waitForPendingChanges() async {
    await pending?.value
  }

  func reloadIfUnavailable() {
    guard archive.recovery != nil else { return }
    enqueue(.retry)
  }

  func record(_ entry: NativeDiagnosticEntry) async {
    await enqueue(.record(entry)).value
  }

  func clear() {
    pendingClears += 1
    enqueue(.clear)
  }

  /// MetricKit can deliver a report while the file is still loading.
  /// Serialize changes before suspending, including clear and recovery.
  @discardableResult
  private func enqueue(_ change: NativeDiagnosticsArchive.Change) -> Task<Void, Never> {
    let previous = pending
    let task = Task { [self] in
      await previous?.value
      let legacy: Data?
      switch change {
      case .restore, .retry:
        // An unexpected preferences type must trigger recovery, not look like an empty store.
        legacy = defaults.object(forKey: Self.defaultsKey).map { $0 as? Data ?? Data() }
      case .record, .clear: legacy = nil
      }
      let (updated, preferences) = await archive.applying(change, legacy: legacy)
      switch preferences {
      case .none: break
      case .removeLegacy: defaults.removeObject(forKey: Self.defaultsKey)
      case .store(let data): defaults.set(data, forKey: Self.defaultsKey)
      }
      archive = updated
      if case .clear = change { pendingClears -= 1 }
      isLoading = false
    }
    pending = task
    return task
  }

#if DEBUG
  func applyScreenshotEntries(_ entries: [NativeDiagnosticEntry]) {
    archive.applyScreenshotEntries(entries)
  }
#endif
}
