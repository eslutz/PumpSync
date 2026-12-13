import AppIntents

struct OpenPumpSyncIntent: AppIntent {
  static let title: LocalizedStringResource = "Open PumpSync"
  static let description = IntentDescription("Opens PumpSync.")
  static let supportedModes: IntentModes = .foreground(.immediate)
  // Resuming the app can reveal history. Unlock this device even if the
  // request came from an authenticated device such as a watch.
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

  @MainActor
  func perform() async throws -> some IntentResult {
    .result()
  }
}

struct PumpSyncShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: OpenPumpSyncIntent(),
      phrases: [
        "Open \(.applicationName)",
        "Launch \(.applicationName)"
      ],
      shortTitle: "Open PumpSync",
      systemImageName: "arrow.triangle.2.circlepath"
    )
  }
}
