import Foundation
import Observation

struct TandemSyncOwner: Codable, Equatable {
  let accountId: UUID
  // Older installs scoped their cursor to a service URL. New records omit this field.
  let backendIdentity: String?
  init(accountId: UUID, backendIdentity: String? = nil) {
    self.accountId = accountId
    self.backendIdentity = backendIdentity
  }

  fileprivate var permitsDirectMigration: Bool {
    switch backendIdentity {
    case "https://api.pumpsync.ericslutz.dev/api",
         "https://ca-pumpsync-nonprod-api.gentlesea-b1e8a783.eastus2.azurecontainerapps.io/api":
      return true
    default: return false
    }
  }
}

enum SyncCursorResetReason: String, Codable {
  case legacyUnbound, accountChanged, backendChanged, credentialsDeleted
}

struct SyncMetadata: Codable, Equatable {
  var lastAttemptAt: Date?
  /// The actual wall-clock time the last sync completed successfully — used
  /// for staleness checks and "last synced" UI display. Deliberately
  /// separate from `syncWatermark`: that field is intentionally set earlier
  /// than "now" (see its doc comment), and reusing it here made every sync
  /// look ~24h stale the instant it finished, triggering an immediate
  /// re-sync on every subsequent cold launch.
  var lastSuccessfulSyncAt: Date?
  var lastSampleCount: Int
  var lastImportedCount: Int
  var lastErrorMessage: String?
  var lastRecovery: SyncRecovery?
  var lastRetryAfter: Date?
  var lastGapBefore: Date?
  var lastFailureKind: SyncFailureKind?

  var latestFailure: SyncFailure? {
    lastErrorMessage.map { SyncFailure(message: $0, recovery: lastRecovery ?? .retry, retryAfter: lastRetryAfter,
                                       kind: lastFailureKind ?? .other) }
  }

  var initialImportRange: InitialImportRange
  /// The point up to which data is known to be imported, used as the next
  /// sync's `minDate`. Set from the effective sync window end minus
  /// a safety overlap (see `SyncCoordinator.watermarkOverlap`), not from
  /// `lastSuccessfulSyncAt` — the two serve different purposes and must not
  /// share a value.
  var syncWatermark: Date?
  var owner: TandemSyncOwner?
  var cursorResetReason: SyncCursorResetReason?
  var historyScopeID: UUID = UUID()
  var lastPermissionSkippedCount: Int? = nil
  /// Whether any sync in this history scope has saved a record to Apple Health.
  /// Kept here because the attempt history behind the Sync screen expires after
  /// `SyncAttemptStore.retentionDays`.
  var hasSavedRecords = false

  private enum CodingKeys: String, CodingKey {
    case lastAttemptAt
    case lastSuccessfulSyncAt
    case lastSampleCount
    case lastImportedCount
    case lastRecovery, lastRetryAfter, lastGapBefore, lastFailureKind
    case lastErrorMessage
    case initialImportRange
    case syncWatermark
    case owner
    case cursorResetReason, historyScopeID, lastPermissionSkippedCount, hasSavedRecords
  }

  init(
    lastAttemptAt: Date?,
    lastSuccessfulSyncAt: Date?,
    lastSampleCount: Int,
    lastImportedCount: Int,
    lastErrorMessage: String?,
    initialImportRange: InitialImportRange = .default,
    syncWatermark: Date? = nil,
    owner: TandemSyncOwner? = nil,
    cursorResetReason: SyncCursorResetReason? = nil
  ) {
    self.lastAttemptAt = lastAttemptAt
    self.lastSuccessfulSyncAt = lastSuccessfulSyncAt
    self.lastSampleCount = lastSampleCount
    self.lastImportedCount = lastImportedCount
    self.lastErrorMessage = lastErrorMessage
    self.initialImportRange = initialImportRange
    self.syncWatermark = syncWatermark ?? lastSuccessfulSyncAt
    self.owner = owner
    self.cursorResetReason = cursorResetReason
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    lastAttemptAt = try container.decodeIfPresent(Date.self, forKey: .lastAttemptAt)
    lastSuccessfulSyncAt = try container.decodeIfPresent(Date.self, forKey: .lastSuccessfulSyncAt)
    lastSampleCount = try container.decode(Int.self, forKey: .lastSampleCount)
    lastImportedCount = try container.decode(Int.self, forKey: .lastImportedCount)
    lastRecovery = try container.decodeIfPresent(SyncRecovery.self, forKey: .lastRecovery)
    lastRetryAfter = try container.decodeIfPresent(Date.self, forKey: .lastRetryAfter)
    lastGapBefore = try container.decodeIfPresent(Date.self, forKey: .lastGapBefore)
    lastFailureKind = try? container.decodeIfPresent(SyncFailureKind.self, forKey: .lastFailureKind)
    lastErrorMessage = try container.decodeIfPresent(String.self, forKey: .lastErrorMessage)
    initialImportRange = try container.decodeIfPresent(InitialImportRange.self, forKey: .initialImportRange) ?? .default
    syncWatermark = try container.decodeIfPresent(Date.self, forKey: .syncWatermark) ?? lastSuccessfulSyncAt
    owner = try container.decodeIfPresent(TandemSyncOwner.self, forKey: .owner)
    cursorResetReason = try container.decodeIfPresent(SyncCursorResetReason.self, forKey: .cursorResetReason)
    historyScopeID = try container.decodeIfPresent(UUID.self, forKey: .historyScopeID) ?? UUID()
    lastPermissionSkippedCount = try container.decodeIfPresent(Int.self, forKey: .lastPermissionSkippedCount)
    // Earlier versions didn't record this. An install that has finished a sync is
    // treated as having saved records, so it keeps showing its history.
    hasSavedRecords = try container.decodeIfPresent(Bool.self, forKey: .hasSavedRecords) ?? (lastSuccessfulSyncAt != nil)
  }
}

