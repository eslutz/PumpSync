import BackgroundTasks
import Foundation
import Synchronization

enum BackgroundExecutionOutcome: Equatable {
  case completed(Bool)
  case cancelled
  case timedOut
}

enum BackgroundExecutionDeadline {
  static func run(
    timeout: Duration,
    lease: SyncExecutionLease? = nil,
    operation: @escaping @Sendable () async -> Bool
  ) async -> BackgroundExecutionOutcome {
    let workTaskBox = Mutex<Task<Void, Never>?>(nil)
    let finishBox = Mutex<(@Sendable (BackgroundExecutionOutcome) -> Void)?>(nil)

    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let completed = Mutex(false)
        let timeoutTaskBox = Mutex<Task<Void, Never>?>(nil)
        let finish: @Sendable (BackgroundExecutionOutcome) -> Void = { outcome in
          let shouldFinish = completed.withLock { completed in
            guard !completed else { return false }
            completed = true
            return true
          }
          guard shouldFinish else { return }
          // Claim the ending reason before revoking the lease or cancelling
          // work: either can make the operation return false immediately.
          lease?.revoke()
          let timeoutTask = timeoutTaskBox.withLock { task in
            let pending = task
            task = nil
            return pending
          }
          let work = workTaskBox.withLock { task in
            let pending = task
            task = nil
            return pending
          }
          finishBox.withLock { $0 = nil }
          timeoutTask?.cancel()
          switch outcome {
          case .completed: break
          case .cancelled, .timedOut: work?.cancel()
          }
          continuation.resume(returning: outcome)
        }

        finishBox.withLock { $0 = finish }
        if Task.isCancelled {
          finish(.cancelled)
          return
        }

        let work = Task {
          guard !Task.isCancelled else { return }
          finish(.completed(await operation()))
        }
        workTaskBox.withLock { $0 = work }

        // Cancellation can race task installation. If it already finished the
        // continuation, do not leave a newly created operation running.
        let shouldCancelWork = completed.withLock { $0 }
        if shouldCancelWork {
          workTaskBox.withLock { $0 = nil }
          work.cancel()
          return
        }

        let timeoutTask = Task {
          do {
            try await Task.sleep(for: timeout)
          } catch {
            return
          }
          finish(.timedOut)
        }
        timeoutTaskBox.withLock { $0 = timeoutTask }
        if completed.withLock({ $0 }) {
          timeoutTaskBox.withLock { $0 = nil }
          timeoutTask.cancel()
        }
      }
    } onCancel: {
      let finish = finishBox.withLock { $0 }
      finish?(.cancelled)
      // Cancellation can arrive before the continuation installs finish.
      lease?.revoke()
    }
  }
}

protocol BackgroundRefreshTask: AnyObject {
  func installExpirationHandler(_ handler: @escaping @Sendable () -> Void)
  func setTaskCompleted(success: Bool)
}

extension BGTask: BackgroundRefreshTask {
  func installExpirationHandler(_ handler: @escaping @Sendable () -> Void) {
    expirationHandler = handler
  }
}

@MainActor
final class BackgroundSyncScheduler {
  private let identifier: String
  private var isRegistered = false
  private let client: any BackgroundRefreshClient
  private let shouldSchedule: () -> Bool
  private var latestTrigger: String?
  private var updatingSchedule: Task<Void, Never>?
  private let onScheduleFailure: (@Sendable (any Error) -> Void)?
  private let onEvent: (@Sendable (String, String?) -> Void)?
  private let executionTimeout: Duration
  private var backgroundRefreshStatusObserver: NSObjectProtocol?

  init(
    identifier: String,
    shouldSchedule: @escaping () -> Bool,
    client: any BackgroundRefreshClient = SystemBackgroundRefreshClient(),
    executionTimeout: Duration = .seconds(30),
    onScheduleFailure: (@Sendable (any Error) -> Void)? = nil,
    onEvent: (@Sendable (String, String?) -> Void)? = nil
  ) {
    self.identifier = identifier
    self.shouldSchedule = shouldSchedule
    self.client = client
    self.executionTimeout = executionTimeout
    self.onScheduleFailure = onScheduleFailure
    self.onEvent = onEvent
  }

