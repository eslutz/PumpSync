import Foundation

enum DiagnosticPresentation {
  static func title(for entry: DiagnosticEntry) -> String {
    guard let attempt = entry.syncAttempt else { return DiagnosticsRedactor.redacted(entry.title) }
    let trigger: String = switch attempt.trigger {
    case .manual: "Manual"
    case .appOpen: "App-open"
    case .background: "Background"
    }
    let outcome: String = switch attempt.outcome {
    case .completed: "completed"
    case .failed: "failed"
    case .blocked: "needs attention"
    case .deferred: "deferred"
    case .skipped: "already up to date"
    case .canceled: "canceled"
    case .contextReplaced: "stopped after settings changed"
    case .interrupted: "interrupted"
    case nil: attempt.stage.rawValue
    }
    return "\(trigger) sync \(outcome)"
  }

  static func summary(for entry: DiagnosticEntry) -> String? {
    guard let attempt = entry.syncAttempt else {
      if let preview = importPreview(for: entry) {
        if preview.status == .ready, let count = preview.recordCount {
          return count == 1
            ? String(localized: "Preview ready · 1 record available")
            : String(localized: "Preview ready · \(count, format: .number) records available")
        }
        return switch preview.status {
        case .idle: String(localized: "Preview is not loaded.")
        case .loading: String(localized: "Loading source records for inspection.")
        case .ready: String(localized: "Source records are ready to inspect.")
        case .failed: String(localized: "The preview could not be loaded.")
        }
      }
      guard let message = entry.message else { return nil }
      if message.range(of: #"\b[A-Za-z][A-Za-z0-9_]*="#, options: .regularExpression) != nil {
        return nil
      }
      return DiagnosticsRedactor.redacted(message)
    }
    guard let returned = attempt.returnedCount else { return reason(for: attempt) ?? "Counts not recorded for this stage." }
    return counts(returned: returned, imported: attempt.importedCount, skipped: attempt.permissionSkippedCount)
  }

  static func counts(returned: Int?, imported: Int?, skipped: Int?) -> String {
    let received = returned.map {
      $0 == 1 ? String(localized: "1 record received") : String(localized: "\($0, format: .number) records received")
    } ?? String(localized: "Received count unavailable")
    let saved = imported.map {
      $0 == 1 ? String(localized: "1 sample saved") : String(localized: "\($0, format: .number) samples saved")
    } ?? String(localized: "Saved count unavailable")
    var parts = [received, saved]
    if let skipped, skipped > 0 { parts.append(String(localized: "\(skipped, format: .number) awaiting Apple Health access")) }
    return parts.joined(separator: " · ")
  }

  static func reason(for attempt: SyncAttempt) -> String? {
    switch attempt.reason {
    case .completed, .none: return nil
    case .fresh: return String(localized: "A recent sync succeeded. No download was needed.")
    case .credentials: return String(localized: "Save and validate your Tandem account in Settings.")
    case .healthPermission: return String(localized: "Allow PumpSync to write to Apple Health, then sync again.")
    case .unverifiedSource: return String(localized: "The source could not be verified. No new samples were submitted.")
    case .rateLimited: return String(localized: "Tandem asked PumpSync to wait before trying again.")
    case .executionLeaseExpired: return String(localized: "iOS ended the available background time. Open PumpSync to try again.")
    case .awaitingSetup: return String(localized: "Finish setup and tap Start first import on the Sync tab.")
    case .canceled: return String(localized: "The sync was canceled.")
    case .contextReplaced: return String(localized: "The account or connection changed during this sync.")
    case .requestFailed: return String(localized: "The request failed. Open Log details for the retained record.")
    case .processInterrupted: return String(localized: "The app stopped before it recorded an outcome. The actual end time is unknown.")
    }
  }

