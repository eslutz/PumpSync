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
    store = TandemCredentialStore(keychain: persistence)
    defaultsSuite = "TandemAccountDraft.\(UUID())"
    diagnostics = DiagnosticsLogStore(defaults: try XCTUnwrap(UserDefaults(suiteName: defaultsSuite)))
    try store.saveValidated(TandemCredentials(username: "pilot@example.com", password: "fixture", region: "eu"))
  }

  override func tearDown() async throws {
    try? persistence.keychain.deleteAll()
    UserDefaults(suiteName: defaultsSuite)?.removePersistentDomain(forName: defaultsSuite)
  }

  func testLoadShowsTheSavedSignInWithoutItsPassword() {
    let draft = TandemAccountDraft()
    draft.load(credentialStore: store, diagnostics: diagnostics)
    XCTAssertEqual(draft.username, "pilot@example.com")
    XCTAssertEqual(draft.baselineRegion, .eu)
    XCTAssertEqual(draft.password, "")
    XCTAssertFalse(draft.hasChanges, "A freshly loaded draft can be reloaded without losing anything")
  }

  func testAnEditInProgressCountsAsChanges() {
    let draft = TandemAccountDraft()
    draft.load(credentialStore: store, diagnostics: diagnostics)
    draft.edit = .switchAccount
    XCTAssertTrue(draft.hasChanges)

    let typed = TandemAccountDraft()
    typed.load(credentialStore: store, diagnostics: diagnostics)
    typed.password = "new"
    XCTAssertTrue(typed.hasChanges, "An entered password is kept through a layout change")

    let renamed = TandemAccountDraft()
    renamed.load(credentialStore: store, diagnostics: diagnostics)
    renamed.username = "other@example.com"
    XCTAssertTrue(renamed.hasChanges)
  }

  func testLeavingTheFormClearsTheBaselineAndDoesNotReadKeychain() {
    let draft = TandemAccountDraft()
    draft.load(credentialStore: store, diagnostics: diagnostics)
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
    XCTAssertEqual(try store.load()?.username, "pilot@example.com")
  }

  func testDiscardCancelsValidationAndRestoresTheSavedSignIn() async {
    let draft = TandemAccountDraft()
    draft.load(credentialStore: store, diagnostics: diagnostics)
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

    draft.discard(credentialStore: store, diagnostics: diagnostics)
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
