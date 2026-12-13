import XCTest
@testable import PumpSync

@MainActor
final class FailingTandemPersistence: TandemCredentialPersistence {
  let keychain = SecureKeychainStore(service: "TandemPersistence.\(UUID().uuidString)")
  var failWriteAccount: String?
  var failReads = false
  func readData(account: String) throws -> Data? {
    if failReads { throw KeychainStoreError.invalidData }
    return try keychain.readData(account: account)
  }
  func writeData(_ data: Data, account: String) throws {
    if account == failWriteAccount { throw KeychainStoreError.invalidData }
    try keychain.writeData(data, account: account)
  }
  func delete(account: String) throws { try keychain.delete(account: account) }
}

@MainActor
final class CredentialRevisionTests: XCTestCase {
  func testReplacementAccountCommitsAtomicallyAndSurvivesInvalidation() throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let store = TandemCredentialStore(keychain: persistence)
    let original = TandemCredentials(username: "original", password: "fixture", region: "us")
    try store.saveValidated(original)
    let originalId = try XCTUnwrap(store.accountId)
    let replacement = TandemCredentials(username: "replacement", password: "fixture", region: "eu")
    try store.saveValidated(replacement)
    let restarted = TandemCredentialStore(keychain: persistence)
    let replacementId = try XCTUnwrap(restarted.accountId)
    XCTAssertNotEqual(replacementId, originalId)
    XCTAssertTrue(restarted.hasValidatedCredentials)
    XCTAssertEqual(try restarted.load(), replacement)
    let stored = try XCTUnwrap(persistence.readData(account: "tandem-source-credentials"))
    XCTAssertEqual(try JSONDecoder().decode(TandemCredentials.self, from: stored), replacement)
    restarted.invalidateValidation()
    let invalidated = TandemCredentialStore(keychain: persistence)
    XCTAssertEqual(invalidated.accountId, replacementId)
    XCTAssertFalse(invalidated.hasValidatedCredentials)
    XCTAssertEqual(try invalidated.load(), replacement)
    XCTAssertNil(try persistence.readData(account: "tandem-source-credential-validation"))
  }

  func testAccountOwnershipSurvivesInvalidationRestartAndPasswordRevalidation() throws {
    let keychain = SecureKeychainStore(service: "AccountOwnershipTests.\(UUID().uuidString)")
    defer { try? keychain.deleteAll() }
    let credentials = TandemCredentials(username: "owner@example.com", password: "one", region: "us")
    let store = TandemCredentialStore(keychain: keychain)
    try store.saveValidated(credentials)
    func record() throws -> [String: Any] {
      let data = try XCTUnwrap(keychain.readData(account: "tandem-source-credentials"))
      return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    let originalID = try XCTUnwrap(record()["accountId"] as? String)
    XCTAssertNotNil(UUID(uuidString: originalID))
    store.invalidateValidation()
    XCTAssertEqual(try record()["accountId"] as? String, originalID)
    XCTAssertEqual(try record()["status"] as? String, "unvalidated")
    let restarted = TandemCredentialStore(keychain: keychain)
    XCTAssertFalse(restarted.hasValidatedCredentials)
    try restarted.saveValidated(.init(username: credentials.username, password: "two", region: credentials.region))
    XCTAssertEqual(try record()["accountId"] as? String, originalID)
    XCTAssertEqual(try record()["status"] as? String, "validated")
    try restarted.saveValidated(.init(username: credentials.username, password: "two", region: "eu"))
    XCTAssertNotEqual(try record()["accountId"] as? String, originalID)
    let regionalID = try XCTUnwrap(record()["accountId"] as? String)
    try restarted.delete()
    try restarted.saveValidated(.init(username: credentials.username, password: "two", region: "eu"))
    XCTAssertNotEqual(try record()["accountId"] as? String, regionalID)
  }

  func testAReadFailureImmediatelyRevokesTheSnapshotUntilKeychainRecovers() throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let store = TandemCredentialStore(keychain: persistence)
    try store.saveValidated(.init(username: "fixture", password: "synthetic", region: "us"))
    let previous = try XCTUnwrap(store.currentImportSnapshot)
    persistence.failReads = true
    XCTAssertThrowsError(try store.load())
    XCTAssertNil(store.currentImportSnapshot)
    XCTAssertFalse(store.ownershipAvailable)
    XCTAssertNil(store.region)
    XCTAssertNil(store.accountId)
    XCTAssertFalse(store.hasValidatedCredentials)
    XCTAssertFalse(store.hasStoredCredentials)
    persistence.failReads = false
    store.refreshStatus()
    let recovered = try XCTUnwrap(store.currentImportSnapshot)
    XCTAssertEqual(recovered.accountId, previous.accountId)
    XCTAssertNotEqual(recovered.credentialRevision, previous.credentialRevision)
  }

  func testLateInvalidationCannotRestoreDeletedOrReplacedCredentials() throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let first = TandemCredentialStore(keychain: persistence)
    try first.saveValidated(.init(username: "first", password: "synthetic", region: "us"))
    let second = TandemCredentialStore(keychain: persistence)
    let replacement = TandemCredentials(username: "next", password: "synthetic", region: "eu")
    try second.saveValidated(replacement)

    first.invalidateValidation()
    XCTAssertEqual(try second.load(), replacement)
    XCTAssertTrue(second.hasValidatedCredentials)
    try second.delete()
    first.invalidateValidation()
    XCTAssertNil(try second.load())
  }

  func testARejectedSignInStaysInvalidIfKeychainDoesNotAcceptTheUpdate() throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let store = TandemCredentialStore(keychain: persistence)
    try store.saveValidated(.init(username: "fixture", password: "synthetic", region: "us"))
    persistence.failWriteAccount = "tandem-source-credentials"
    store.invalidateValidation()
    store.refreshStatus()
    XCTAssertNil(store.currentImportSnapshot)
    XCTAssertFalse(store.hasValidatedCredentials)
    XCTAssertTrue(store.hasStoredCredentials)
  }

  func testInFlightValidationCannotOverwriteAnExternallyChangedRecord() throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let original = TandemCredentials(username: "original", password: "fixture", region: "us")
    let replacement = TandemCredentials(username: "replacement", password: "fixture", region: "eu")
    let store = TandemCredentialStore(keychain: persistence)
    try store.saveValidated(original)
    let revision = store.revision
    let second = TandemCredentialStore(keychain: persistence)
    try second.saveValidated(replacement)
    XCTAssertThrowsError(try store.saveValidated(original, replacing: revision)) { error in
      XCTAssertTrue(error is CredentialSaveError)
    }
    XCTAssertEqual(try store.load(), replacement)
    XCTAssertEqual(store.accountId, second.accountId)
  }

  func testInvalidRecordRemovalNeverDeletesALockedOrRecoveredAccount() throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let original = TandemCredentials(username: "original", password: "fixture", region: "us")
    let store = TandemCredentialStore(keychain: persistence)
    try store.saveValidated(original)
    let name = "tandem-source-credentials"
    let valid = try XCTUnwrap(persistence.readData(account: name))
    persistence.failReads = true
    store.refreshStatus()
    XCTAssertEqual(store.readIssue, .unavailable)
    try store.removeInvalidRecord()
    persistence.failReads = false
    XCTAssertEqual(try store.load(), original)

    try persistence.writeData(Data("invalid".utf8), account: name)
    store.refreshStatus()
    XCTAssertEqual(store.readIssue, .invalidRecord)
    try persistence.writeData(valid, account: name)
    try store.removeInvalidRecord()
    XCTAssertEqual(try store.load(), original)
    XCTAssertNil(store.readIssue)

    try persistence.writeData(Data("invalid".utf8), account: name)
    store.refreshStatus()
    try store.removeInvalidRecord()
    XCTAssertNil(try persistence.readData(account: name))
    XCTAssertTrue(store.ownershipAvailable)
    XCTAssertFalse(store.hasStoredCredentials)
  }

  func testReadsDoNotInvalidateButEditValidationAndDeletionDo() throws {
    let store = TandemCredentialStore(keychain: SecureKeychainStore(service: "CredentialRevisionTests.\(UUID().uuidString)"))
    let credentials = TandemCredentials(username: "test@example.com", password: "one", region: "us")
    let validated = Date(timeIntervalSince1970: 100)
    try store.saveValidated(credentials, validatedAt: validated)
    let revision = store.revision
    _ = try store.load()
    store.refreshStatus()
    try store.saveValidated(credentials, validatedAt: validated)
    XCTAssertEqual(store.revision, revision)
    try store.saveValidated(TandemCredentials(username: credentials.username, password: "changed", region: "us"), validatedAt: validated)
    XCTAssertGreaterThan(store.revision, revision)
    let edited = store.revision
    store.invalidateValidation()
    XCTAssertGreaterThan(store.revision, edited)
    let invalidated = store.revision
    try store.delete()
    XCTAssertGreaterThan(store.revision, invalidated)
  }
}