  static func importPreview(for entry: DiagnosticEntry) -> ImportPreviewDiagnostic? {
    guard entry.source == .sync, entry.title == "Import preview", entry.syncAttempt == nil else { return nil }
    if let preview = entry.importPreview {
      return ImportPreviewDiagnostic(status: preview.status, source: preview.source, recordCount: preview.recordCount)
    }
    // Recognize only the exact legacy formats emitted by ImportPreviewController.
    // Unknown keys or values remain available in the sanitized log disclosure.
    switch entry.message {
    case "purpose=real state=idle": return ImportPreviewDiagnostic(status: .idle)
    case "purpose=real state=loading": return ImportPreviewDiagnostic(status: .loading)
    case "purpose=real state=failed reason=previewUnavailable": return ImportPreviewDiagnostic(status: .failed)
    default: break
    }
    guard let parts = entry.message?.components(separatedBy: " "), parts.count == 4,
          parts[0] == "purpose=real", parts[1] == "state=ready",
          parts[2].hasPrefix("source="), parts[3].hasPrefix("count="),
          let source = DataSourceMode(rawValue: String(parts[2].dropFirst("source=".count))),
          let count = Int(parts[3].dropFirst("count=".count)), count >= 0,
          parts[3] == "count=\(count)" else { return nil }
    return ImportPreviewDiagnostic(status: .ready, source: source, recordCount: count)
  }

  static func previewStatus(_ status: ImportPreviewDiagnostic.Status) -> String {
    switch status {
    case .idle: String(localized: "Not loaded")
    case .loading: String(localized: "Loading")
    case .ready: String(localized: "Ready")
    case .failed: String(localized: "Could not load")
    }
  }

  static func previewSource(_ source: DataSourceMode) -> String {
    switch source {
    case .tandemSource: String(localized: "Tandem")
    case .syntheticDemo: String(localized: "Demo data")
    case .unknown: String(localized: "Unknown")
    }
  }

  static func exactTime(_ date: Date) -> String {
    date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
  }

  /// Rebuild the existing support format from the same fields the detail screen shows.
  /// A text-only event from an older installation still exports its redacted message.
  private static func exportDetails(for entry: DiagnosticEntry) -> String {
    if let attempt = entry.syncAttempt { return SyncAttemptStore.description(attempt) }
    guard let preview = entry.importPreview else { return entry.message ?? "" }
    var details = "purpose=real state=\(preview.status.rawValue)"
    if let source = preview.source { details += " source=\(source.rawValue)" }
    if let count = preview.recordCount { details += " count=\(count)" }
    if preview.status == .failed { details += " reason=previewUnavailable" }
    return details
  }

  static func export(_ entry: DiagnosticEntry) -> String {
    DiagnosticsRedactor.redacted([
      exactTime(entry.timestamp), entry.source.rawValue, entry.severity.rawValue,
      title(for: entry),
      exportDetails(for: entry)
    ].filter { !$0.isEmpty }.joined(separator: " | "))
  }

  static func export(_ entry: NativeDiagnosticEntry) -> String {
    DiagnosticsRedactor.redacted([
      exactTime(entry.timestamp), entry.kind.rawValue, entry.title,
      "App \(entry.appVersion) (\(entry.buildNumber))", entry.summary,
      entry.report?.exportJSON ?? "Only the summary of this earlier report is available."
    ].joined(separator: "\n"))
  }
}

struct SyncHistoryPresentation {
  let lastAttempt: Date?
  let lastSuccess: Date?
  let returned: Int?
  let imported: Int?
  let permissionSkipped: Int?
  let resetDescription: String?

  init(metadata: SyncMetadata, attempts: [SyncAttempt]) {
    lastAttempt = attempts.first { $0.historyScopeID == metadata.historyScopeID }?.startedAt ?? metadata.lastAttemptAt
    lastSuccess = metadata.lastSuccessfulSyncAt
    returned = lastSuccess == nil ? nil : metadata.lastSampleCount
    imported = lastSuccess == nil ? nil : metadata.lastImportedCount
    permissionSkipped = metadata.lastPermissionSkippedCount
    resetDescription = metadata.cursorResetReason.map {
      switch $0 {
      case .legacyUnbound: "Earlier history could not be matched to this Tandem account."
      case .accountChanged: "History restarted when the Tandem account changed."
      case .credentialsDeleted: "History restarted when saved credentials were removed."
      }
    }
  }
}
