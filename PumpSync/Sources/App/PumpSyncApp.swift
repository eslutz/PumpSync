import SwiftUI

@main
struct PumpSyncApp: App {
  @State private var services: AppServices?
  @Environment(\.scenePhase) private var scenePhase

  init() {
#if DEBUG
    if AppLaunchEnvironment.isScreenshotMode { return }
#endif
    let live = AppServices.live()
    live.backgroundSyncScheduler.register { [coordinator = live.syncCoordinator] lease in
      await coordinator.performBackgroundSync(lease: lease)
    }
    _services = State(initialValue: live)
  }

  var body: some Scene {
    WindowGroup {
      if let services {
        root(services)
      } else {
#if DEBUG
        ProgressView().task { services = await AppServices.screenshotFixture() }
#endif
      }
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
    .onChange(of: services.syncCoordinator.shouldScheduleBackgroundRefresh) { _, _ in
      if services.previewSource == .tandemSource {
        services.backgroundSyncScheduler.updateSchedule(trigger: "eligibilityChanged")
      }
    }
    .onChange(of: scenePhase, initial: true) { _, phase in
      services.foregroundRecovery.setScenePhase(phase)
      if phase == .background, services.previewSource == .tandemSource {
        services.backgroundSyncScheduler.updateSchedule(trigger: "appBackground")
      }
    }
  }
}
