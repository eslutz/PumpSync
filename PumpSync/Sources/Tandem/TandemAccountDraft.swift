import SwiftUI

/// What the Tandem account form shows and holds: the entered sign-in, its saved baseline, and any validation running.
///
/// Settings keeps one draft for its account page, so resizing across the split-view breakpoint, which rebuilds the
/// page in another container, keeps an edit in progress. Settings discards it when the page is left.
@MainActor @Observable
final class TandemAccountDraft {
  enum Edit {
    case updatePassword, reconnect, switchAccount, setup

    var usesSavedEmail: Bool { self == .updatePassword || self == .reconnect }
  }

  var username = ""
  var password = ""
  var alert: CredentialAlert?
  var isShowingPassword = false
  var baselineUsername = ""
  var baselineRegion = TandemRegion.us
  var edit: Edit?
  var setupError: SetupError?
  @ObservationIgnored let validation = CredentialValidationLifetime()

  /// Something entered or running that reloading from the saved sign-in would lose.
  var hasChanges: Bool {
    edit != nil || validation.isRunning || !password.isEmpty || username != baselineUsername
  }

  /// Leaving the page must not fetch a fresh copy of the sign-in.
  func clear() {
    validation.cancel()
    username = ""
    baselineUsername = ""
    baselineRegion = .us
    password = ""
    isShowingPassword = false
    edit = nil
    alert = nil
    setupError = nil
  }

  /// Cancel within the account page returns to the current saved summary.
  func discard(credentialStore: TandemCredentialStore, diagnostics: DiagnosticsLogStore) {
    clear()
    load(credentialStore: credentialStore, diagnostics: diagnostics)
  }

  func load(credentialStore: TandemCredentialStore, diagnostics: DiagnosticsLogStore) {
    password = ""
    isShowingPassword = false
    username = ""
    baselineUsername = ""
    baselineRegion = .us
    do {
      guard let credentials = try credentialStore.load() else { return }
      // The password is intentionally not loaded into view state: doing so
      // put the plaintext password one tap ("Show password") away from
      // anyone with momentary access to an unlocked device. The entered
      // password validates the current Tandem login, not the saved password.
      username = credentials.username
      baselineUsername = credentials.username
      baselineRegion = TandemRegion(rawValue: credentials.region) ?? .us
    } catch {
      diagnostics.record(error: error, source: .credential, title: "Credentials unavailable")
    }
  }

  /// Validate without publishing a new sign-in if this edit is cancelled or
  /// the owner changes while the regional request is in flight.
  func validateAndSave(_ entered: TandemCredentials, detectingRegion: Bool, isSetupForm: Bool,
                       dataSource: any TandemDataSource, credentialStore: TandemCredentialStore,
                       diagnostics: DiagnosticsLogStore) async -> Bool {
    guard !Task.isCancelled, credentialStore.ownershipAvailable else { return false }
    let revision = credentialStore.revision
    do {
      // New accounts find their region. Reconnecting and updating the saved password validate the existing account.
      let credentials: TandemCredentials
      if detectingRegion {
        credentials = try await dataSource.connect(
          entered, regions: TandemRegion.detectionOrder(deviceRegion: Locale.current.region?.identifier), timeZone: .current)
      } else {
        try await dataSource.validate(entered, timeZone: .current)
        credentials = entered
      }
      try Task.checkCancellation()
      guard revision == credentialStore.revision else { throw CredentialSaveError.changed }
      try credentialStore.saveValidated(credentials, replacing: revision)
      edit = nil
      username = credentials.username
      baselineUsername = credentials.username
      baselineRegion = TandemRegion(rawValue: credentials.region) ?? .us
      password = ""
      isShowingPassword = false
      alert = nil
      setupError = nil
      diagnostics.record(source: .credential, title: "Tandem account validated")
      return true
    } catch {
      guard !Task.isCancelled else { return false }
      if revision != credentialStore.revision || error is CredentialSaveError {
        discard(credentialStore: credentialStore, diagnostics: diagnostics)
        return false
      }
      isShowingPassword = false
      let message = (error as? DirectTandemError)?.localizedDescription ?? "The sign-in could not be saved on this device. Try again."
      diagnostics.record(source: .credential, severity: .warning, title: "Tandem account setup failed")
      if isSetupForm {
        setupError = error as? DirectTandemError == .credentialsRejected
          ? SetupError(title: String(localized: "Tandem didn’t accept this sign-in"),
                       message: String(localized: "Check the email and password you use for Tandem Source."),
                       suggestsPasswordReset: true)
          : SetupError(title: String(localized: "Couldn’t connect to Tandem"), message: message)
      } else {
        alert = CredentialAlert(title: "Account setup failed", message: message)
      }
      return false
    }
  }
}

struct SetupError: Equatable {
  let title: String
  let message: String
  var suggestsPasswordReset = false
}

struct CredentialAlert: Identifiable {
  let id = UUID()
  let title: String
  let message: String
}

extension EnvironmentValues {
  /// The Settings account page's draft; nil elsewhere, where the form keeps its own.
  @Entry var tandemAccountDraft: TandemAccountDraft?
}
