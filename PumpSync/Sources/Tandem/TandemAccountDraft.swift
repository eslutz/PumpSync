import SwiftUI

/// What the Tandem account form shows and holds: the entered sign-in, its saved baseline, and any validation running.
///
/// Settings keeps one draft for its account page, so resizing across the split-view breakpoint, which rebuilds the
/// page in another container, keeps an edit in progress. Settings discards it when the page is left.
@MainActor @Observable
final class TandemAccountDraft: RedactedValue {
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
  private var baselineRevision: Int?
  var edit: Edit?
  var setupError: SetupError?
  @ObservationIgnored let validation = CredentialValidationLifetime()
  @ObservationIgnored private var generation = 0

  /// Something entered or running that reloading from the saved sign-in would lose.
  var hasChanges: Bool {
    edit != nil || validation.isRunning || !password.isEmpty || username != baselineUsername
  }

  /// Leaving the page must not fetch a fresh copy of the sign-in.
  func clear() {
    generation &+= 1
    validation.cancel()
    username = ""
    baselineUsername = ""
    baselineRegion = .us
    baselineRevision = nil
    password = ""
    isShowingPassword = false
    edit = nil
    alert = nil
    setupError = nil
  }

  /// Cancel within the account page returns to the current saved summary.
  func discard() {
    let saved = (baselineUsername, baselineRegion, baselineRevision)
    clear()
    (baselineUsername, baselineRegion, baselineRevision) = saved
    username = baselineUsername
  }

  func load(credentialStore: TandemCredentialStore, diagnostics: DiagnosticsLogStore) async {
    guard !Task.isCancelled, !validation.isRunning else { return }
    let revision = credentialStore.revision
    if let baselineRevision, baselineRevision != revision { clear() }
    guard !hasChanges, baselineRevision != revision else { return }
    guard credentialStore.hasStoredCredentials else {
      clear()
      baselineRevision = revision
      return
    }
    let current = generation
    do {
      let credentials = try await credentialStore.load()
      // A resize, navigation or user edit may have occurred during the read.
      guard current == generation, !Task.isCancelled, !hasChanges, let credentials,
            revision == credentialStore.revision else { return }
      // The password is intentionally not loaded into view state: doing so
      // put the plaintext password one tap ("Show password") away from
      // anyone with momentary access to an unlocked device. The entered
      // password validates the current Tandem login, not the saved password.
      username = credentials.username
      baselineUsername = credentials.username
      baselineRegion = TandemRegion(rawValue: credentials.region) ?? .us
      baselineRevision = credentialStore.revision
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
    if let baselineRevision, revision != baselineRevision {
      clear()
      return false
    }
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
      try await credentialStore.saveValidated(credentials, replacing: revision)
      guard !Task.isCancelled else { return false }
      edit = nil
      username = credentials.username
      baselineUsername = credentials.username
      baselineRegion = TandemRegion(rawValue: credentials.region) ?? .us
      baselineRevision = credentialStore.revision
      password = ""
      isShowingPassword = false
      alert = nil
      setupError = nil
      diagnostics.record(source: .credential, title: "Tandem account validated")
      return true
    } catch {
      guard !Task.isCancelled else { return false }
      if revision != credentialStore.revision || error is CredentialSaveError {
        clear()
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
