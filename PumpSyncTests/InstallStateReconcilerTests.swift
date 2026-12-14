import XCTest
@testable import PumpSync

final class InstallStateReconcilerTests: XCTestCase {
  func testFreshInstallCleanupIsScopedToPumpSyncKeychainService() throws {
    let appKeychain = SecureKeychainStore(service: "dev.ericslutz.PumpSyncTests.app.\(UUID().uuidString)")
    let unrelatedKeychain = SecureKeychainStore(service: "dev.ericslutz.PumpSyncTests.other.\(UUID().uuidString)")
    defer {
      try? appKeychain.deleteAll()
      try? unrelatedKeychain.deleteAll()
    }
    try appKeychain.writeData(Data("credential".utf8), account: "tandem-source-credentials")
    try appKeychain.writeData(Data("validation".utf8), account: "tandem-source-credential-validation")
    try unrelatedKeychain.writeData(Data("keep".utf8), account: "unrelated")

    let suite = "InstallStateReconcilerTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    _ = try InstallStateReconciler.reconcile(defaults: defaults, protectedDataAvailable: true) {
      try appKeychain.deleteAll()
    }

    XCTAssertNil(try appKeychain.readData(account: "tandem-source-credentials"))
    XCTAssertNil(try appKeychain.readData(account: "tandem-source-credential-validation"))
    XCTAssertEqual(try unrelatedKeychain.readData(account: "unrelated"), Data("keep".utf8))
  }

  func testFreshInstallClearsAppKeychainBeforeRecordingInstallationState() throws {
    let suiteName = "InstallStateReconcilerTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    var cleanupCount = 0

    let result = try InstallStateReconciler.reconcile(defaults: defaults, protectedDataAvailable: true) {
      cleanupCount += 1
    }

    XCTAssertEqual(result, .freshInstall)
    XCTAssertEqual(cleanupCount, 1)
    let existing = try InstallStateReconciler.reconcile(defaults: defaults, protectedDataAvailable: false) {
      XCTFail("A locked refresh on an established installation must preserve the Keychain")
    }
    XCTAssertEqual(existing, .existingInstall)
  }

  func testMissingMarkerWhileLockedDefersCleanupAndDoesNotMarkInstallComplete() throws {
    let suite = "InstallStateReconcilerTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    XCTAssertThrowsError(try InstallStateReconciler.reconcile(defaults: defaults, protectedDataAvailable: false) {
      XCTFail("Locked launch must not delete saved credentials or the ledger key")
    }) { error in
      XCTAssertEqual(error as? InstallStateReconciler.ReconciliationError, .protectedDataUnavailable)
    }
    enum CleanupError: Error { case failed }
    XCTAssertThrowsError(try InstallStateReconciler.reconcile(defaults: defaults, protectedDataAvailable: true) {
      throw CleanupError.failed
    }) { error in
      XCTAssertEqual(error as? CleanupError, .failed)
    }
    var cleanupCount = 0
    let unlocked = try InstallStateReconciler.reconcile(defaults: defaults, protectedDataAvailable: true) {
      cleanupCount += 1
    }
    XCTAssertEqual(unlocked, .freshInstall)
    XCTAssertEqual(cleanupCount, 1)
  }
}
