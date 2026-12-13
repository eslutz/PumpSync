import Foundation

/// A single import can have several owners. A foreground tap owns it until
/// the scene backgrounds, and each awaiting caller owns its own revocable lease.
/// Keep the owners with their task so late cancellation cannot touch a later sync.
@MainActor
final class SyncExecution {
    let id: UUID
    let task: Task<SyncRunOutcome, Never>
    private var buttonLease: SyncExecutionLease?
    private var waiters: [UUID: SyncExecutionLease] = [:]

    init(id: UUID, task: Task<SyncRunOutcome, Never>) {
        self.id = id
        self.task = task
    }

    var hasValidLease: Bool {
        buttonLease?.isValid == true || waiters.values.contains { $0.isValid }
    }

    /// Register synchronously so backgrounding immediately after the tap cannot
    /// miss the lease. Repeated taps share a single foreground owner.
    func retainForForeground() {
        guard !task.isCancelled, buttonLease == nil else { return }
        buttonLease = SyncExecutionLease(kind: .foreground)
    }

    func leaveForeground() {
        buttonLease?.revoke()
        buttonLease = nil
        for lease in waiters.values where lease.kind == .foreground { lease.revoke() }
        cancelIfUnowned()
    }

    func result(for lease: SyncExecutionLease) async -> SyncRunOutcome {
        let waiterID = UUID()
        waiters[waiterID] = lease
        defer { waiters[waiterID] = nil }
        return await withTaskCancellationHandler {
            let result = await task.value
            if Task.isCancelled || result == .canceled { return .canceled }
            guard lease.isValid else {
                return lease.kind == .foreground ? .canceled : .deferred(.executionLeaseExpired)
            }
            return result
        } onCancel: {
            lease.revoke()
            Task { @MainActor [weak self] in self?.cancelIfUnowned() }
        }
    }

    private func cancelIfUnowned() {
        if !hasValidLease { task.cancel() }
    }
}
