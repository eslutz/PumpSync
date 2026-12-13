import Synchronization
import XCTest
@testable import PumpSync

@MainActor
final class BackgroundSyncSchedulerTests: XCTestCase {
    private let identifier = "fixture.refresh"
    private let other = PendingRefresh(identifier: "other", earliestBeginDate: nil)

    func testCompletedRefreshReportsOneResultEvenIfExpirationArrivesLate() async throws {
        let scheduler = BackgroundSyncScheduler(identifier: identifier, shouldSchedule: { false }, client: RefreshClientStub())
        for result in [true, false] {
            let task = RefreshTaskStub()
            let work = scheduler.handle(task: task) { _ in result }
            let expire = try XCTUnwrap(task.expire)
            await work.value
            expire()
            XCTAssertEqual(task.results, [result])
        }
    }

    func testExpirationDuringRegistrationCannotStartWorkOrLoseCompletion() async {
        let scheduler = BackgroundSyncScheduler(identifier: identifier, shouldSchedule: { false }, client: RefreshClientStub())
        let task = RefreshTaskStub(expiresImmediately: true)
        let started = Mutex(false)
        let work = scheduler.handle(task: task) { _ in
            started.withLock { $0 = true }
            return true
        }
        XCTAssertEqual(task.results, [false])
        await work.value
        XCTAssertFalse(started.withLock { $0 })
        XCTAssertEqual(task.results, [false])
    }

    func testExpirationRevokesActiveLeaseAndFinishesBeforeAStalledRequestCanSucceed() async throws {
        let scheduler = BackgroundSyncScheduler(identifier: identifier, shouldSchedule: { false }, client: RefreshClientStub())
        let task = RefreshTaskStub()
        let active = Mutex<SyncExecutionLease?>(nil)
        let work = scheduler.handle(task: task) { lease in
            active.withLock { $0 = lease }
            try? await Task.sleep(for: .seconds(10))
            return true
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while active.withLock({ $0 == nil }), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
        let lease = try XCTUnwrap(active.withLock { $0 })
        XCTAssertTrue(lease.isValid)
        let expire = try XCTUnwrap(task.expire)
        await Task.detached { expire() }.value
        XCTAssertFalse(lease.isValid)
        await work.value
        XCTAssertEqual(task.results, [false])
    }

    func testLocalExecutionBudgetEndsTheSystemTaskOnce() async throws {
        let scheduler = BackgroundSyncScheduler(
            identifier: identifier, shouldSchedule: { false },
            client: RefreshClientStub(), executionTimeout: .milliseconds(20))
        let task = RefreshTaskStub()
        let work = scheduler.handle(task: task) { _ in
            try? await Task.sleep(for: .seconds(10))
            return true
        }
        let expire = try XCTUnwrap(task.expire)
        await work.value
        expire()
        XCTAssertEqual(task.results, [false])
    }

    func testNoRefreshDuringSetupAndOnlyOwnRequestIsCancelledAtDisconnect() async {
        let client = RefreshClientStub()
        let scheduler = BackgroundSyncScheduler(identifier: identifier, shouldSchedule: { false }, client: client)
        client.requests = [other]
        await scheduler.updateSchedule(trigger: "setup").value
        XCTAssertTrue(client.submissions.isEmpty)
        XCTAssertTrue(client.cancellations.isEmpty)
        client.requests.append(.init(identifier: identifier, earliestBeginDate: nil))
        await scheduler.updateSchedule(trigger: "disconnect").value
        XCTAssertEqual(client.cancellations, [identifier])
        XCTAssertEqual(client.requests, [other])
    }

    func testLegacyDelayIsReplacedOnceEvenWhenLifecycleChecksOverlap() async {
        let client = RefreshClientStub()
        let scheduler = BackgroundSyncScheduler(identifier: identifier, shouldSchedule: { true }, client: client)
        client.requests = [other, .init(identifier: identifier, earliestBeginDate: Date())]
        client.onSubmit = { [weak scheduler] in scheduler?.updateSchedule(trigger: "appBackground") }
        let initial = scheduler.updateSchedule(trigger: "appActive")
        let latest = scheduler.updateSchedule(trigger: "taskLaunch")
        await initial.value
        await latest.value
        await scheduler.updateSchedule(trigger: "appActive").value
        XCTAssertEqual(client.submissions, [identifier])
        XCTAssertTrue(client.cancellations.isEmpty)
        XCTAssertEqual(client.requests, [other, .init(identifier: identifier, earliestBeginDate: nil)])
    }

    func testDisconnectDuringSubmissionCancelsTheLateRequest() async {
        let client = RefreshClientStub()
        let scheduler = BackgroundSyncScheduler(identifier: identifier, shouldSchedule: { client.eligible }, client: client)
        client.onSubmit = { [weak client, weak scheduler] in
            client?.eligible = false
            scheduler?.updateSchedule(trigger: "eligibilityChanged")
        }
        await scheduler.updateSchedule(trigger: "appActive").value
        XCTAssertTrue(client.requests.isEmpty)
        XCTAssertEqual(client.cancellations, [identifier])
    }

    func testSubmissionFailureIsReportedAndLaterSchedulingCanRecover() async {
        let client = RefreshClientStub()
        let failures = Mutex(0)
        let scheduler = BackgroundSyncScheduler(
            identifier: identifier, shouldSchedule: { true }, client: client,
            onScheduleFailure: { _ in failures.withLock { $0 += 1 } })
        client.failSubmission = true
        await scheduler.updateSchedule(trigger: "appActive").value
        XCTAssertTrue(client.requests.isEmpty)
        client.failSubmission = false
        await scheduler.updateSchedule(trigger: "appBackground").value
        XCTAssertEqual(failures.withLock { $0 }, 1)
        XCTAssertEqual(client.requests, [.init(identifier: identifier, earliestBeginDate: nil)])
    }
}

private final class RefreshTaskStub: BackgroundRefreshTask, Sendable {
    private let expiration = Mutex<(@Sendable () -> Void)?>(nil)
    private let completions = Mutex<[Bool]>([])
    private let expiresImmediately: Bool

    init(expiresImmediately: Bool = false) { self.expiresImmediately = expiresImmediately }

    var expire: (@Sendable () -> Void)? { expiration.withLock { $0 } }
    var results: [Bool] { completions.withLock { $0 } }

    func installExpirationHandler(_ handler: @escaping @Sendable () -> Void) {
        expiration.withLock { $0 = handler }
        if expiresImmediately { handler() }
    }

    func setTaskCompleted(success: Bool) {
        expiration.withLock { $0 = nil }
        completions.withLock { $0.append(success) }
    }
}

@MainActor
final class RefreshClientStub: BackgroundRefreshClient {
    var eligible = true
    var failSubmission = false
    var onSubmit: (() -> Void)?
    var requests: [PendingRefresh] = []
    var submissions: [String] = []
    var cancellations: [String] = []

    func pending() async -> [PendingRefresh] { requests }

    func submit(identifier: String) async throws {
        submissions.append(identifier)
        onSubmit?()
        if failSubmission { throw TestError.rejected }
        requests.removeAll { $0.identifier == identifier }
        requests.append(PendingRefresh(identifier: identifier, earliestBeginDate: nil))
    }

    func cancel(identifier: String) async {
        cancellations.append(identifier)
        requests.removeAll { $0.identifier == identifier }
    }

    private enum TestError: Error { case rejected }
}
