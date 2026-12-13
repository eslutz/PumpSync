import Foundation
import Observation

/// Register the background handler synchronously. Foreground launch and a
/// cold background wake then share one Keychain read and one migration.
@MainActor
@Observable
final class AppStartup {
    enum Issue {
        case unavailable, cannotVerify
    }

    typealias Loader = @MainActor (BackgroundSyncScheduler) async throws -> AppServices

    private let load: Loader
    private let client: any BackgroundRefreshClient
    private var opened: AppServices?
    private var openingIssue: Issue?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var pendingEvents: [(String, String?)] = []
    @ObservationIgnored private var registered = false

    var services: AppServices? {
        guard let opened, opened.appRecords.isAvailable else { return nil }
        return opened
    }

    var issue: Issue? {
        opened?.appRecords.isAvailable == false ? .cannotVerify : openingIssue
    }

    @ObservationIgnored lazy var scheduler = BackgroundSyncScheduler(
        identifier: AppConstants.backgroundTaskIdentifier,
        shouldSchedule: { [weak self] in
            guard let self else { return false }
            // Only an actual background wake requests a replacement before
            // setup loads. Preserve that wake across a transient Keychain lock.
            return services?.syncCoordinator.shouldScheduleBackgroundRefresh ?? (issue != .cannotVerify)
        },
        client: client,
        onScheduleFailure: { [weak self] error in
            Task { @MainActor in
                self?.services?.diagnosticsLogStore.record(error: error, source: .sync, title: "Background scheduling failed")
            }
        },
        onEvent: { [weak self] event, message in
            Task { @MainActor in self?.record(event, message: message) }
        }
    )

    init(client: any BackgroundRefreshClient = SystemBackgroundRefreshClient(), load: @escaping Loader = AppServices.live) {
        self.client = client
        self.load = load
    }

    func register() {
        registered = true
        scheduler.register { [weak self] lease in
            guard let self else { return false }
            return await self.performBackgroundSync(lease)
        }
    }

    func prepare() async {
        guard services == nil else { return }
        if let opening {
            await opening.value
            return
        }
        let task = Task { @MainActor in
            defer { opening = nil }
            do {
                let loaded = try await load(scheduler)
                guard loaded.appRecords.isAvailable else { throw ProtectedAppRecords.Failure.cannotVerify }
                opened = loaded
                openingIssue = nil
                for (event, message) in pendingEvents { record(event, message: message) }
                pendingEvents.removeAll()
            } catch InstallStateReconciler.ReconciliationError.protectedDataUnavailable {
                openingIssue = .unavailable
            } catch let error as KeychainStoreError where error.canRetryAfterUnlock {
                openingIssue = .unavailable
            } catch {
                openingIssue = .cannotVerify
                if registered { scheduler.updateSchedule(trigger: "settingsUnavailable") }
            }
        }
        opening = task
        await task.value
    }

    func performBackgroundSync(_ lease: SyncExecutionLease) async -> Bool {
        guard lease.isValid, !Task.isCancelled else { return false }
        await prepare()
        defer { scheduler.updateSchedule(trigger: "taskFinished") }
        guard let services, lease.isValid, !Task.isCancelled else { return false }
        let success = await services.syncCoordinator.performBackgroundSync(lease: lease)
        return success && services.appRecords.isAvailable
    }

    private func record(_ event: String, message: String?) {
        if let services {
            services.diagnosticsLogStore.record(source: .sync, title: event, message: message)
        } else if pendingEvents.count < 16 {
            pendingEvents.append((event, message))
        }
    }
}
