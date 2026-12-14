import Synchronization
import XCTest
@testable import PumpSync

final class FailingTandemPersistence: TandemCredentialPersistence {
  let keychain = SecureKeychainStore(service: "TandemPersistence.\(UUID().uuidString)")
  private let readBarrier = Mutex<ReadBarrier?>(nil)
  private let touchedUIThread = Mutex(false)
  var usedMainThread: Bool { touchedUIThread.withLock { $0 } }
  private let writeFailure = Mutex<String?>(nil)
  private let readFailure = Mutex(false)
  var failWriteAccount: String? {
    get { writeFailure.withLock { $0 } }
    set { writeFailure.withLock { $0 = newValue } }
  }
  var failReads: Bool {
    get { readFailure.withLock { $0 } }
    set { readFailure.withLock { $0 = newValue } }
  }

  /// Models a blocking Security.framework call. A bounded wait prevents a
  /// regression that runs on the main thread from hanging the test runner.
  final class ReadBarrier: Sendable {
    private let entered = Mutex(false)
    private let gate = DispatchSemaphore(value: 0)
    func pause() throws {
      entered.withLock { $0 = true }
      guard gate.wait(timeout: .now() + 5) == .success else { throw KeychainStoreError.invalidData }
    }
    func waitForRead() async throws {
      let deadline = ContinuousClock.now + .seconds(3)
      while !entered.withLock({ $0 }), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(2))
      }
      XCTAssertTrue(entered.withLock { $0 })
    }
    func release() { gate.signal() }
  }

  func pauseNextRead() -> ReadBarrier {
    let barrier = ReadBarrier()
    readBarrier.withLock { $0 = barrier }
    return barrier
  }

  func readData(account: String) throws -> Data? {
    if Thread.isMainThread { touchedUIThread.withLock { $0 = true } }
    let barrier = readBarrier.withLock { value in
      defer { value = nil }
      return value
    }
    try barrier?.pause()
    if failReads { throw KeychainStoreError.invalidData }
    return try keychain.readData(account: account)
  }
  func writeData(_ data: Data, account: String) throws {
    if Thread.isMainThread { touchedUIThread.withLock { $0 = true } }
    if account == failWriteAccount { throw KeychainStoreError.invalidData }
    try keychain.writeData(data, account: account)
  }
  func delete(account: String) throws {
    if Thread.isMainThread { touchedUIThread.withLock { $0 = true } }
    try keychain.delete(account: account)
  }
}