@MainActor
@Observable
final class SyncMetadataStore {
  private static let defaultsKey = "sync-metadata"
  private let defaults: UserDefaults

  private(set) var metadata: SyncMetadata

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    self.metadata = Self.load(defaults: defaults)
    if metadata.owner == nil, hasAccountHistory {
      resetHistory(reason: .legacyUnbound)
      save()
    }
    let stored = defaults.data(forKey: Self.defaultsKey).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    if stored?["historyScopeID"] == nil { save() }
  }

  /// Called after direct validation, or after an explicit account removal.
  func reconcileOwner(_ owner: TandemSyncOwner?, resetReason: SyncCursorResetReason? = nil) {
    guard metadata.owner != owner else { return }
    if let previous = metadata.owner, previous.accountId == owner?.accountId,
       previous.permitsDirectMigration, owner?.backendIdentity == nil {
      metadata.owner = owner
      save()
      return
    }
    if let previous = metadata.owner {
      let reason = resetReason ?? (owner == nil ? SyncCursorResetReason.credentialsDeleted
        : (previous.accountId == owner?.accountId ? .backendChanged : .accountChanged))
      resetHistory(reason: reason)
    } else if hasAccountHistory {
      resetHistory(reason: .legacyUnbound)
    } else {
      metadata.historyScopeID = UUID()
      metadata.hasSavedRecords = false
    }
    metadata.owner = owner
    save()
  }

  private var hasAccountHistory: Bool {
    metadata.syncWatermark != nil || metadata.lastSuccessfulSyncAt != nil || metadata.lastErrorMessage != nil
      || metadata.lastSampleCount != 0 || metadata.lastImportedCount != 0
  }

  private func resetHistory(reason: SyncCursorResetReason) {
    metadata.historyScopeID = UUID()
    metadata.lastGapBefore = nil
    metadata.lastRecovery = nil
    metadata.lastFailureKind = nil
    metadata.lastRetryAfter = nil
    metadata.lastPermissionSkippedCount = nil
    metadata.syncWatermark = nil
    metadata.lastSuccessfulSyncAt = nil
    metadata.lastSampleCount = 0
    metadata.lastImportedCount = 0
    metadata.lastAttemptAt = nil
    metadata.lastErrorMessage = nil
    metadata.hasSavedRecords = false
    metadata.cursorResetReason = reason
  }

  func recordAttempt() {
    metadata.lastAttemptAt = Date()
    metadata.lastErrorMessage = nil
    save()
  }

  /// - Parameter completedAt: The actual wall-clock time this sync
  ///   completed. Drives staleness checks and "last synced" UI display —
  ///   pass a real `Date()`, not the watermark.
  /// - Parameter watermark: The point up to which data is now known to be
  ///   imported, used as the next sync's `minDate`. Callers should pass the
  ///   effective sync window's end (minus a safety overlap),
  ///   not a client-side `Date()` taken after the request completes — using
  ///   a later, locally-captured timestamp here would create a permanent gap
  ///   between what was actually requested and what the next sync resumes
  ///   from.
  func recordSuccess(sampleCount: Int, importedCount: Int, completedAt: Date, watermark: Date, owner: TandemSyncOwner, permissionSkippedCount: Int = 0, gapBefore: Date? = nil) {
    metadata.owner = owner
    metadata.lastSuccessfulSyncAt = completedAt
    metadata.syncWatermark = watermark
    metadata.lastSampleCount = sampleCount
    metadata.lastImportedCount = importedCount
    metadata.lastGapBefore = gapBefore
    metadata.lastRetryAfter = nil
    metadata.lastRecovery = nil
    metadata.lastFailureKind = nil
    metadata.lastPermissionSkippedCount = permissionSkippedCount
    metadata.lastErrorMessage = nil
    if importedCount > 0 { metadata.hasSavedRecords = true }
    save()
  }

  /// Records that Apple Health accepted records, even if the sync then fails.
  func recordSavedRecords() {
    guard !metadata.hasSavedRecords else { return }
    metadata.hasSavedRecords = true
    save()
  }

  func recordFailure(_ failure: SyncFailure) {
    metadata.lastErrorMessage = failure.message
    metadata.lastRecovery = failure.recovery
    metadata.lastRetryAfter = failure.retryAfter
    metadata.lastFailureKind = failure.kind
    save()
  }

  func setInitialImportRange(_ range: InitialImportRange) {
    metadata.initialImportRange = range
    save()
  }

  private func save() {
    if let data = try? JSONEncoder().encode(metadata) {
      defaults.set(data, forKey: Self.defaultsKey)
    }
  }

  private static func load(defaults: UserDefaults) -> SyncMetadata {
    guard
      let data = defaults.data(forKey: defaultsKey),
      let metadata = try? JSONDecoder().decode(SyncMetadata.self, from: data)
    else {
      return SyncMetadata(
        lastAttemptAt: nil,
        lastSuccessfulSyncAt: nil,
        lastSampleCount: 0,
        lastImportedCount: 0,
        lastErrorMessage: nil,
        initialImportRange: .default
      )
    }

    return metadata
  }
}

#if DEBUG
extension SyncMetadataStore {
  func applyScreenshotMetadata(_ metadata: SyncMetadata) {
    self.metadata = metadata
    save()
  }
}
#endif
