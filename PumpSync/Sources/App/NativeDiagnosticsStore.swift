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
  private static let maxEntries = 50

  private let defaults: UserDefaults
  private let directory: URL?
  private enum PendingRecovery { case restore, save }
  private var recovery: PendingRecovery?
  private(set) var entries: [NativeDiagnosticEntry] = []

  var storageMessage: String? {
    switch recovery {
    case .restore: String(localized: "Performance diagnostics are temporarily unavailable. Existing reports have been preserved.")
    case .save: String(localized: "Performance diagnostics could not be saved. Existing reports have been preserved.")
    case nil: nil
    }
  }

  init(defaults: UserDefaults = .standard, directory: URL? = nil) {
    self.defaults = defaults
    self.directory = directory ?? (defaults === UserDefaults.standard
      ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("NativeDiagnostics", isDirectory: true) : nil)
    restore()
  }

  /// New installs need no file until the first report arrives. For an existing
  /// file, repair legacy fields or protection without rewriting every launch.
  private func restore() {
    do {
      if let directory {
        let file = directory.appendingPathComponent("reports.json")
        if FileManager.default.fileExists(atPath: file.path) {
          let loaded = try JSONDecoder().decode([NativeDiagnosticEntry].self, from: Data(contentsOf: file))
          entries = loaded.prefix(Self.maxEntries).map(Self.sanitized)
          let protectionIsCurrent = try Self.hasExpectedProtection(file)
          let excluded = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
          if entries != loaded || !protectionIsCurrent || excluded != true {
            save()
          } else if defaults.object(forKey: Self.defaultsKey) != nil {
            defaults.removeObject(forKey: Self.defaultsKey)
          }
          return
        }
      }
      guard let legacy = defaults.object(forKey: Self.defaultsKey) else { return }
      guard let data = legacy as? Data else { throw CocoaError(.fileReadCorruptFile) }
      let loaded = try JSONDecoder().decode([NativeDiagnosticEntry].self, from: data)
      entries = loaded.prefix(Self.maxEntries).map(Self.sanitized)
      if directory != nil || entries != loaded { save() }
    } catch {
      recovery = .restore
    }
  }

  private static func hasExpectedProtection(_ file: URL) throws -> Bool {
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
#if targetEnvironment(simulator)
    // Simulator can omit data protection metadata even for a protected write.
    // Rewriting the file on every launch cannot add that device-only attribute.
    if attributes[.protectionKey] == nil { return true }
#endif
    return attributes[.protectionKey] as? FileProtectionType == .completeUntilFirstUserAuthentication
  }

  private static func sanitized(_ entry: NativeDiagnosticEntry) -> NativeDiagnosticEntry {
    let report = entry.report.flatMap { report in
      (try? JSONSerialization.jsonObject(with: Data(report.json.utf8))).map { NativeDiagnosticReport.make(from: $0) }
    }
    return NativeDiagnosticEntry(id: entry.id, timestamp: entry.timestamp, kind: entry.kind,
      title: entry.title, summary: entry.summary, appVersion: entry.appVersion, buildNumber: entry.buildNumber, report: report)
  }

  func reloadIfUnavailable() {
    guard let pending = recovery else { return }
    recovery = nil
    switch pending {
    case .restore: restore()
    case .save: save()
    }
  }

  func record(_ entry: NativeDiagnosticEntry) {
    guard recovery == nil else { return }
    let entry = Self.sanitized(entry)
    guard entry.shouldShowInPerformanceLog else { return }
    entries.insert(entry, at: 0)
    if entries.count > Self.maxEntries {
      entries.removeLast(entries.count - Self.maxEntries)
    }
    save()
  }

  func clear() {
    guard recovery == nil else { return }
    let previous = entries
    entries.removeAll()
    if !save() { entries = previous }
  }

  @discardableResult
  private func save() -> Bool {
    guard recovery == nil else { return false }
    do {
      let data = try JSONEncoder().encode(entries)
      if var directory {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try data.write(to: directory.appendingPathComponent("reports.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        defaults.removeObject(forKey: Self.defaultsKey)
      } else {
        defaults.set(data, forKey: Self.defaultsKey)
      }
      return true
    } catch {
      recovery = .save
      return false
    }
  }
}

#if DEBUG
extension NativeDiagnosticsStore {
  func applyScreenshotEntries(_ entries: [NativeDiagnosticEntry]) {
    self.entries = entries
  }
}
#endif