@MainActor
final class CredentialRevisionTests: XCTestCase {
  func testReplacementAccountCommitsAtomicallyAndSurvivesInvalidation() async throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let store = await TandemCredentialStore(keychain: persistence)
    let original = TandemCredentials(username: "original", password: "fixture", region: "us")
    try await store.saveValidated(original)
    let originalId = try XCTUnwrap(store.accountId)
    let replacement = TandemCredentials(username: "replacement", password: "fixture", region: "eu")
    try await store.saveValidated(replacement)
    let restarted = await TandemCredentialStore(keychain: persistence)
    let replacementId = try XCTUnwrap(restarted.accountId)
    XCTAssertNotEqual(replacementId, originalId)
    XCTAssertTrue(restarted.hasValidatedCredentials)
    let restartedCredentials = try await restarted.load()
    XCTAssertEqual(restartedCredentials, replacement)
    let stored = try XCTUnwrap(persistence.readData(account: "tandem-source-credentials"))
    XCTAssertEqual(try JSONDecoder().decode(TandemCredentials.self, from: stored), replacement)
    await restarted.invalidateValidation()
    let invalidated = await TandemCredentialStore(keychain: persistence)
    XCTAssertEqual(invalidated.accountId, replacementId)
    XCTAssertFalse(invalidated.hasValidatedCredentials)
    let invalidatedCredentials = try await invalidated.load()
    XCTAssertEqual(invalidatedCredentials, replacement)
    XCTAssertNil(try persistence.readData(account: "tandem-source-credential-validation"))
  }

  func testAccountOwnershipSurvivesInvalidationRestartAndPasswordRevalidation() async throws {
    let keychain = SecureKeychainStore(service: "AccountOwnershipTests.\(UUID().uuidString)")
    defer { try? keychain.deleteAll() }
    let credentials = TandemCredentials(username: "owner@example.com", password: "one", region: "us")
    let store = await TandemCredentialStore(keychain: keychain)
    try await store.saveValidated(credentials)
    func record() throws -> [String: Any] {
      let data = try XCTUnwrap(keychain.readData(account: "tandem-source-credentials"))
      return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    let originalID = try XCTUnwrap(record()["accountId"] as? String)
    XCTAssertNotNil(UUID(uuidString: originalID))
    await store.invalidateValidation()
    XCTAssertEqual(try record()["accountId"] as? String, originalID)
    XCTAssertEqual(try record()["status"] as? String, "unvalidated")
    let restarted = await TandemCredentialStore(keychain: keychain)
    XCTAssertFalse(restarted.hasValidatedCredentials)
    try await restarted.saveValidated(.init(username: credentials.username, password: "two", region: credentials.region))
    XCTAssertEqual(try record()["accountId"] as? String, originalID)
    XCTAssertEqual(try record()["status"] as? String, "validated")
    try await restarted.saveValidated(.init(username: credentials.username, password: "two", region: "eu"))
    XCTAssertNotEqual(try record()["accountId"] as? String, originalID)
    let regionalID = try XCTUnwrap(record()["accountId"] as? String)
    try await restarted.delete()
    try await restarted.saveValidated(.init(username: credentials.username, password: "two", region: "eu"))
    XCTAssertNotEqual(try record()["accountId"] as? String, regionalID)
  }

  func testCanceledSaveWaitingOnKeychainCannotOverwriteTheAccountOrBlockTheUI() async throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let store = await TandemCredentialStore(keychain: persistence)
    let original = TandemCredentials(username: "original", password: "fixture", region: "us")
    try await store.saveValidated(original)
    let snapshot = try XCTUnwrap(store.currentImportSnapshot)
    let barrier = persistence.pauseNextRead()
    let saving = Task {
      try await store.saveValidated(.init(username: "new", password: "other", region: "eu"))
    }
    try await barrier.waitForRead()
    XCTAssertTrue(store.isUpdating)
    XCTAssertNil(store.currentImportSnapshot)
    saving.cancel()
    barrier.release()
    do {
      try await saving.value
      XCTFail("The canceled sign-in must not be saved")
    } catch is CancellationError {}
    XCTAssertFalse(store.isUpdating)
    XCTAssertEqual(store.currentImportSnapshot, snapshot)
    let loaded = try await store.load()
    XCTAssertEqual(loaded, original)
    try await store.delete()
    XCTAssertFalse(persistence.usedMainThread)
  }

  func testConfirmingAnOlderDisconnectPromptCannotRemoveTheNewAccount() async throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let store = await TandemCredentialStore(keychain: persistence)
    try await store.saveValidated(.init(username: "first", password: "fixture", region: "us"))
    let promptRevision = store.revision
    let current = TandemCredentials(username: "current", password: "other", region: "us")
    try await store.saveValidated(current)
    do {
      try await store.delete(matching: promptRevision)
      XCTFail("The previous confirmation is no longer valid")
    } catch CredentialSaveError.changed {}
    let remaining = try await store.load()
    XCTAssertEqual(remaining, current)
    try await store.delete(matching: store.revision)
    XCTAssertFalse(store.hasStoredCredentials)
  }

  func testDisconnectCannotDeleteAReplacementSavedAfterThePromptOpened() async throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let first = await TandemCredentialStore(keychain: persistence)
    try await first.saveValidated(.init(username: "first", password: "fixture", region: "us"))
    let second = await TandemCredentialStore(keychain: persistence)
    let replacement = TandemCredentials(username: "second", password: "fixture", region: "eu")
    try await second.saveValidated(replacement)
    do {
      try await first.delete()
      XCTFail("A replacement account needs its own disconnect confirmation")
    } catch CredentialSaveError.changed {}
    let remaining = try await first.load()
    XCTAssertEqual(remaining, replacement)
    XCTAssertEqual(first.accountId, second.accountId)
    XCTAssertTrue(first.hasValidatedCredentials)
  }

  func testAReadFailureImmediatelyRevokesTheSnapshotUntilKeychainRecovers() async throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let store = await TandemCredentialStore(keychain: persistence)
    try await store.saveValidated(.init(username: "fixture", password: "synthetic", region: "us"))
    let previous = try XCTUnwrap(store.currentImportSnapshot)
    persistence.failReads = true
    do {
      _ = try await store.load()
      XCTFail("A protected read must not appear to be an empty sign-in")
    } catch KeychainStoreError.invalidData {}
    XCTAssertNil(store.currentImportSnapshot)
    XCTAssertFalse(store.ownershipAvailable)
    XCTAssertNil(store.region)
    XCTAssertNil(store.accountId)
    XCTAssertFalse(store.hasValidatedCredentials)
    XCTAssertFalse(store.hasStoredCredentials)
    persistence.failReads = false
    await store.refreshStatus()
    let recovered = try XCTUnwrap(store.currentImportSnapshot)
    XCTAssertEqual(recovered.accountId, previous.accountId)
    XCTAssertNotEqual(recovered.credentialRevision, previous.credentialRevision)
  }

  func testLateInvalidationCannotRestoreDeletedOrReplacedCredentials() async throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let first = await TandemCredentialStore(keychain: persistence)
    try await first.saveValidated(.init(username: "first", password: "synthetic", region: "us"))
    let second = await TandemCredentialStore(keychain: persistence)
    let replacement = TandemCredentials(username: "next", password: "synthetic", region: "eu")
    try await second.saveValidated(replacement)

    await first.invalidateValidation()
    let secondCredentials = try await second.load()
    XCTAssertEqual(secondCredentials, replacement)
    XCTAssertTrue(second.hasValidatedCredentials)
    try await second.delete()
    await first.invalidateValidation()
    let removed = try await second.load()
    XCTAssertNil(removed)
  }

  func testARejectedSignInStaysInvalidIfKeychainDoesNotAcceptTheUpdate() async throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let store = await TandemCredentialStore(keychain: persistence)
    try await store.saveValidated(.init(username: "fixture", password: "synthetic", region: "us"))
    persistence.failWriteAccount = "tandem-source-credentials"
    await store.invalidateValidation()
    await store.refreshStatus()
    XCTAssertNil(store.currentImportSnapshot)
    XCTAssertFalse(store.hasValidatedCredentials)
    XCTAssertTrue(store.hasStoredCredentials)
  }

  func testInFlightValidationCannotOverwriteAnExternallyChangedRecord() async throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let original = TandemCredentials(username: "original", password: "fixture", region: "us")
    let replacement = TandemCredentials(username: "replacement", password: "fixture", region: "eu")
    let store = await TandemCredentialStore(keychain: persistence)
    try await store.saveValidated(original)
    let revision = store.revision
    let second = await TandemCredentialStore(keychain: persistence)
    try await second.saveValidated(replacement)
    do {
      try await store.saveValidated(original, replacing: revision)
      XCTFail("The delayed validation must leave the replacement intact")
    } catch CredentialSaveError.changed {}
    let storeCredentials = try await store.load()
    XCTAssertEqual(storeCredentials, replacement)
    XCTAssertEqual(store.accountId, second.accountId)
  }

  func testInvalidRecordRemovalNeverDeletesALockedOrRecoveredAccount() async throws {
    let persistence = FailingTandemPersistence()
    defer { try? persistence.keychain.deleteAll() }
    let original = TandemCredentials(username: "original", password: "fixture", region: "us")
    let store = await TandemCredentialStore(keychain: persistence)
    try await store.saveValidated(original)
    let name = "tandem-source-credentials"
    let valid = try XCTUnwrap(persistence.readData(account: name))
    persistence.failReads = true
    await store.refreshStatus()
    XCTAssertEqual(store.readIssue, .unavailable)
    try await store.removeInvalidRecord()
    persistence.failReads = false
    let recovered = try await store.load()
    XCTAssertEqual(recovered, original)

    try persistence.writeData(Data("invalid".utf8), account: name)
    await store.refreshStatus()
    XCTAssertEqual(store.readIssue, .invalidRecord)
    try persistence.writeData(valid, account: name)
    try await store.removeInvalidRecord()
    let repaired = try await store.load()
    XCTAssertEqual(repaired, original)
    XCTAssertNil(store.readIssue)

    try persistence.writeData(Data("invalid".utf8), account: name)
    await store.refreshStatus()
    try await store.removeInvalidRecord()
    XCTAssertNil(try persistence.readData(account: name))
    XCTAssertTrue(store.ownershipAvailable)
    XCTAssertFalse(store.hasStoredCredentials)
  }

  func testReadsDoNotInvalidateButEditValidationAndDeletionDo() async throws {
    let keychain = SecureKeychainStore(service: "CredentialRevisionTests.\(UUID().uuidString)")
    addTeardownBlock { try keychain.deleteAll() }
    let store = await TandemCredentialStore(keychain: keychain)
    let credentials = TandemCredentials(username: "test@example.com", password: "one", region: "us")
    let validated = Date(timeIntervalSince1970: 100)
    try await store.saveValidated(credentials, validatedAt: validated)
    let revision = store.revision
    _ = try await store.load()
    await store.refreshStatus()
    try await store.saveValidated(credentials, validatedAt: validated)
    XCTAssertEqual(store.revision, revision)
    try await store.saveValidated(TandemCredentials(username: credentials.username, password: "changed", region: "us"), validatedAt: validated)
    XCTAssertGreaterThan(store.revision, revision)
    let edited = store.revision
    await store.invalidateValidation()
    XCTAssertGreaterThan(store.revision, edited)
    let invalidated = store.revision
    try await store.delete()
    XCTAssertGreaterThan(store.revision, invalidated)
  }
}
