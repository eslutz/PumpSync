import CoreTransferable
import UniformTypeIdentifiers
import Foundation

struct AppBundleInfo {
  let version: String
  let build: String

  init(version: String, build: String) {
    self.version = version
    self.build = build
  }

  init(bundle: Bundle = .main) {
    version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
    build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown"
  }
}

struct SupportBundleContext {
  let bundleInfo: AppBundleInfo
  let systemVersion: String
  let deviceModel: String
  let syncMetadata: SyncMetadata?
  let appDiagnostics: [DiagnosticEntry]
  let nativeDiagnostics: [NativeDiagnosticEntry]
  var syncAttempts: [SyncAttempt] = []
  var activeSyncAttempt: SyncAttempt? = nil
}

struct SupportBundleExport: Transferable {
  private let services: AppServices
  private let scope: UUID?

  @MainActor
  init(services: AppServices) {
    self.services = services
    scope = services.diagnosticMetadata?.historyScopeID
  }

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .utf8PlainText) { item in
      await item.services.nativeDiagnosticsStore.waitForPendingChanges()
      try Task.checkCancellation()
      let context = await SupportBundleBuilder.snapshot(services: item.services)
      // A share sheet may load the file after the selected account changed.
      guard context.syncMetadata?.historyScopeID == item.scope else { throw CancellationError() }
      return Data(SupportBundleBuilder.build(context: context).utf8)
    }
  }
}

/// Keep the share menu cheap to render. Rebuilding and redacting up to 50
/// MetricKit reports belongs in the requested transfer, never a view update.
enum DiagnosticsLogExport: Transferable {
  case events([DiagnosticEntry])
  case performance([NativeDiagnosticEntry])

  var ids: [UUID] {
    switch self {
    case .events(let entries): entries.map(\.id)
    case .performance(let entries): entries.map(\.id)
    }
  }

  @concurrent
  func text() async throws -> String {
    let lines: [String]
    switch self {
    case .events(let entries):
      lines = try entries.map { entry in
        try Task.checkCancellation()
        return DiagnosticPresentation.export(entry)
      }
    case .performance(let entries):
      lines = try entries.map { entry in
        try Task.checkCancellation()
        return DiagnosticPresentation.export(entry)
      }
    }
    return lines.joined(separator: "\n\n")
  }

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .utf8PlainText) { log in
      let text = try await log.text()
      return Data(text.utf8)
    }
  }
}

enum SupportBundleBuilder {
  static func build(context: SupportBundleContext, generatedAt: Date = Date()) -> String {
    let events = context.appDiagnostics.filter { $0.isVisible(in: context.syncMetadata) }
    let lines = [
      "# PumpSync support bundle",
      "",
      "Generated: \(format(generatedAt))",
      "App version: \(context.bundleInfo.version) (\(context.bundleInfo.build))",
      "iOS version: \(context.systemVersion)",
      "Device model: \(context.deviceModel)",
      "Source: Tandem Source (direct)",
      "",
      syncLines(context),
      "",
      "## App event log",
      diagnosticLines(events),
      "",
      "## iOS performance diagnostics",
      nativeDiagnosticLines(context.nativeDiagnostics)
    ]

    return redacted(lines.joined(separator: "\n"))
  }

  @MainActor
  static func snapshot(services: AppServices) -> SupportBundleContext {
    SupportBundleContext(
      bundleInfo: AppBundleInfo(),
      systemVersion: AppSystemServices.systemVersion,
      deviceModel: AppSystemServices.deviceModel,
      syncMetadata: services.diagnosticMetadata,
      appDiagnostics: services.diagnosticsLogStore.entries,
      nativeDiagnostics: Array(services.nativeDiagnosticsStore.entries.prefix(50)),
      syncAttempts: services.syncCoordinator.attemptStore.history,
      activeSyncAttempt: services.syncCoordinator.attemptStore.active
    )
  }

  private static func syncLines(_ context: SupportBundleContext) -> String {
    guard let metadata = context.syncMetadata else {
      return "## Sync\nAccount history unavailable."
    }
    let recent = context.syncAttempts.filter { $0.isVisible(in: metadata) }
    let active = context.activeSyncAttempt.map { [$0] }?.filter { $0.isVisible(in: metadata) } ?? []
    let attempts = active + recent
    let history = SyncHistoryPresentation(metadata: metadata, attempts: attempts)
    let error = metadata.lastErrorMessage ?? lastAttemptError(recent.first, since: history.lastSuccess)
    let summary = [
      "## Sync — current pump account",
      "Last attempt: \(format(history.lastAttempt))",
      "Last success: \(format(history.lastSuccess))",
      "Last returned count: \(history.returned.map(String.init) ?? "Not recorded")",
      "Last imported count: \(history.imported.map(String.init) ?? "Not recorded")",
      "Last error: \(error)",
      "Initial import range: \(metadata.initialImportRange.rawValue)",
      "Counts describe the last successful sync for this account.",
      "Permission-skipped records: \(history.permissionSkipped.map(String.init) ?? "Not recorded")",
      history.resetDescription ?? "",
      "",
      "## Owned sync attempts"
    ]
    let details = (active + recent.prefix(20)).map { "- " + SyncAttemptStore.description($0) }
    return (summary + (details.isEmpty ? ["No owned sync attempts recorded."] : details)).joined(separator: "\n")
  }

  private static func lastAttemptError(_ attempt: SyncAttempt?, since success: Date?) -> String {
    guard let attempt, attempt.startedAt > (success ?? .distantPast) else { return "None" }
    switch attempt.outcome {
    case .failed, .blocked, .interrupted: return "See owned attempt history"
    default: return "None"
    }
  }

  private static func diagnosticLines(_ entries: [DiagnosticEntry]) -> String {
    guard !entries.isEmpty else {
      return "No app diagnostics recorded."
    }

    return entries.prefix(50).map(DiagnosticPresentation.export).joined(separator: "\n\n")
  }

  private static func nativeDiagnosticLines(_ entries: [NativeDiagnosticEntry]) -> String {
    guard !entries.isEmpty else { return "No native diagnostics recorded." }
    return entries.prefix(50).map(DiagnosticPresentation.export).joined(separator: "\n\n")
  }

  private static func redacted(_ value: String) -> String {
    DiagnosticsLogStore.redacted(value)
  }

  private static func format(_ date: Date?) -> String {
    guard let date else {
      return "Never"
    }

    return date.ISO8601Format()
  }
}
