import Synchronization
import XCTest
@testable import PumpSync

@MainActor
final class BackgroundSyncSchedulerTests: XCTestCase {
  private let identifier = "fixture.refresh"
  private let other = PendingRefresh(identifier: "other", earliestBeginDate: nil)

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
    let scheduler = BackgroundSyncScheduler(identifier: identifier, shouldSchedule: { true }, client: client,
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

@MainActor
private final class RefreshClientStub: BackgroundRefreshClient {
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
