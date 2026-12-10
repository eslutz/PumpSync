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
  private var observedCredentials: TandemCredentials?
  private var observedValidation: Date?
  private var observedAccountId: UUID?
  private var validationInvalidatedInMemory = false
  private(set) var accountId: UUID?
  private(set) var ownershipAvailable = false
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

  private func observe(_ credentials: TandemCredentials?) {
    if observedCredentials != credentials || observedValidation != validatedAt || observedAccountId != accountId {
      revision &+= 1
      observedCredentials = credentials
      observedValidation = validatedAt
      observedAccountId = accountId
    }
  }

  func load() throws -> TandemCredentials? {
    guard let data = try keychain.readData(account: Self.account) else {
      ownershipAvailable = true
      accountId = nil
      hasStoredCredentials = false
      hasValidatedCredentials = false
      validatedAt = nil
      redactedUsername = nil
      region = nil
      observe(nil)
      return nil
    }

    let stored = try JSONDecoder().decode(TandemStoredCredentialRecord.self, from: data)
    let credentials = stored.credentials
    hasStoredCredentials = true
    redactedUsername = credentials.redactedUsername
    region = TandemRegion(rawValue: credentials.region)
    applyValidation(stored.validationRecord)
    observe(credentials)
    return credentials
  }

  func saveValidated(_ credentials: TandemCredentials, validatedAt: Date = Date()) throws {
    let previousCredentials = try load()
    guard ownershipAvailable else { throw KeychainStoreError.invalidData }
    let owner = previousCredentials?.username == credentials.username
      && previousCredentials?.region == credentials.region ? accountId ?? UUID() : UUID()
    let validated = TandemCredentialValidationRecord(username: credentials.username, region: credentials.region, accountId: owner, status: .validated, validatedAt: validatedAt)
    defer { refreshStatus() }
    // Credentials, validation, and ownership commit in one Keychain upsert.
    // A failure or termination before this commit preserves the previous account.
    try persist(credentials, validation: validated)
    validationInvalidatedInMemory = false
  }

  private func persist(_ credentials: TandemCredentials, validation: TandemCredentialValidationRecord) throws {
    try keychain.writeData(try JSONEncoder().encode(TandemStoredCredentialRecord(credentials: credentials, validation: validation)), account: Self.account)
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

  /// Preserve ownership after a rejected login and require a successful foreground validation.
  func invalidateValidation() {
    validationInvalidatedInMemory = true
    do {
      if let credentials = observedCredentials, let accountId {
        let record = TandemCredentialValidationRecord(username: credentials.username, region: credentials.region, accountId: accountId, status: .unvalidated, validatedAt: nil)
        try persist(credentials, validation: record)
      }
    } catch {
      // Keep this process blocked even if durable invalidation is unavailable.
      // Preserve the ownership record rather than deleting the account UUID.
    }

    hasValidatedCredentials = false
    validatedAt = nil
    observe(observedCredentials)
  }

  func refreshStatus() {
    do {
      _ = try load()
    } catch {
      ownershipAvailable = false
      hasStoredCredentials = false
      hasValidatedCredentials = false
      validatedAt = nil
      redactedUsername = nil
      region = nil
      observe(nil)
    }
  }

  private func applyValidation(_ record: TandemCredentialValidationRecord) {
    ownershipAvailable = true
    accountId = record.accountId
    hasValidatedCredentials = record.status == .validated && record.validatedAt != nil && !validationInvalidatedInMemory
    validatedAt = hasValidatedCredentials ? record.validatedAt : nil
  }
}

/// Credentials, validation and ownership share one atomic Keychain item.
private struct TandemStoredCredentialRecord: Codable {
  let username: String
  let password: String
  let region: String
  let accountId: UUID
  let status: TandemCredentialValidationRecord.Status
  let validatedAt: Date?

  var credentials: TandemCredentials { .init(username: username, password: password, region: region) }
  var validationRecord: TandemCredentialValidationRecord {
    .init(username: username, region: region, accountId: accountId, status: status, validatedAt: validatedAt)
  }

  init(credentials: TandemCredentials, validation: TandemCredentialValidationRecord) {
    username = credentials.username
    password = credentials.password
    region = credentials.region
    accountId = validation.accountId
    status = validation.status
    validatedAt = validation.validatedAt
  }
}

private struct TandemCredentialValidationRecord {
  enum Status: String, Codable { case validated, unvalidated }
  let username: String
  let region: String
  let accountId: UUID
  let status: Status
  let validatedAt: Date?
}

#if DEBUG
extension TandemCredentialStore {
  func applyScreenshotStatus(redactedUsername: String, validatedAt: Date) {
    hasStoredCredentials = true
    hasValidatedCredentials = true
    self.validatedAt = validatedAt
    self.redactedUsername = redactedUsername
    region = .us
  }
}
#endif
