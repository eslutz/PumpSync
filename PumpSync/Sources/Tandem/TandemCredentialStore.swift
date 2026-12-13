import CryptoKit
import Foundation
import Observation

@MainActor
protocol TandemCredentialPersistence {
  func readData(account: String) throws -> Data?
  func writeData(_ data: Data, account: String) throws
  func delete(account: String) throws
}

extension SecureKeychainStore: TandemCredentialPersistence {}

@MainActor
@Observable
final class TandemCredentialStore {
  private static let account = "tandem-source-credentials"
  private static let validationAccount = "tandem-source-credential-validation"

  private let keychain: any TandemCredentialPersistence
  private(set) var revision = 0
  // Compare Keychain revisions without keeping the saved password in the
  // observable service for the entire process lifetime. Nothing here persists.
  private let comparisonKey = SymmetricKey(size: .bits256)
  @ObservationIgnored private var observedRecord: HMAC<SHA256>.MAC?
  @ObservationIgnored private var rejectedRecord: HMAC<SHA256>.MAC?
  private(set) var accountId: UUID?
  enum ReadIssue { case unavailable, invalidRecord }
  private(set) var readIssue: ReadIssue? = .unavailable
  var ownershipAvailable: Bool { readIssue == nil }
  private(set) var hasStoredCredentials = false
  private(set) var hasValidatedCredentials = false
  private(set) var validatedAt: Date?
  private(set) var redactedUsername: String?
  /// The Tandem Source region found at sign-in.
  private(set) var region: TandemRegion?

  init(keychain: any TandemCredentialPersistence) {
    self.keychain = keychain
    refreshStatus()
  }

  private func fingerprint(_ data: Data) -> HMAC<SHA256>.MAC {
    HMAC<SHA256>.authenticationCode(for: data, using: comparisonKey)
  }

  private func clearStatus(issue: ReadIssue?) {
    if observedRecord != nil { revision &+= 1 }
    observedRecord = nil
    readIssue = issue
    accountId = nil
    hasStoredCredentials = false
    hasValidatedCredentials = false
    validatedAt = nil
    redactedUsername = nil
    region = nil
  }

  private func apply(_ record: TandemStoredCredentialRecord, data: Data) {
    let fingerprint = fingerprint(data)
    let isValid = record.status == .validated && record.validatedAt != nil && rejectedRecord != fingerprint
    if observedRecord != fingerprint || hasValidatedCredentials != isValid { revision &+= 1 }
    observedRecord = fingerprint
    readIssue = nil
    accountId = record.accountId
    hasStoredCredentials = true
    redactedUsername = record.credentials.redactedUsername
    region = TandemRegion(rawValue: record.region)
    hasValidatedCredentials = isValid
    validatedAt = isValid ? record.validatedAt : nil
  }

  func load() throws -> TandemCredentials? {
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
  func removeInvalidRecord() throws {
    guard readIssue == .invalidRecord else { return }
    refreshStatus()
    guard readIssue == .invalidRecord else { return }
    try delete()
  }

  func saveValidated(_ credentials: TandemCredentials, validatedAt: Date = Date(), replacing expectedRevision: Int? = nil) throws {
    let previous = try load()
    if let expectedRevision, revision != expectedRevision { throw CredentialSaveError.changed }
    guard TandemRegion(rawValue: credentials.region) != nil, !credentials.username.isEmpty,
          !credentials.password.isEmpty else { throw KeychainStoreError.invalidData }
    let sameAccount = previous?.username == credentials.username && previous?.region == credentials.region
    let record = TandemStoredCredentialRecord(
      username: credentials.username, password: credentials.password, region: credentials.region,
      accountId: sameAccount ? accountId ?? UUID() : UUID(), status: .validated, validatedAt: validatedAt
    )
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

  func delete() throws {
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
  func invalidateValidation() {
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

  func refreshStatus() {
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
