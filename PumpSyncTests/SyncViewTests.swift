import XCTest
@testable import PumpSync

@MainActor
final class SyncViewTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }

  private func status(_ state: SyncOperationState, lastSuccess: Date?,
                      health: HealthAccessSummary = .allowed) -> SyncHomeStatus? {
    SyncHomeStatus.make(state: state, lastSuccess: lastSuccess, health: health, now: now, calendar: utc)
  }

  func testRunningShowsPhaseAndStage() throws {
    let progress = SyncProgress(phase: .downloading, trigger: .manual, startedAt: now)
    let routine = try XCTUnwrap(status(.running(progress), lastSuccess: now.addingTimeInterval(-600)))
    XCTAssertEqual(routine.title, "Syncing")
    XCTAssertEqual(routine.lines.first, "Downloading pump data…")
    XCTAssertEqual(routine.stage, .downloading)
    XCTAssertTrue(routine.showsDependencies)
    XCTAssertEqual(routine.tone, .progress)
    let first = try XCTUnwrap(status(.running(progress), lastSuccess: nil))
    XCTAssertEqual(first.title, "Running your first sync")
    XCTAssertFalse(first.showsDependencies)
    XCTAssertEqual(first.lines.last, "Keep PumpSync open until this finishes. You can switch tabs.")
  }

  func testSummaryDistinguishesEmptyDuplicateAndPartialResults() throws {
    func result(_ received: Int, _ saved: Int, skipped: Int = 0) -> SyncCompletion {
      SyncCompletion(received: received, saved: saved, permissionSkipped: skipped, completedAt: now)
    }
    XCTAssertEqual(result(0, 0).message, "No new records")
    XCTAssertEqual(result(3, 0).message, "Only duplicate records were received")
    XCTAssertEqual(result(3, 0, skipped: 2).message, "No records saved to Apple Health")
    XCTAssertEqual(result(2, 1).message, "1 record saved to Apple Health")
    XCTAssertEqual(result(1631, 1410).message, "1,410 records saved to Apple Health")
    let partial = try XCTUnwrap(status(.succeeded(result(10, 3, skipped: 1)), lastSuccess: now,
                                       health: HealthAccessSummary.carbohydratesOff))
    XCTAssertEqual(partial.title, "1 record wasn’t saved")
    XCTAssertEqual(partial.tone, .warning)
    XCTAssertEqual(partial.action, .reviewHealth)
    let notice = try XCTUnwrap(partial.notice)
    XCTAssertTrue(notice.hasPrefix("PumpSync can’t currently save carbohydrates to Apple Health."))
    XCTAssertEqual(partial.announcement.components(separatedBy: notice).count, 2)
  }

  func testPartialSaveOnlyClaimsSavedRecordsWhenSomeWereSaved() throws {
    let carbsOff = HealthAccessSummary.carbohydratesOff
    let nothingSaved = SyncCompletion(received: 3, saved: 0, permissionSkipped: 3, completedAt: now)
    let none = try XCTUnwrap(status(.succeeded(nothingSaved), lastSuccess: now, health: carbsOff))
    XCTAssertEqual(none.notice, "PumpSync can’t currently save carbohydrates to Apple Health.")
    XCTAssertFalse(none.announcement.contains("were saved"))
    let insulinOff = HealthAccessSummary.insulinOff
    let earlier = SyncCompletion(received: 9, saved: 6, permissionSkipped: 3, completedAt: now)
    let changed = try XCTUnwrap(status(.succeeded(earlier), lastSuccess: now, health: insulinOff))
    XCTAssertEqual(changed.lines, ["6 records saved to Apple Health"])
    XCTAssertEqual(changed.notice, "PumpSync can’t currently save insulin delivery to Apple Health.")
    XCTAssertFalse(changed.announcement.contains("Carbohydrate records were saved"))
  }

  func testPartialSaveAfterAccessIsRestoredAsksForASyncInstead() throws {
    let partial = SyncCompletion(received: 5, saved: 3, permissionSkipped: 2, completedAt: now)
    let card = try XCTUnwrap(status(.succeeded(partial), lastSuccess: now, health: .allowed))
    XCTAssertEqual(card.title, "2 records weren’t saved")
    XCTAssertEqual(card.notice, "Apple Health access is on now. Tap Sync now to try again.")
    XCTAssertNil(card.action, "Access is already allowed, so the card doesn't send people back to it")
  }

  func testUpToDateNamesTheResultAndAnyImportGap() throws {
    let gap = SyncCompletion(received: 4, saved: 4, gapBefore: now.addingTimeInterval(-15 * 86400), completedAt: now)
    let card = try XCTUnwrap(status(.succeeded(gap), lastSuccess: now))
    XCTAssertEqual(card.title, "Up to date")
    XCTAssertEqual(card.tone, .success)
    XCTAssertEqual(card.lines.last, "4 records saved to Apple Health")
    XCTAssertTrue(card.notice?.contains("outside the 14-day import window") == true)
    XCTAssertNil(status(.idle, lastSuccess: nil), "Setup replaces the card before the first sync")
  }

  func testReturningAccountDistinguishesDuplicatesFromAnEmptyFirstImport() throws {
    let result = SyncCompletion(received: 12, saved: 0, completedAt: now)
    for range in InitialImportRange.allCases {
      let card = try XCTUnwrap(SyncHomeStatus.make(state: .succeeded(result), lastSuccess: now, health: .allowed,
                                                   now: now, calendar: utc, nothingSavedYet: range))
      XCTAssertEqual(card.lines.last, "Only duplicate records were received")
      XCTAssertFalse(card.announcement.contains("nothing to copy"))
      XCTAssertNil(card.notice)
    }
  }

  func testHistoryGapRemainsVisibleWithNoSavedRecordsAndAfterSyncBecomesStale() throws {
    let cutoff = now.addingTimeInterval(-14 * 86_400)
    for count in [0, 12] {
      let result = SyncCompletion(received: count, saved: 0, gapBefore: cutoff, completedAt: now)
      let notice = try XCTUnwrap(result.gapNotice)
      for delay in [0.0, AppConstants.staleNoticeInterval] {
        let card = try XCTUnwrap(SyncHomeStatus.make(state: .succeeded(result), lastSuccess: now, health: .allowed,
                                                     now: now.addingTimeInterval(delay), calendar: utc, nothingSavedYet: .pastWeek))
        XCTAssertEqual(card.notice, notice)
        XCTAssertEqual(card.announcement.components(separatedBy: notice).count, 2)
        XCTAssertFalse(card.announcement.contains("no records to copy"))
        if delay > 0 { XCTAssertEqual(card.tone, .warning) }
      }
    }
  }

  func testFailuresAreNamedWithoutATryAgainAction() throws {
    let lastSuccess = now.addingTimeInterval(-3600)
    func card(_ failure: SyncFailure) throws -> SyncHomeStatus {
      try XCTUnwrap(status(.failed(failure), lastSuccess: lastSuccess))
    }
    let network = try card(SyncFailure(message: "Offline.", recovery: .retry, kind: .network))
    XCTAssertEqual(network.title, "Couldn’t reach Tandem")
    XCTAssertEqual(network.lines.first, "Check your internet connection, then tap Sync now.")
    XCTAssertTrue(network.lines.last?.hasPrefix("Last synced") == true)
    XCTAssertNil(network.action)
    XCTAssertTrue(network.tandemNeedsAttention)

    let signIn = try card(SyncFailure(message: "Denied.", recovery: .account))
    XCTAssertEqual(signIn.title, "Tandem sign-in needs updating")
    XCTAssertEqual(signIn.action, .reconnect)

    let health = try card(SyncFailure(message: "Off.", recovery: .health))
    XCTAssertEqual(health.title, "Apple Health access is off")
    XCTAssertEqual(health.action, .reviewHealth)

    let other = try card(SyncFailure(message: "Tandem returned an unreadable file.", recovery: .retry))
    XCTAssertEqual(other.title, "Sync didn’t finish")
    XCTAssertEqual(other.lines.first, "Tandem returned an unreadable file.")
    XCTAssertNil(other.action)
    for item in [network, signIn, health, other] {
      XCTAssertFalse(item.announcement.contains("Try again"), item.announcement)
      XCTAssertFalse(item.announcement.contains(".."), item.announcement)
    }
  }

  func testRateLimitOnlyShowsRetryTimeBeforeDeadline() throws {
    let deadline = now.addingTimeInterval(300)
    let failure = SyncFailure(message: "Wait.", recovery: .waitAndRetry, retryAfter: deadline)
    XCTAssertFalse(SyncOperationState.failed(failure).permitsManualSync(at: now))
    XCTAssertTrue(SyncOperationState.failed(failure).permitsManualSync(at: deadline))
    let waiting = try XCTUnwrap(status(.failed(failure), lastSuccess: nil))
    XCTAssertEqual(waiting.title, "Tandem is busy")
    XCTAssertTrue(waiting.lines[0].contains("Try again after"))
    let later = try XCTUnwrap(SyncHomeStatus.make(state: .failed(failure), lastSuccess: now, health: .allowed,
                                                  now: deadline, calendar: utc))
    XCTAssertEqual(later.lines[0], "Tap Sync now to try again.")
  }

  func testFirstImportRecoveryNamesTheSetupButtonAndShowsFutureDays() throws {
    for failure in [
      SyncFailure(message: "Offline.", recovery: .retry, kind: .network),
      SyncFailure(message: "Wait.", recovery: .waitAndRetry, retryAfter: now)
    ] {
      let card = try XCTUnwrap(status(.failed(failure), lastSuccess: nil))
      XCTAssertTrue(card.lines[0].contains("Start first import"))
      XCTAssertFalse(card.lines[0].contains("Sync now"))
    }

    let deadline = now.addingTimeInterval(86_417)
    let wait = SyncFailure(message: "Wait.", recovery: .waitAndRetry, retryAfter: deadline)
    let card = try XCTUnwrap(status(.failed(wait), lastSuccess: nil))
    let expected = deadline.formatted(Date.FormatStyle(date: .abbreviated, time: .standard,
                                                       calendar: utc, timeZone: utc.timeZone))
    XCTAssertTrue(card.lines[0].contains(expected), card.lines[0])
  }

  func testStaleCardExplainsBackgroundSync() throws {
    let lastSuccess = now.addingTimeInterval(-5 * 3600)
    let card = try XCTUnwrap(status(.idle, lastSuccess: lastSuccess))
    XCTAssertEqual(card.tone, .warning)
    XCTAssertTrue(card.title.hasPrefix("Last synced "), card.title)
    XCTAssertTrue(card.title.contains("5 hours ago"), card.title)
    XCTAssertTrue(card.lines[0].contains("iOS schedules background checks"))
    let fresh = try XCTUnwrap(status(.idle, lastSuccess: now.addingTimeInterval(-3 * 3600)))
    XCTAssertEqual(fresh.title, "Up to date")
  }

  func testHealthSummaryDistinguishesServiceAvailabilityAndPendingAndDeniedAccess() throws {
    let failure = SyncFailure(message: "Review access", recovery: .health)
    let statuses: [(HealthWriteAccessStatus, HealthAccessSummary, String)] = [
      (.unavailable, .unavailable, "Apple Health is unavailable"),
      (.notDetermined, .notSetUp, "Set up Apple Health"),
      (.sharingDenied, .denied, "Apple Health access is off")
    ]
    for (permission, summary, title) in statuses {
      let health = HealthAccessSummary(HealthWritePermission.defaultWritePermissions(statuses: [
        .insulinDelivery: permission, .dietaryCarbohydrates: permission
      ]))
      XCTAssertEqual(health, summary)
      let result = try XCTUnwrap(status(.failed(failure), lastSuccess: now, health: health))
      XCTAssertEqual(result.title, title)
      XCTAssertEqual(result.action, .reviewHealth)
    }
    XCTAssertEqual(HealthAccessSummary(HealthWritePermission.defaultWritePermissions(statuses: [
      .insulinDelivery: .sharingAuthorized, .dietaryCarbohydrates: .sharingDenied
    ])), .carbohydratesOff)
    XCTAssertEqual(HealthAccessSummary(HealthWritePermission.defaultWritePermissions(statuses: [
      .insulinDelivery: .sharingDenied, .dietaryCarbohydrates: .sharingAuthorized
    ])), .insulinOff)
  }

  func testHealthSummaryNamesWhatIsOff() {
    XCTAssertEqual(HealthAccessSummary.allowed.statusTitle, "Apple Health")
    XCTAssertEqual(HealthAccessSummary.notSetUp.statusTitle, "Apple Health not set up")
    XCTAssertEqual(HealthAccessSummary.unavailable.statusTitle, "Apple Health unavailable")
    XCTAssertEqual(HealthAccessSummary.allowed.settingsValue, "Insulin and carbs allowed")
    let carbsOff = HealthAccessSummary.carbohydratesOff
    XCTAssertEqual(carbsOff.statusTitle, "Carbs off")
    XCTAssertEqual(carbsOff.settingsValue, "Carbs off")
    XCTAssertEqual(HealthAccessSummary.denied.settingsValue, "Not allowed")
  }

  func testConsecutiveNothingNewRunsFoldIntoOneHistoryRow() {
    let scope = UUID()
    func run(_ minutes: Double, returned: Int, saved: Int) -> RecentSync {
      RecentSync(id: .attempt(scope: scope, operation: UUID()), date: now.addingTimeInterval(-minutes * 60),
                 completedAt: now.addingTimeInterval(-minutes * 60), trigger: .background, outcome: .completed,
                 returned: returned, saved: saved, permissionSkipped: 0)
    }
    let saved = run(0, returned: 3, saved: 3)
    let quietA = run(30, returned: 0, saved: 0)
    let quietB = run(60, returned: 0, saved: 0)
    let single = run(120, returned: 0, saved: 0)
    let earlier = run(150, returned: 2, saved: 2)
    let entries = RecentSyncEntry.entries(for: [saved, quietA, quietB, earlier, single])
    XCTAssertEqual(entries, [.run(saved), .quiet(newest: quietA, oldest: quietB.date, count: 2), .run(earlier), .run(single)])
    XCTAssertEqual(entries[1].newest, quietA)
    XCTAssertEqual(saved.retrievalSummary, "3 received")
    XCTAssertNil(quietA.retrievalSummary)
    XCTAssertEqual(RecentSyncEntry.entries(for: [quietA, quietB, single]),
                   [.quiet(newest: quietA, oldest: single.date, count: 3)])
    XCTAssertEqual(run(1, returned: 4, saved: 3).retrievalSummary, "4 received · 1 duplicate skipped")
    XCTAssertEqual(run(1, returned: 3, saved: 0).summary, "Only duplicates received")
  }

  func testHistoryRowsUseShortPartialAndFailureSummaries() {
    let scope = UUID()
    func run(_ outcome: SyncAttemptOutcome, returned: Int?, saved: Int?, skipped: Int?,
             failureKind: SyncFailureKind? = nil) -> RecentSync {
      RecentSync(id: .attempt(scope: scope, operation: UUID()), date: now, completedAt: now, trigger: .manual,
                 outcome: outcome, returned: returned, saved: saved, permissionSkipped: skipped, failureKind: failureKind)
    }
    XCTAssertEqual(run(.completed, returned: 14, saved: 8, skipped: 4).summary, "8 saved, 4 skipped")
    let offline = run(.failed, returned: nil, saved: nil, skipped: nil, failureKind: .network)
    XCTAssertEqual(offline.summary, "Sync failed")
    XCTAssertEqual(offline.failureSummary, "Couldn’t reach Tandem")
    XCTAssertNil(run(.failed, returned: nil, saved: nil, skipped: nil, failureKind: .other).failureSummary)
    XCTAssertNil(run(.completed, returned: 3, saved: 3, skipped: 0, failureKind: .network).failureSummary)
  }

  func testFirstSyncThatSavedNothingSaysSetupIsDone() throws {
    let fromNow = try XCTUnwrap(SyncHomeStatus.make(state: .idle, lastSuccess: now, health: .allowed, now: now,
                                                    calendar: utc, nothingSavedYet: .startFromNow))
    XCTAssertEqual(fromNow.title, "Ready for new records")
    XCTAssertEqual(fromNow.lines, [
      "Setup is done. You chose to start from now, so there was nothing to copy yet.",
      "PumpSync can check for new records when you open it and when iOS allows a background sync."
    ])
    XCTAssertEqual(fromNow.tone, .success)
    XCTAssertFalse(fromNow.showsDependencies)
    XCTAssertEqual(fromNow.announcement, "Ready for new records. " + fromNow.lines.joined(separator: " "))
    let week = try XCTUnwrap(SyncHomeStatus.make(state: .idle, lastSuccess: now, health: .allowed, now: now,
                                                 calendar: utc, nothingSavedYet: .pastWeek))
    XCTAssertEqual(week.lines.first, "Setup is done. Tandem had no records to copy yet.")
    let stale = try XCTUnwrap(SyncHomeStatus.make(state: .idle, lastSuccess: now.addingTimeInterval(-5 * 60 * 60),
                                                  health: .allowed, now: now, calendar: utc, nothingSavedYet: .startFromNow))
    XCTAssertTrue(stale.title.hasPrefix("Last synced"), "An old sync still says how long ago it ran")
    XCTAssertTrue(try XCTUnwrap(status(.idle, lastSuccess: now)).showsDependencies)
  }

  func testFailureKindPersistsInMetadata() throws {
    let suite = "SyncViewTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SyncMetadataStore(defaults: defaults)
    store.reconcileOwner(TandemSyncOwner(accountId: UUID()))
    store.recordFailure(SyncFailure(message: "Offline.", recovery: .retry, kind: .network))
    XCTAssertEqual(SyncMetadataStore(defaults: defaults).metadata.latestFailure?.kind, .network)
    XCTAssertEqual(SyncMetadataStore(defaults: defaults).metadata.latestFailure?.displayKind, .network)
  }

  func testReadinessMessagePromptsForTandemAccount() {
    XCTAssertEqual(
      SyncView.readinessMessage(
        hasValidatedCredentials: false,
        hasAnyHealthWritePermission: false
      ),
      "Sign in to your Tandem account to sync your pump history."
    )
  }

  func testReadinessMessagePromptsForHealthWriteAccessAfterCredentialsAreValidated() {
    XCTAssertEqual(
      SyncView.readinessMessage(
        hasValidatedCredentials: true,
        hasAnyHealthWritePermission: false
      ),
      "Enable at least one Apple Health write permission before syncing."
    )
  }

  func testReadinessMessageIsNilWhenReady() {
    XCTAssertNil(SyncView.readinessMessage(
      hasValidatedCredentials: true,
      hasAnyHealthWritePermission: true
    ))
  }

  func testSetupAsksForConcentrationAfterHealthAndBeforeHistory() {
    func step(_ credentials: Bool, _ health: Bool, _ concentration: Bool, synced: Bool = false) -> SyncView.SetupStep? {
      SyncView.setupStep(hasSynced: synced, hasValidatedCredentials: credentials,
                         hasAnyHealthWritePermission: health, isConcentrationConfirmed: concentration)
    }
    XCTAssertEqual(step(false, false, false), .tandem)
    XCTAssertEqual(step(true, false, false), .health)
    XCTAssertEqual(step(true, true, false), .concentration)
    XCTAssertEqual(step(true, false, true), .health, "A concentration chosen in Settings doesn't skip Apple Health")
    XCTAssertEqual(step(true, true, true), .history)
    XCTAssertEqual(SyncView.SetupStep.concentration.rawValue, 3)
    XCTAssertEqual(SyncView.SetupStep.history.rawValue, 4)
    XCTAssertNil(step(true, true, false, synced: true), "Someone who has synced is never sent back into setup")
  }
}
