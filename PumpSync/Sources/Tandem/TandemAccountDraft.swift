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

  /// Cancels validation, clears what was entered and shows the saved sign-in again.
  func discard(credentialStore: TandemCredentialStore, diagnostics: DiagnosticsLogStore) {
    validation.cancel()
    password = ""
    isShowingPassword = false
    load(credentialStore: credentialStore, diagnostics: diagnostics)
    edit = nil
    alert = nil
    setupError = nil
  }

  func load(credentialStore: TandemCredentialStore, diagnostics: DiagnosticsLogStore) {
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
      diagnostics.record(source: .credential, severity: .error, title: "Credentials unavailable",
                         message: error.localizedDescription)
    }
  }
}

extension EnvironmentValues {
  /// The Settings account page's draft; nil elsewhere, where the form keeps its own.
  @Entry var tandemAccountDraft: TandemAccountDraft?
}
