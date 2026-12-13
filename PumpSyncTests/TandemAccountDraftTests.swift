import XCTest
@testable import PumpSync

@MainActor
final class TandemAccountDraftTests: XCTestCase {
  private var persistence: FailingTandemPersistence!
  private var store: TandemCredentialStore!
  private var diagnostics: DiagnosticsLogStore!
  private var defaultsSuite = ""

  override func setUp() async throws {
    persistence = FailingTandemPersistence()
    store = await TandemCredentialStore(keychain: persistence)
    defaultsSuite = "TandemAccountDraft.\(UUID())"
    diagnostics = DiagnosticsLogStore(defaults: try XCTUnwrap(UserDefaults(suiteName: defaultsSuite)))
    try await store.saveValidated(TandemCredentials(username: "pilot@example.com", password: "fixture", region: "eu"))
  }

  override func tearDown() async throws {
    try? persistence.keychain.deleteAll()
    UserDefaults(suiteName: defaultsSuite)?.removePersistentDomain(forName: defaultsSuite)
  }

  func testLoadShowsTheSavedSignInWithoutItsPassword() async {
    let draft = TandemAccountDraft()
    await draft.load(credentialStore: store, diagnostics: diagnostics)
    XCTAssertEqual(draft.username, "pilot@example.com")
    XCTAssertEqual(draft.baselineRegion, .eu)
    XCTAssertEqual(draft.password, "")
    XCTAssertFalse(draft.hasChanges, "A freshly loaded draft can be reloaded without losing anything")
  }

  func testDelayedKeychainReadCannotRepopulateALeftFormOrOverwriteAnEdit() async throws {
    for editing in [false, true] {
      let draft = TandemAccountDraft()
      let barrier = persistence.pauseNextRead()
      let loading = Task { await draft.load(credentialStore: store, diagnostics: diagnostics) }
      try await barrier.waitForRead()
      if editing {
        draft.username = "new"
        draft.password = "typed"
      } else {
        draft.clear()
      }
      barrier.release()
      await loading.value
      XCTAssertEqual(draft.username, editing ? "new" : "")
      XCTAssertEqual(draft.password, editing ? "typed" : "")
      XCTAssertTrue(draft.baselineUsername.isEmpty)
    }
  }

  func testChangedAccountDiscardsTheOlderPasswordAndRefreshesTheSummary() async throws {
    let draft = TandemAccountDraft()
    await draft.load(credentialStore: store, diagnostics: diagnostics)
    draft.edit = .updatePassword
    draft.password = "secret-for-previous-account"
    try await store.saveValidated(.init(username: "replacement", password: "other", region: "us"))
    await draft.load(credentialStore: store, diagnostics: diagnostics)
    XCTAssertEqual(draft.username, "replacement")
    XCTAssertEqual(draft.baselineRegion, .us)
    XCTAssertTrue(draft.password.isEmpty)
    XCTAssertFalse(draft.hasChanges)
    XCTAssertNil(draft.edit)
  }

  func testAnEditInProgressCountsAsChanges() async {
    let draft = TandemAccountDraft()
    await draft.load(credentialStore: store, diagnostics: diagnostics)
    draft.edit = .switchAccount
    XCTAssertTrue(draft.hasChanges)

    let typed = TandemAccountDraft()
    await typed.load(credentialStore: store, diagnostics: diagnostics)
    typed.password = "new"
    XCTAssertTrue(typed.hasChanges, "An entered password is kept through a layout change")

    let renamed = TandemAccountDraft()
    await renamed.load(credentialStore: store, diagnostics: diagnostics)
    renamed.username = "other@example.com"
    XCTAssertTrue(renamed.hasChanges)
  }

  func testLeavingTheFormClearsTheBaselineAndDoesNotReadKeychain() async {
    let draft = TandemAccountDraft()
    await draft.load(credentialStore: store, diagnostics: diagnostics)
    draft.password = "typed"
    draft.edit = .switchAccount
    draft.isShowingPassword = true
    persistence.failReads = true
    draft.clear()
    XCTAssertTrue(store.hasValidatedCredentials, "No Keychain read should have been attempted")
    XCTAssertTrue(diagnostics.entries.isEmpty)
    XCTAssertFalse(draft.hasChanges)
    XCTAssertTrue(draft.username.isEmpty)
    XCTAssertTrue(draft.baselineUsername.isEmpty)
    XCTAssertTrue(draft.password.isEmpty)
    XCTAssertFalse(draft.isShowingPassword)
  }

  func testSetupOffersPasswordResetOnlyForARejectedSignIn() async {
    let draft = TandemAccountDraft()
    let credentials = TandemCredentials(username: "other@example.invalid", password: "fixture", region: "us")
    for failure in [DirectTandemError.credentialsRejected, .unavailable, .serviceUnavailable,
                    .rateLimited(retryAfter: nil), .accessDenied, .noPump] {
      let saved = await draft.validateAndSave(
        credentials, detectingRegion: true, isSetupForm: true,
        dataSource: DirectImportTestSource(.failure(failure)), credentialStore: store, diagnostics: diagnostics)
      XCTAssertFalse(saved)
      XCTAssertEqual(draft.setupError?.suggestsPasswordReset, failure == .credentialsRejected, "\(failure)")
    }
    let savedUsername = try? await store.load()?.username
    XCTAssertEqual(savedUsername, "pilot@example.com")
  }

  func testDiscardCancelsValidationAndRestoresTheSavedSignIn() async {
    let draft = TandemAccountDraft()
    await draft.load(credentialStore: store, diagnostics: diagnostics)
    draft.edit = .switchAccount
    draft.username = "other@example.com"
    draft.password = "new"
    draft.isShowingPassword = true
    var cancelled = false
    var started: CheckedContinuation<Void, Never>?
    draft.validation.start {
      await withCheckedContinuation { started = $0 }
      cancelled = Task.isCancelled
    }
    while started == nil { await Task.yield() }

    draft.discard()
    started?.resume()
    for _ in 0..<10 { await Task.yield() }

    XCTAssertTrue(cancelled)
    XCTAssertFalse(draft.validation.isRunning)
    XCTAssertNil(draft.edit)
    XCTAssertFalse(draft.isShowingPassword)
    XCTAssertEqual(draft.username, "pilot@example.com")
    XCTAssertEqual(draft.password, "")
    XCTAssertFalse(draft.hasChanges)
  }
}
