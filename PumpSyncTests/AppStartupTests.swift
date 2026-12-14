import AppIntents
import Security
import XCTest
@testable import PumpSync

@MainActor
final class AppStartupTests: XCTestCase {
    func testShortcutRequiresLocalUnlockBeforeOpeningPumpSync() {
        XCTAssertNotNil(
            Bundle.main.url(forResource: "Metadata", withExtension: "appintents"),
            "PumpSync must include the metadata that makes its shortcut discoverable."
        )
        XCTAssertEqual(OpenPumpSyncIntent.authenticationPolicy, IntentAuthenticationPolicy.requiresLocalDeviceAuthentication)
        XCTAssertEqual(OpenPumpSyncIntent.supportedModes, .foreground(.immediate))
    }

    func testColdBackgroundWakeAndForegroundShareOneOpenEvenWhenTheWakeExpires() async {
        let client = RefreshClientStub()
        let suite = isolatedSuite()
        let started = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        var attempts = 0
        let startup = AppStartup(client: client) { scheduler in
            attempts += 1
            started.continuation.finish()
            for await _ in resume.stream { }
            return try await AppServices.screenshotFixture(scheduler: scheduler, suite: suite)
        }
        let lease = SyncExecutionLease(kind: .background, deadline: .now.addingTimeInterval(60))
        let wake = Task { await startup.performBackgroundSync(lease) }
        for await _ in started.stream { }
        XCTAssertNil(startup.services)
        lease.revoke()
        Task { @MainActor in resume.continuation.finish() }
        await startup.prepare()
        let success = await wake.value
        XCTAssertFalse(success)
        XCTAssertNil(startup.issue)
        XCTAssertNotNil(startup.services)
        XCTAssertEqual(startup.services?.syncCoordinator.hasActiveSyncExecution, false)
        XCTAssertEqual(startup.services?.syncCoordinator.attemptStore.history.count, 0)
        let initial = startup.services
        await startup.prepare()
        XCTAssertTrue(startup.services === initial)
        XCTAssertEqual(attempts, 1)
    }

    func testRetryAfterUnavailableStorageCanFinishOpeningWithoutRelaunch() async throws {
        let client = RefreshClientStub()
        let suite = isolatedSuite()
        var attempts = 0
        let startup = AppStartup(client: client) { scheduler in
            attempts += 1
            if attempts == 1 { throw InstallStateReconciler.ReconciliationError.protectedDataUnavailable }
            return try await AppServices.screenshotFixture(scheduler: scheduler, suite: suite)
        }
        await startup.prepare()
        XCTAssertNil(startup.services)
        XCTAssertEqual(startup.issue, .unavailable)
        XCTAssertTrue(client.submissions.isEmpty)
        await startup.prepare()
        let services = try XCTUnwrap(startup.services)
        XCTAssertNil(startup.issue)
        XCTAssertEqual(attempts, 2)
        XCTAssertTrue(services.insulinConcentrationStore.isConfirmed)
        XCTAssertTrue(services.appRecords.isAvailable)
        XCTAssertNotNil(services.preferences.dictionary(forKey: AppRecordKey.metadata.protectedName))
        XCTAssertNil(services.preferences.string(forKey: "insulinConcentration"))
        services.appRecords.set(NSNull(), forKey: .events)
        XCTAssertNil(startup.services)
        XCTAssertEqual(startup.issue, .cannotVerify)
        XCTAssertFalse(services.syncCoordinator.shouldScheduleBackgroundRefresh)
        XCTAssertNil(services.insulinConcentrationStore.concentration)
    }

    func testOnlyTemporaryKeychainFailuresKeepBackgroundRefreshEligibleForRetry() async {
        let errors: [(KeychainStoreError, AppStartup.Issue)] = [
            (.unexpectedStatus(errSecInteractionNotAllowed), .unavailable),
            (.unexpectedStatus(errSecNotAvailable), .unavailable),
            (.unexpectedStatus(errSecDecode), .cannotVerify),
            (.invalidData, .cannotVerify)
        ]
        for (error, issue) in errors {
            let client = RefreshClientStub()
            let identifier = AppConstants.backgroundTaskIdentifier
            client.requests = [PendingRefresh(identifier: identifier, earliestBeginDate: nil)]
            let startup = AppStartup(client: client) { _ in throw error }

            let success = await startup.performBackgroundSync(
                SyncExecutionLease(kind: .background, deadline: .now.addingTimeInterval(60))
            )
            await startup.scheduler.updateSchedule(trigger: "verify").value

            XCTAssertFalse(success)
            XCTAssertNil(startup.services)
            XCTAssertEqual(startup.issue, issue)
            XCTAssertEqual(client.requests.map(\.identifier), issue == .unavailable ? [identifier] : [])
        }
    }

    func testProtectedSettingsFailureCancelsOnlyTheAppRequestAndNeverCreatesServices() async {
        let client = RefreshClientStub()
        let other = PendingRefresh(identifier: "other", earliestBeginDate: nil)
        client.requests = [other, PendingRefresh(identifier: AppConstants.backgroundTaskIdentifier, earliestBeginDate: nil)]
        let startup = AppStartup(client: client) { _ in throw ProtectedAppRecords.Failure.cannotVerify }
        let success = await startup.performBackgroundSync(
            SyncExecutionLease(kind: .background, deadline: .now.addingTimeInterval(60))
        )
        await startup.scheduler.updateSchedule(trigger: "verify").value
        XCTAssertFalse(success)
        XCTAssertNil(startup.services)
        XCTAssertEqual(startup.issue, .cannotVerify)
        XCTAssertEqual(client.cancellations, [AppConstants.backgroundTaskIdentifier])
        XCTAssertEqual(client.requests, [other])
        XCTAssertTrue(client.submissions.isEmpty)
    }

    func testExpiredWakeDoesNotOpenStorageOrReplaceAnyRequest() async {
        let client = RefreshClientStub()
        let startup = AppStartup(client: client) { _ in
            XCTFail("An expired task must not open storage")
            throw ProtectedAppRecords.Failure.cannotVerify
        }
        let success = await startup.performBackgroundSync(SyncExecutionLease(kind: .background, deadline: .distantPast))
        XCTAssertFalse(success)
        XCTAssertTrue(client.cancellations.isEmpty)
        XCTAssertTrue(client.submissions.isEmpty)
        XCTAssertNil(startup.issue)
    }

    private func isolatedSuite(for test: StaticString = #function) -> String {
        let name = "dev.ericslutz.PumpSyncTests.startup.\(test)"
        addTeardownBlock {
            UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
            try SecureKeychainStore(service: name).deleteAll()
        }
        return name
    }
}
