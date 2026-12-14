import BackgroundTasks
import Foundation

/// Only value types cross from the system scheduler to the main actor.
struct PendingRefresh: Sendable, Equatable {
    let identifier: String
    let earliestBeginDate: Date?

    var diagnosticDescription: String {
        BackgroundSyncDiagnostics.pendingRequestDescription(identifier: identifier, earliestBeginDate: earliestBeginDate)
    }
}

protocol BackgroundRefreshClient: Sendable {
    func pending() async -> [PendingRefresh]
    func submit(identifier: String) async throws
    func cancel(identifier: String) async
}

struct SystemBackgroundRefreshClient: BackgroundRefreshClient {
    @concurrent
    func pending() async -> [PendingRefresh] {
        await BGTaskScheduler.shared.pendingTaskRequests().map {
            PendingRefresh(identifier: $0.identifier, earliestBeginDate: $0.earliestBeginDate)
        }
    }

    // Submission may block, and on iOS 27 errors can arrive asynchronously.
    @concurrent
    func submit(identifier: String) async throws {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        if #available(iOS 27, *) {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } else {
            try BGTaskScheduler.shared.submit(request)
        }
    }

    @concurrent
    func cancel(identifier: String) async {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
}
