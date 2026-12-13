import SwiftUI

@main
struct PumpSyncApp: App {
  @State private var startup: AppStartup
  @Environment(\.scenePhase) private var scenePhase

  init() {
#if DEBUG
    if AppLaunchEnvironment.isScreenshotMode {
      _startup = State(initialValue: AppStartup { scheduler in
        try await AppServices.screenshotFixture(scheduler: scheduler)
      })
      return
    }
#endif
    let live = AppStartup()
    live.register()
    _startup = State(initialValue: live)
  }

  var body: some Scene {
    WindowGroup {
      if let services = startup.services {
        root(services)
      } else {
        launchScreen
          .task(id: scenePhase) {
            if scenePhase == .active, startup.issue != .cannotVerify {
              await startup.prepare()
            }
          }
      }
    }
  }

  @ViewBuilder
  private var launchScreen: some View {
    if let issue = startup.issue {
      SavedSettingsUnavailableView(startup: startup, issue: issue)
    } else {
      ProgressView("Checking saved settings…")
    }
  }

  private func root(_ services: AppServices) -> some View {
    Group {
      if services.credentialStore.hasLoadedStatus {
        AppView()
      } else {
        ProgressView("Checking saved sign-in…")
      }
    }
    .environment(services)
    .defaultAppStorage(services.preferences)
    .onDisappear {
      if !services.appRecords.isAvailable {
        services.foregroundRecovery.setScenePhase(.background)
        if services.previewSource == .tandemSource {
          startup.scheduler.updateSchedule(trigger: "settingsUnavailable")
        }
      }
    }
    .onChange(of: services.syncCoordinator.shouldScheduleBackgroundRefresh) { _, _ in
      if services.previewSource == .tandemSource {
        startup.scheduler.updateSchedule(trigger: "eligibilityChanged")
      }
    }
    .onChange(of: scenePhase, initial: true) { _, phase in
      services.foregroundRecovery.setScenePhase(phase)
      if phase == .background, services.previewSource == .tandemSource {
        startup.scheduler.updateSchedule(trigger: "appBackground")
      }
    }
  }
}

private struct SavedSettingsUnavailableView: View {
  let startup: AppStartup
  let issue: AppStartup.Issue
  @State private var isChecking = false

  private var message: LocalizedStringKey {
    switch issue {
    case .cannotVerify: "PumpSync couldn’t verify your settings. Syncing is paused. Contact support before reinstalling."
    case .unavailable: "Unlock this device and check again. If this continues, contact support."
    }
  }

  var body: some View {
    RecoveryView(title: "Saved data unavailable", message: message) {
      Button("Check again") { isChecking = true }
        .disabled(isChecking)
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(Color("ProminentActionColor"))
        .task(id: isChecking) {
          guard isChecking else { return }
          await startup.prepare()
          isChecking = false
          if !Task.isCancelled, startup.issue != nil {
            AccessibilityNotification.Announcement(String(localized: "Saved data is still unavailable.")).post()
          }
        }
      Link(destination: AppConstants.supportURL) {
        Text("PumpSync support")
          .foregroundStyle(Color.accentColor)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
      }
    }
  }
}
