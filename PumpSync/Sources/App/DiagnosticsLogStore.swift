import Foundation
import Observation

enum DiagnosticSource: String, Codable {
  case auth = "Sign in"
  case sync = "Sync"
  case credential = "Pump Credentials"
  case health = "Apple Health"

  var title: String { self == .credential ? String(localized: "Pump credentials") : rawValue }
}

enum DiagnosticSeverity: String, Codable {
  case info = "Info"
  case warning = "Warning"
  case error = "Error"
}

enum DiagnosticsRedactor {
  // Apply the same rules to newly recorded messages, legacy entries and
  // exports. Compile once instead of compiling every pattern for every field.
  private static let rules: [(NSRegularExpression, String)]? = {
    let secret = #"\b(password|passwd|username|access[_-]?token|refresh[_-]?token|id[_-]?token|authorization|signedTransactionInfo|attestationObject|assertion|challengeToken|client[_-]?secret|code_verifier|pumper[_-]?id|assignment[_-]?id)"#
    let patterns: [(String, String)] = [
      (#"\b(?:set-cookie|cookie)["']?\s*[:=][^\r\n]*"#, "Cookie: [redacted-secret]"),
      (#"https?://[^\s"'<>]+"#, "[redacted URL]"),
      (#"\b(authorization)["']?\s*[:=]\s*(?:Bearer|Basic)\s+[^\s,;]+"#, "$1=[redacted-secret]"),
      (secret + #"["']?\s*[:=]\s*"(?:\\.|[^"\\])*""#, "$1=[redacted-secret]"),
      (secret + #"["']?\s*[:=]\s*'(?:\\.|[^'\\])*'"#, "$1=[redacted-secret]"),
      (secret + #"\s*["']?\s*[:=]\s*["']?\S+"#, "$1=[redacted-secret]"),
      (#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, "[redacted email]"),
      (#"Bearer\s+[A-Za-z0-9._~+/=-]+"#, "Bearer [redacted token]"),
      (#"\beyJ[A-Za-z0-9._\-]{20,}\b"#, "[redacted token]"),
      (#"\bps(?:rt|c)1\.[A-Za-z0-9_\-\.]{20,}\b"#, "[redacted renewable credential]"),
      (#"\b[A-Za-z0-9_\-]{32,}\.[A-Za-z0-9_\-]{16,}\.[A-Za-z0-9_\-]{16,}\b"#, "[redacted token]")
    ]
    return try? patterns.map { (try NSRegularExpression(pattern: $0.0, options: .caseInsensitive), $0.1) }
  }()

  static func redacted(_ message: String) -> String {
    guard let rules else { return "[redacted]" }
    var result = message
    for (pattern, replacement) in rules {
      result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                withTemplate: replacement)
    }
    return result
  }
}

/// Only for independent, local diagnostic rows. Discard an unreadable row
/// as a unit so no detail can survive without its original ownership fields.
struct StoredDiagnostic<Record: Decodable>: Decodable {
  let value: Record?

  init(from decoder: Decoder) {
    value = try? Record(from: decoder)
  }
}

struct DiagnosticEntry: Identifiable, Equatable, Codable {
  let id: UUID
  let timestamp: Date
  let source: DiagnosticSource
  let severity: DiagnosticSeverity
  let title: String
  let message: String?
  let historyScopeID: UUID?
  var syncAttempt: SyncAttempt? = nil
  var importPreview: ImportPreviewDiagnostic? = nil

  init(
    id: UUID = UUID(),
    timestamp: Date = Date(),
    source: DiagnosticSource,
    severity: DiagnosticSeverity,
    title: String,
    message: String?,
    historyScopeID: UUID? = nil,
    syncAttempt: SyncAttempt? = nil,
    importPreview: ImportPreviewDiagnostic? = nil
  ) {
    // A late completion belongs to the attempt that started it. The
    // currently connected account may have changed in the meantime.
    self.historyScopeID = syncAttempt?.historyScopeID ?? historyScopeID
    self.syncAttempt = syncAttempt
    self.importPreview = importPreview
    self.id = id
    self.timestamp = timestamp
    self.source = source
    self.severity = severity
    self.title = DiagnosticsRedactor.redacted(title)
    // Structured operations already supply the UI and export fields. Discard
    // older copies of the same information stored as free text on each stage.
    self.message = syncAttempt == nil ? message.map(DiagnosticsRedactor.redacted) : nil
  }

  private enum CodingKeys: String, CodingKey {
    case id, timestamp, source, severity, title, message, historyScopeID, syncAttempt, importPreview
  }

  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      id: try values.decode(UUID.self, forKey: .id),
      timestamp: try values.decode(Date.self, forKey: .timestamp),
      source: try values.decode(DiagnosticSource.self, forKey: .source),
      severity: try values.decode(DiagnosticSeverity.self, forKey: .severity),
      title: try values.decode(String.self, forKey: .title),
      message: try values.decodeIfPresent(String.self, forKey: .message),
      historyScopeID: try values.decodeIfPresent(UUID.self, forKey: .historyScopeID),
      syncAttempt: try values.decodeIfPresent(SyncAttempt.self, forKey: .syncAttempt),
      // Older or future optional metadata must not discard the retained log.
      importPreview: try? values.decodeIfPresent(ImportPreviewDiagnostic.self, forKey: .importPreview)
    )
  }
}

extension SyncAttempt {
  /// Keep a legacy failure from before sign-in useful without treating old
  /// unscoped sync counts as evidence for a newly connected account.
  func isVisible(in metadata: SyncMetadata?) -> Bool {
    guard let metadata else { return false }
    if let historyScopeID { return historyScopeID == metadata.historyScopeID }
    return metadata.owner == nil && outcome == .blocked && reason == .credentials
      && returnedCount == nil && importedCount == nil && permissionSkippedCount == nil
      && retrievedWindow == nil && duplicateCount == nil
  }
}

extension DiagnosticEntry {
  /// Used by the list, detail, clipboard, share sheet and support bundle.
  func isVisible(in metadata: SyncMetadata?) -> Bool {
    if let syncAttempt { return syncAttempt.isVisible(in: metadata) }
    if let historyScopeID { return historyScopeID == metadata?.historyScopeID }
    // Device events have no pump counts. Unscoped sync and preview events
    // are retained for compatibility, but cannot be attributed safely.
    return source != .sync && importPreview == nil
  }
}

/// Only the state, known source and record count are retained, never pump records.
struct ImportPreviewDiagnostic: Codable, Equatable {
  enum Status: String, Codable { case idle, loading, ready, failed }
  let status: Status
  let source: DataSourceMode?
  let recordCount: Int?

  init(status: Status, source: DataSourceMode? = nil, recordCount: Int? = nil) {
    self.status = status
    self.source = status == .ready ? source : nil
    self.recordCount = status == .ready ? recordCount.flatMap { $0 >= 0 ? $0 : nil } : nil
  }

  private enum CodingKeys: String, CodingKey { case status, source, recordCount }

  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    self.init(status: try values.decode(Status.self, forKey: .status),
      source: try values.decodeIfPresent(DataSourceMode.self, forKey: .source),
      recordCount: try values.decodeIfPresent(Int.self, forKey: .recordCount))
  }
}

@MainActor
@Observable
final class DiagnosticsLogStore {
  private static let maxEntries = 200
  private static let defaultsKey = "diagnostics-log"

  private let defaults: UserDefaults
  private let currentScope: @MainActor () -> UUID?
  private(set) var entries: [DiagnosticEntry]

  init(defaults: UserDefaults = .standard, currentScope: @escaping @MainActor () -> UUID? = { nil }) {
    self.currentScope = currentScope
    self.defaults = defaults
    self.entries = Self.load(defaults: defaults)
  }

  func record(
    source: DiagnosticSource,
    severity: DiagnosticSeverity = .info,
    title: String,
    message: String? = nil,
    syncAttempt: SyncAttempt? = nil,
    importPreview: ImportPreviewDiagnostic? = nil
  ) {
    // DiagnosticEntry sanitizes both the title and the message at construction.
    let entry = DiagnosticEntry(
      source: source,
      severity: severity,
      title: title,
      message: message,
      historyScopeID: source == .sync && syncAttempt == nil ? currentScope() : nil,
      syncAttempt: syncAttempt,
      importPreview: importPreview
    )
    entries.insert(entry, at: 0)

    if entries.count > Self.maxEntries {
      entries.removeLast(entries.count - Self.maxEntries)
    }

    save()
  }

  func record(error: Error, source: DiagnosticSource, title: String) {
    // Framework descriptions may contain URLs, patient identifiers or HealthKit
    // sample descriptions. Record only the operation title and numeric code.
    let message: String
    if let error = error as? KeychainStoreError {
      message = error.localizedDescription
    } else {
      message = "System error \((error as NSError).code)."
    }
    record(source: source, severity: .error, title: title, message: message)
  }

  func clear() {
    entries.removeAll()
    defaults.removeObject(forKey: Self.defaultsKey)
  }

  nonisolated static func redacted(_ message: String) -> String {
    DiagnosticsRedactor.redacted(message)
  }

  private static func encoded(_ entries: [DiagnosticEntry]) -> Data? {
    let encoder = JSONEncoder()
    // Stable key order avoids rewriting a sanitized log on every launch.
    encoder.outputFormatting = .sortedKeys
    return try? encoder.encode(entries)
  }

  private func save() {
    if let data = Self.encoded(entries) {
      defaults.set(data, forKey: Self.defaultsKey)
    }
  }

  private static func load(defaults: UserDefaults) -> [DiagnosticEntry] {
    guard
      let data = defaults.data(forKey: defaultsKey),
      let rows = try? JSONDecoder().decode([StoredDiagnostic<DiagnosticEntry>].self, from: data)
    else {
      return []
    }

    // A malformed neighbor must not bypass redaction of the retained rows.
    let sanitized = Array(rows.lazy.compactMap(\.value).prefix(maxEntries))
    if let cleaned = encoded(sanitized), cleaned != data {
      defaults.set(cleaned, forKey: defaultsKey)
    }
    return sanitized
  }
}
