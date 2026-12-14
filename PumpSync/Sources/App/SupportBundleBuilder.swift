import CoreTransferable
import UniformTypeIdentifiers
import Foundation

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
    DataRepresentation(exportedContentType: .utf8PlainText) { try await $0.data() }
  }

  @concurrent
  func data() async throws -> Data {
    try Task.checkCancellation()
    await services.nativeDiagnosticsStore.waitForPendingChanges()
    let context = await SupportBundleBuilder.snapshot(services: services)
    guard context.syncMetadata?.historyScopeID == scope else { throw CancellationError() }
    let data = Data(SupportBundleBuilder.build(context: context).utf8)
    try await validate(context)
    return data
  }

  /// Preparing reports can outlive both a sign-out and a clear request.
  @MainActor
  private func validate(_ context: SupportBundleContext) async throws {
    await services.nativeDiagnosticsStore.waitForPendingChanges()
    try Task.checkCancellation()
    let events = Set(services.visibleDiagnosticEvents.lazy.map(\.id))
    let reports = Set(services.nativeDiagnosticsStore.visibleEntries.lazy.map(\.id))
    guard services.diagnosticMetadata?.historyScopeID == scope,
          context.appDiagnostics.allSatisfy({ events.contains($0.id) }),
          context.nativeDiagnostics.allSatisfy({ reports.contains($0.id) }) else { throw CancellationError() }
  }
}

/// Keep the share menu cheap to render. Rebuilding and redacting up to 50
/// MetricKit reports belongs in the requested transfer, never a view update.
enum DiagnosticLogSnapshot: Sendable {
  case events([DiagnosticEntry])
  case performance([NativeDiagnosticEntry])

  var ids: [UUID] {
    switch self {
    case .events(let entries): entries.map(\.id)
    case .performance(let entries): entries.map(\.id)
    }
  }

  /// Clipboard and detail views only accept content prepared by the
  /// same per-entry filters as the share sheet. Never pass raw log text.
  struct PreparedText: Sendable {
    let ids: [UUID]
    let value: String

    fileprivate init(ids: [UUID], lines: [String]) {
      self.ids = ids
      value = lines.joined(separator: "\n\n")
    }
  }

  @concurrent
  func text() async throws -> PreparedText {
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
    return PreparedText(ids: ids, lines: lines)
  }
}

/// A ShareLink may request bytes long after the originating view disappeared.
/// Release only entries that are still visible. New arrivals can stay out of
/// the requested snapshot without invalidating the original selection.
struct DiagnosticsLogExport: Transferable {
  let snapshot: DiagnosticLogSnapshot
  let services: AppServices

  @MainActor
  var isAvailable: Bool {
    let retained: Set<UUID>
    switch snapshot {
    case .events(let entries):
      let metadata = services.diagnosticMetadata
      guard entries.allSatisfy({ $0.isVisible(in: metadata) }) else { return false }
      retained = Set(services.diagnosticsLogStore.entries.lazy.map(\.id))
    case .performance:
      retained = Set(services.nativeDiagnosticsStore.visibleEntries.lazy.map(\.id))
    }
    let ids = snapshot.ids
    return !ids.isEmpty && ids.allSatisfy(retained.contains)
  }

  @concurrent
  func data() async throws -> Data {
    try Task.checkCancellation()
    let data = try await Data(snapshot.text().value.utf8)
    if case .performance = snapshot { await services.nativeDiagnosticsStore.waitForPendingChanges() }
    guard await isAvailable else { throw CancellationError() }
    try Task.checkCancellation()
    return data
  }

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .utf8PlainText) { try await $0.data() }
  }
}

enum SupportBundleBuilder {
  static func build(context: SupportBundleContext, generatedAt: Date = Date()) -> String {
    let events = context.appDiagnostics.filter { $0.isVisible(in: context.syncMetadata) }
    let lines = [
      "# PumpSync support bundle",
      "",
      "Generated: \(format(generatedAt))",
      "App version: \(context.bundleInfo.versionAndBuild)",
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
      bundleInfo: .current,
      systemVersion: AppSystemServices.systemVersion,
      deviceModel: AppSystemServices.deviceModel,
      syncMetadata: services.diagnosticMetadata,
      appDiagnostics: Array(services.visibleDiagnosticEvents.prefix(50)),
      nativeDiagnostics: Array(services.nativeDiagnosticsStore.visibleEntries.prefix(50)),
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
