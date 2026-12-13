import CryptoKit
import Foundation
import Observation

protocol TandemCredentialPersistence: Sendable {
  func readData(account: String) throws -> Data?
  func writeData(_ data: Data, account: String) throws
  func delete(account: String) throws
}

extension SecureKeychainStore: TandemCredentialPersistence {}

/// The observable state contains no sign-in values. Only callers that request
/// the credentials explicitly receive the transient result of a Keychain read.
@MainActor
@Observable
final class TandemCredentialStore {
  enum ReadIssue: Sendable { case unavailable, invalidRecord }

  private let vault: CredentialVault
  private var status: CredentialStatus?
  private(set) var isUpdating = false
  var hasLoadedStatus: Bool { status != nil }
  var readIssue: ReadIssue? { status?.readIssue }
  var ownershipAvailable: Bool { hasLoadedStatus && readIssue == nil }
  var revision: Int { status?.revision ?? 0 }
  var accountId: UUID? { status?.accountId }
  var hasStoredCredentials: Bool { accountId != nil }
  var hasValidatedCredentials: Bool { validatedAt != nil }
  var validatedAt: Date? { status?.validatedAt }
  var region: TandemRegion? { status?.region }

  /// Cold launch registers background work before any blocking Keychain access.
  init(pending keychain: any TandemCredentialPersistence, prepare: @escaping @Sendable (Bool) throws -> Void) {
    vault = CredentialVault(keychain: keychain, prepare: prepare)
  }

  convenience init(keychain: any TandemCredentialPersistence) async {
    self.init(pending: keychain) { _ in }
    await refreshStatus()
  }

  func refreshStatus() async {
    _ = try? await perform(.refresh)
  }

  func load() async throws -> TandemCredentials? {
    try await perform(.load)
  }

  func saveValidated(_ credentials: TandemCredentials, validatedAt: Date = Date(), replacing expectedRevision: Int? = nil) async throws {
    try await update(.save(credentials, validatedAt, replacing: expectedRevision ?? revision))
  }

  func delete(matching expectedRevision: Int? = nil) async throws {
    try await update(.delete(expectedRevision ?? revision))
  }

  func removeInvalidRecord() async throws {
    guard readIssue == .invalidRecord else { return }
    try await update(.removeInvalid)
  }

  func invalidateValidation() async {
    try? await update(.invalidate(revision))
  }

  private func update(_ command: CredentialVault.Command) async throws {
    guard !isUpdating else { throw CredentialSaveError.changed }
    isUpdating = true
    defer { isUpdating = false }
    _ = try await perform(command)
  }

  private func perform(_ command: CredentialVault.Command) async throws -> TandemCredentials? {
    let reply = await vault.perform(command, protectedDataAvailable: AppSystemServices.isProtectedDataAvailable)
    // Responses can resume on the main actor in a different order. Never
    // publish an older sign-in or pass its password to an awaiting caller.
    guard reply.status.revision >= revision else { throw CredentialSaveError.changed }
    if status != reply.status { status = reply.status }
    return try reply.result.get()
  }
}

private struct CredentialStatus: Equatable, Sendable {
  var revision = 0
  var readIssue: TandemCredentialStore.ReadIssue?
  var accountId: UUID?
  var validatedAt: Date?
  var region: TandemRegion?
}

