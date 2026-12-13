import SwiftUI

@main
struct PumpSyncApp: App {
  @State private var services: AppServices
  @Environment(\.scenePhase) private var scenePhase

  init() {
#if DEBUG
    let services = AppLaunchEnvironment.isScreenshotMode ? AppServices.screenshotFixture() : AppServices.live()
#else
    let services = AppServices.live()
#endif
    if services.previewSource == .tandemSource {
      services.backgroundSyncScheduler.register { [coordinator = services.syncCoordinator] lease in
        await coordinator.performBackgroundSync(lease: lease)
      }
    }
    _services = State(initialValue: services)
  }

  var body: some Scene {
    WindowGroup {
      AppView()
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
}