  func register(handler: @escaping @Sendable (SyncExecutionLease) async -> Bool) {
    guard !isRegistered else {
      return
    }

    observeBackgroundRefreshStatusChanges()
    let onEvent = onEvent
    let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
      guard let self else {
        task.setTaskCompleted(success: false)
        return
      }

      onEvent?("Background sync task started", Self.runtimeContext(phase: "taskCallback"))
      self.handle(task: task, handler: handler)
    }
    isRegistered = registered
    onEvent?(
      registered ? "Background sync task registered" : "Background sync task registration failed",
      Self.runtimeContext(phase: "registration")
    )
  }

  /// Coalesce launch, eligibility, and scene notifications. A change that
  /// arrives during submission still gets a turn after that submission ends.
  @discardableResult
  func updateSchedule(trigger: String) -> Task<Void, Never> {
    latestTrigger = trigger
    if let updatingSchedule { return updatingSchedule }
    let work = Task { [weak self] in
      guard let self else { return }
      defer { updatingSchedule = nil }
      while let trigger = latestTrigger {
        latestTrigger = nil
        await reconcileSchedule(trigger: trigger)
      }
    }
    updatingSchedule = work
    return work
  }

  private func reconcileSchedule(trigger: String) async {
    let matching = await client.pending().filter { $0.identifier == identifier }
    guard shouldSchedule() else {
      if !matching.isEmpty { await client.cancel(identifier: identifier) }
      return
    }

    let runtimeContext = Self.runtimeContext(phase: trigger)
    if matching.contains(where: { $0.earliestBeginDate == nil }) {
      onEvent?("Background sync task already scheduled", BackgroundSyncDiagnostics.pendingRequestsContext(
        runtimeContext: runtimeContext, trigger: trigger, requests: matching.map(\.diagnosticDescription)))
      return
    }

    do {
      // Replaces an older request with an explicit delay. iOS decides when
      // to run the refresh. The coordinator still enforces the freshness check.
      try await client.submit(identifier: identifier)
      guard shouldSchedule() else {
        await client.cancel(identifier: identifier)
        return
      }
      let request = PendingRefresh(identifier: identifier, earliestBeginDate: nil)
      onEvent?("Background sync task scheduled", "\(runtimeContext) trigger=\(trigger) \(request.diagnosticDescription)")
      let pending = await client.pending().filter { $0.identifier == identifier }
      onEvent?("Background sync pending state checked", BackgroundSyncDiagnostics.pendingRequestsContext(
        runtimeContext: Self.runtimeContext(phase: "postSubmit"), trigger: trigger,
        requests: pending.map(\.diagnosticDescription)))
    } catch {
      onScheduleFailure?(error)
    }
  }

  @discardableResult
  func handle(task: sending any BackgroundRefreshTask,
              handler: @escaping @Sendable (SyncExecutionLease) async -> Bool) -> Task<Void, Never> {
    updateSchedule(trigger: "taskLaunch")

    let onEvent = onEvent
    let startedAt = Date()
    let executionTimeout = executionTimeout
    let budget = Double(executionTimeout.components.seconds) + Double(executionTimeout.components.attoseconds) / 1e18
    let lease = SyncExecutionLease(kind: .background, deadline: startedAt.addingTimeInterval(budget))

    // Expiration can arrive before the worker exists. Revoke permission
    // immediately, then cancel the worker if registration has finished.
    let cancellation = Mutex<(@Sendable () -> Void)?>(nil)
    task.installExpirationHandler {
      lease.revoke()
      let cancel = cancellation.withLock { $0 }
      cancel?()
      let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1_000)
      onEvent?("Background sync task expired", "build=\(BackgroundSyncDiagnostics.buildNumber) elapsedMs=\(elapsedMs)")
    }

    // Only the winner of the race between expiration and normal completion
    // can take the task. Release the lock before notifying the system.
    let pending = Mutex<(any BackgroundRefreshTask)?>(task)
    let complete: @Sendable (Bool, Bool) -> Void = { success, cancelled in
      let finished = pending.withLock { task -> sending (any BackgroundRefreshTask)? in
        defer { task = nil }
        return task
      }
      guard let finished else { return }
      let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1_000)
      onEvent?(
        success ? "Background sync task completed" : "Background sync task failed",
        "build=\(BackgroundSyncDiagnostics.buildNumber) elapsedMs=\(elapsedMs) cancelled=\(cancelled)"
      )
      finished.setTaskCompleted(success: success)
    }

    let work = Task { @MainActor in
      let outcome = await BackgroundExecutionDeadline.run(timeout: executionTimeout, lease: lease) {
        await handler(lease)
      }
      lease.revoke()
      let cancelled = Task.isCancelled
      switch outcome {
      case .completed(let succeeded):
        complete(succeeded && !cancelled, cancelled)
      case .cancelled:
        complete(false, true)
      case .timedOut:
        let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1_000)
        onEvent?(
          "Background sync task deferred",
          "build=\(BackgroundSyncDiagnostics.buildNumber) reason=executionBudget elapsedMs=\(elapsedMs)"
        )
        complete(false, true)
      }
    }

    let cancel: @Sendable () -> Void = {
      work.cancel()
      complete(false, true)
    }
    cancellation.withLock { $0 = cancel }
    // The main-actor worker cannot start until this method returns.
    if !lease.isValid { cancel() }
    return work
  }

  private func observeBackgroundRefreshStatusChanges() {
    guard backgroundRefreshStatusObserver == nil else { return }
    let onEvent = onEvent
    backgroundRefreshStatusObserver = NotificationCenter.default.addObserver(
      forName: AppSystemServices.backgroundRefreshStatusDidChange,
      object: nil,
      queue: .main
    ) { _ in
      Task { @MainActor in
        onEvent?(
          "Background refresh status changed",
          Self.runtimeContext(phase: "statusChanged")
        )
      }
    }
  }

  private static func runtimeContext(phase: String) -> String {
    return BackgroundSyncDiagnostics.schedulingContext(
      buildNumber: BackgroundSyncDiagnostics.buildNumber,
      phase: phase,
      refreshStatus: AppSystemServices.backgroundRefreshAvailability,
      isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled
    )
  }
}