/// Each command runs without suspension, including the final ownership
/// check and write. Keychain IPC never blocks the main actor.
private actor CredentialVault {
  enum Command: Sendable {
    case refresh, load, removeInvalid
    case save(TandemCredentials, Date, replacing: Int)
    case delete(Int), invalidate(Int)
  }

  private static let account = "tandem-source-credentials"
  private static let validationAccount = "tandem-source-credential-validation"
  private let keychain: any TandemCredentialPersistence
  private let prepare: @Sendable (Bool) throws -> Void
  private var status = CredentialStatus()
  private let comparisonKey = SymmetricKey(size: .bits256)
  private var observedRecord: HMAC<SHA256>.MAC?
  private var rejectedRecord: HMAC<SHA256>.MAC?

  init(keychain: any TandemCredentialPersistence, prepare: @escaping @Sendable (Bool) throws -> Void) {
    self.keychain = keychain
    self.prepare = prepare
  }

  func perform(_ command: Command, protectedDataAvailable: Bool)
    -> (status: CredentialStatus, result: Result<TandemCredentials?, Error>) {
    let result = Result<TandemCredentials?, Error> {
      do { try prepare(protectedDataAvailable) }
      catch {
        clearStatus(issue: .unavailable)
        throw error
      }
      switch command {
      case .refresh: _ = try load()
      case .load: return try load()
      case .removeInvalid: try removeInvalidRecord()
      case let .save(credentials, date, revision):
        try saveValidated(credentials, validatedAt: date, replacing: revision)
      case .delete(let revision):
        _ = try load()
        guard status.revision == revision else { throw CredentialSaveError.changed }
        try delete()
      case .invalidate(let revision):
        if status.revision == revision { invalidateValidation() }
      }
      return nil
    }
    return (status, result)
  }

  private func fingerprint(_ data: Data) -> HMAC<SHA256>.MAC {
    HMAC<SHA256>.authenticationCode(for: data, using: comparisonKey)
  }

  private func clearStatus(issue: TandemCredentialStore.ReadIssue?) {
    if observedRecord != nil || status.readIssue != issue { status.revision &+= 1 }
    observedRecord = nil
    status = CredentialStatus(revision: status.revision, readIssue: issue)
  }

  private func apply(_ record: TandemStoredCredentialRecord, data: Data) {
    let fingerprint = fingerprint(data)
    let date = record.status == .validated && rejectedRecord != fingerprint ? record.validatedAt : nil
    if observedRecord != fingerprint || status.validatedAt != date { status.revision &+= 1 }
    observedRecord = fingerprint
    status = CredentialStatus(revision: status.revision, accountId: record.accountId, validatedAt: date,
                              region: TandemRegion(rawValue: record.region))
  }

  private func load() throws -> TandemCredentials? {
    let data: Data
    do {
      guard let stored = try keychain.readData(account: Self.account) else {
        clearStatus(issue: nil)
        return nil
      }
      data = stored
    } catch {
      // A temporarily inaccessible Keychain does not mean the account was removed.
      clearStatus(issue: .unavailable)
      throw error
    }
    guard let record = try? JSONDecoder().decode(TandemStoredCredentialRecord.self, from: data),
          TandemRegion(rawValue: record.region) != nil, !record.username.isEmpty, !record.password.isEmpty else {
      clearStatus(issue: .invalidRecord)
      throw KeychainStoreError.invalidData
    }
    apply(record, data: data)
    return record.credentials
  }

  /// After the person confirms removal, recheck that Keychain is readable and
  /// the record is still invalid. A recovered sign-in must never be removed.
  private func removeInvalidRecord() throws {
    guard status.readIssue == .invalidRecord else { return }
    refreshStatus()
    guard status.readIssue == .invalidRecord else { return }
    try delete()
  }

  private func saveValidated(_ credentials: TandemCredentials, validatedAt: Date, replacing expectedRevision: Int) throws {
    let previous = try load()
    guard status.revision == expectedRevision else { throw CredentialSaveError.changed }
    guard TandemRegion(rawValue: credentials.region) != nil, !credentials.username.isEmpty,
          !credentials.password.isEmpty else { throw KeychainStoreError.invalidData }
    let sameAccount = previous?.username == credentials.username && previous?.region == credentials.region
    let record = TandemStoredCredentialRecord(
      username: credentials.username, password: credentials.password, region: credentials.region,
      accountId: sameAccount ? status.accountId ?? UUID() : UUID(), status: .validated, validatedAt: validatedAt
    )
    // Cancellation can arrive while a protected Keychain read is blocked.
    try Task.checkCancellation()
    // Publish the new identity only after the atomic Keychain upsert succeeds.
    let data = try persist(record)
    rejectedRecord = nil
    apply(record, data: data)
  }

  private func persist(_ record: TandemStoredCredentialRecord) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let data = try encoder.encode(record)
    try keychain.writeData(data, account: Self.account)
    return data
  }

  private func delete() throws {
    // Attempt both deletions independently. Earlier builds also kept a separate
    // validation record holding the username; removing the account removes it too.
    var firstError: Error?
    do {
      try keychain.delete(account: Self.account)
    } catch {
      firstError = error
    }

    do {
      try keychain.delete(account: Self.validationAccount)
    } catch {
      firstError = firstError ?? error
    }

    refreshStatus()
    if let firstError {
      throw firstError
    }
  }

  /// Invalidate only the exact sign-in rejected by Tandem. Never restore an
  /// older password over a changed or deleted Keychain record.
  private func invalidateValidation() {
    guard let observedRecord else { return }
    rejectedRecord = observedRecord
    do {
      guard let data = try keychain.readData(account: Self.account), fingerprint(data) == observedRecord else {
        refreshStatus()
        return
      }
      var record = try JSONDecoder().decode(TandemStoredCredentialRecord.self, from: data)
      record.status = .unvalidated
      record.validatedAt = nil
      let updated = try persist(record)
      apply(record, data: updated)
    } catch {
      // Keep this revision blocked in memory if Keychain cannot be updated.
      refreshStatus()
    }
  }

  private func refreshStatus() {
    // load() publishes the unavailable state on read or decoding failure.
    _ = try? load()
  }
}

enum CredentialSaveError: Error { case changed }

/// Credentials, validation and ownership share one atomic Keychain item.
private struct TandemStoredCredentialRecord: Codable {
  enum Status: String, Codable { case validated, unvalidated }

  let username: String
  let password: String
  let region: String
  let accountId: UUID
  var status: Status
  var validatedAt: Date?

  var credentials: TandemCredentials { .init(username: username, password: password, region: region) }
}
