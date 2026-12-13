import Foundation

enum InstallStateReconciliationResult: Equatable {
  case freshInstall
  case existingInstall
}

enum InstallStateReconciler {
  enum ReconciliationError: Error { case protectedDataUnavailable }

  private static let installMarker = "direct.install.present"

  static func reconcile(
    defaults: UserDefaults = .standard,
    protectedDataAvailable: Bool,
    clearKeychain: () throws -> Void
  ) throws -> InstallStateReconciliationResult {
    // Existing installs can use AfterFirstUnlock items during a locked refresh.
    // A missing marker alone must never authorize deletion while locked.
    if defaults.bool(forKey: installMarker) { return .existingInstall }
    guard protectedDataAvailable else { throw ReconciliationError.protectedDataUnavailable }
    try clearKeychain()
    defaults.set(true, forKey: installMarker)
    return .freshInstall
  }
}
