import SwiftUI

/// A locked Keychain must not look like an empty account or a rejected password.
struct TandemSignInUnavailableView: View {
  @Environment(AppServices.self) private var services
  @State private var confirmingRemoval = false
  @State private var removalFailed = false
  @State private var isChecking = false
  let issue: TandemCredentialStore.ReadIssue

  private var message: LocalizedStringKey {
    switch issue {
    case .unavailable: "PumpSync can’t access Keychain. Unlock this device and check again."
    case .invalidRecord: "PumpSync can’t read the saved sign-in. You can remove it and connect your account again."
    }
  }

  var body: some View {
    ContentUnavailableView {
      Label("Tandem sign-in unavailable", systemImage: "lock.fill")
    } description: {
      Text(message).foregroundStyle(Color.secondaryText)
    } actions: {
      Button("Check again") { isChecking = true }
      .disabled(isChecking || services.credentialStore.isUpdating)
      .task(id: isChecking) {
        guard isChecking else { return }
        await services.credentialStore.refreshStatus()
        isChecking = false
        if services.credentialStore.ownershipAvailable {
          services.foregroundRecovery.retryConnection()
        } else if !Task.isCancelled {
          AccessibilityNotification.Announcement(String(localized: "Tandem sign-in is still unavailable.")).post()
        }
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
      .tint(Color("ProminentActionColor"))
      .accessibilityIdentifier("RetryKeychainRead")
      if issue == .invalidRecord {
        Button(role: .destructive) {
          confirmingRemoval = true
        } label: {
          Text("Remove unreadable sign-in")
            .foregroundStyle(Color("DestructiveActionColor"))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(isChecking || services.credentialStore.isUpdating || services.syncCoordinator.hasActiveSyncExecution)
        .accessibilityIdentifier("RemoveInvalidSignIn")
      }
    }
    .alert("Remove saved sign-in?", isPresented: $confirmingRemoval) {
      Button("Cancel", role: .cancel) {}
      Button("Remove", role: .destructive) { Task { await removeInvalidSignIn() } }
    } message: {
      Text("This clears the saved sign-in and resets setup on this device. Records already in Apple Health will stay there.")
    }
    .alert("Couldn’t remove sign-in", isPresented: $removalFailed) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Check that your device is unlocked and try again.")
    }
  }

  private func removeInvalidSignIn() async {
    guard !services.syncCoordinator.hasActiveSyncExecution else { return }
    do {
      try await services.credentialStore.removeInvalidRecord()
    } catch {
      removalFailed = true
      services.diagnosticsLogStore.record(error: error, source: .credential, title: "Credentials removal failed")
    }
  }
}
