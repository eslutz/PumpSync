import UIKit
import XCTest

extension PumpSyncUITests {
    func testSyncHelpLivesInSettingsAboutScreen() {
        let app = launchScreenshotFixture(launchArguments: [])
        XCTAssertFalse(app.staticTexts["How Syncing Runs"].exists)
        navigate(to: "Settings", in: app)
        let about = app.buttons["AboutPumpSyncLink"]
        for _ in 0..<10 {
            if about.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        XCTAssertTrue(about.isHittable)
        about.tap()
        XCTAssertTrue(app.staticTexts["Insulin and carbohydrates"].waitForExistence(timeout: 5))
        attachScreenshot(named: "about-quick-guide", from: app)
        let history = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "PumpSync uses only the pump with the latest activity"
        )).firstMatch
        revealFormControl(history, in: app)
        XCTAssertTrue(history.isHittable)
        XCTAssertTrue(history.label.contains("Check Tandem Source for records from your previous pump"))
        attachScreenshot(named: "about-pump-history", from: app)
        let whileSyncing = app.staticTexts["While syncing"]
        for _ in 0..<10 {
            if whileSyncing.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(whileSyncing.isHittable)
        attachScreenshot(named: "about-quick-guide-lower", from: app)
        let completion = app.staticTexts["Open Sync details for counts and times. Previously imported records are skipped to prevent duplicates."]
        for _ in 0..<10 {
            if completion.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(completion.isHittable)
        attachScreenshot(named: "about-quick-guide-completion", from: app)
    }

    func testPreviewSyncFixtureShowsDisabledSyncAction() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-syncing"])

        let syncingButton = app.buttons["SyncNowButton"]
        XCTAssertTrue(syncingButton.waitForExistence(timeout: 5))
        XCTAssertEqual(syncingButton.label, "Sync now")
        XCTAssertFalse(syncingButton.isEnabled)
        XCTAssertEqual(app.staticTexts["SyncProgressTitle"].label, "Syncing")
        XCTAssertEqual(app.staticTexts["SyncProgressTitle"].value as? String, "Step 1 of 3")
    }

    func testRoutineProgressPersistsInStatusCardAcrossTabNavigation() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-syncing"])
        let action = app.buttons["SyncNowButton"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertFalse(action.isEnabled)
        XCTAssertEqual(action.label, "Sync now")
        XCTAssertEqual(app.staticTexts["SyncProgressTitle"].label, "Syncing")
        XCTAssertEqual(app.staticTexts["SyncProgressDetail"].label, "Preparing sync…")
        XCTAssertFalse(app.navigationBars["Sync details"].exists)
        attachScreenshot(named: "sync-card-progress", from: app)
        navigate(to: "Settings", in: app)
        navigate(to: "Sync", in: app)
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertFalse(action.isEnabled)
        XCTAssertEqual(app.staticTexts["SyncProgressDetail"].label, "Preparing sync…")
    }

    func testSuccessSummaryPersistsAcrossNavigation() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-sync-success"])
        let summary = app.buttons["RecentSyncRow0"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("4 records saved"))
        XCTAssertFalse(app.staticTexts["SyncRecordsReceived"].exists)
        XCTAssertEqual(app.staticTexts["SyncProgressTitle"].label, "Up to date")
        let details = app.buttons["RecentSyncRow0"]
        revealFormControl(details, in: app, scrolling: app.syncHistoryList)
        details.tap()
        XCTAssertTrue(app.navigationBars["Sync details"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["SyncRecordsReceived"].label, "Received from Tandem, 48")
        XCTAssertEqual(app.staticTexts["SyncSamplesSaved"].label, "Saved to Apple Health, 4")
        attachScreenshot(named: "sync-details", from: app)
        tapBack(in: app)
        navigate(to: "Settings", in: app)
        navigate(to: "Sync", in: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("4 records saved"))
        attachScreenshot(named: "inline-sync-success", from: app)
    }

    func testRecentSyncRowsOpenTheirOwnDetailsAndActionStaysInReach() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-recent-syncs"])
        let action = app.syncNowAction
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let initialPosition = action.frame.midY
        XCTAssertLessThan(initialPosition, app.windowFrame.midY)
        XCTAssertGreaterThan(action.frame.midX, app.windowFrame.midX)
        for (index, count, trigger) in [
            (0, 39, "Started manually"), (1, 0, "Started when the app opened"),
            (2, 18, "Started in the background"), (3, 7, "Started in the background")
        ] {
            let row = app.buttons["RecentSyncRow\(index)"]
            revealFormControl(row, in: app, scrolling: app.syncHistoryList)
            let returned = [48, 0, 19, 8][index]
            if returned > 0 {
                XCTAssertTrue(row.label.contains("\(returned) received"), row.label)
                let duplicates = returned - count
                let expected = duplicates == 1 ? "1 duplicate skipped" : "\(duplicates) duplicates skipped"
                XCTAssertTrue(row.label.contains(expected), row.label)
            } else {
                XCTAssertTrue(row.label.contains("No new records"), row.label)
            }
            XCTAssertFalse(row.label.contains(trigger))
            XCTAssertTrue(app.syncNowAction.isHittable)
            XCTAssertLessThan(app.syncNowAction.frame.midY, app.windowFrame.midY)
            row.tap()
            XCTAssertTrue(app.navigationBars["Sync details"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["SyncSamplesSaved"].label, "Saved to Apple Health, \(count)")
            let header = app.descendants(matching: .any)["SyncTrigger"].firstMatch
            XCTAssertTrue(header.label.contains(trigger), header.label)
            if returned > count {
                XCTAssertEqual(app.staticTexts["SyncDuplicatesSkipped"].label, "Duplicates skipped, \(returned - count)")
            }
            if index == 0 {
                revealFormControl(app.staticTexts["SyncRetrievedThrough"], in: app)
                XCTAssertTrue(app.staticTexts["SyncRetrievedThrough"].exists)
                XCTAssertTrue(app.staticTexts["SyncRetrievedFrom"].exists)
            }
            XCTAssertFalse(action.exists)
            tapBack(in: app)
        }
        let history = app.syncHistoryList
        let scrollStart = history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48))
        let scrollEnd = history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.33))
        scrollStart.press(forDuration: 0.05, thenDragTo: scrollEnd, withVelocity: .slow, thenHoldForDuration: 0.1)
        attachScreenshot(named: "sync-recent-scrolling-under-controls", from: app)
        let failed = app.buttons["RecentSyncRow4"]
        revealFormControl(failed, in: app, scrolling: app.syncHistoryList)
        XCTAssertFalse(failed.label.contains("background"))
        XCTAssertTrue(failed.label.contains("Sync failed"))
        XCTAssertTrue(action.isHittable)
        XCTAssertLessThan(action.frame.midY, app.windowFrame.midY)
        failed.tap()
        XCTAssertTrue(app.navigationBars["Sync details"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sync failed"].exists || app.staticTexts["Status, Sync failed"].exists)
        XCTAssertFalse(app.staticTexts["SyncSamplesSaved"].exists)
        tapBack(in: app)
        app.collectionViews.firstMatch.swipeDown()
        attachScreenshot(named: "sync-recent-timeline", from: app)
    }

    func testSyncHistoryRangeChangesVisibleAttempts() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-recent-syncs", "--pumpsync-screenshot-extended-history"
        ])
        navigate(to: "Settings", in: app)
        let picker = app.buttons["SyncHistoryRangePicker"]
        revealFormControl(picker, in: app)
        // SwiftUI may put the selection in the menu label or its value.
        func assertSelection(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
            let text = [picker.label, picker.value as? String].compactMap { $0 }.joined(separator: " ")
            XCTAssertEqual(text.components(separatedBy: "Show history for").count - 1, 1, text, file: file, line: line)
            XCTAssertEqual(text.components(separatedBy: expected).count - 1, 1, text, file: file, line: line)
        }
        assertSelection("Past 7 days")

        picker.tap()
        app.buttons["Past 14 days"].tap()
        navigate(to: "Sync", in: app)
        let tenDaysAgo = app.buttons["RecentSyncRow5"]
        revealFormControl(tenDaysAgo, in: app, scrolling: app.syncHistoryList)
        XCTAssertTrue(tenDaysAgo.label.contains("10 records saved"))
        XCTAssertFalse(app.buttons["RecentSyncRow6"].exists)

        navigate(to: "Settings", in: app)
        revealFormControl(picker, in: app)
        assertSelection("Past 14 days")
        picker.tap()
        app.buttons["Past 30 days"].tap()
        navigate(to: "Sync", in: app)
        let twentyOneDaysAgo = app.buttons["RecentSyncRow6"]
        revealFormControl(twentyOneDaysAgo, in: app, scrolling: app.syncHistoryList)
        XCTAssertTrue(twentyOneDaysAgo.label.contains("21 records saved"))
        navigate(to: "Settings", in: app)
        revealFormControl(picker, in: app)
        assertSelection("Past 30 days")
    }

    func testRecentSyncsInLandscapeWithDarkAppearance() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Compact iPhone landscape") }
        useDarkAppearance()
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let app = launchScreenshotFixture(
            orientation: .landscapeLeft,
            launchArguments: [
                "--pumpsync-screenshot-recent-syncs"
            ])
        let syncTab = app.tabDestination("Sync")
        let settingsTab = app.tabDestination("Settings")
        let hasSideRail =
            syncTab.exists && settingsTab.exists
            && abs(syncTab.frame.midX - settingsTab.frame.midX) < 2
            && abs(syncTab.frame.midY - settingsTab.frame.midY) > 20
        if !hasSideRail {
            let window = app.windowFrame
            XCTAssertGreaterThan(window.width, window.height)
        }
        let action = app.syncNowAction
        let last = app.buttons["RecentSyncRow4"]
        revealFormControl(last, in: app, scrolling: app.syncHistoryList)
        let history = app.syncHistoryList
        // Scroll inside the form, clear of the system bars.
        let start = history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        try await verifyDarkAppearance(named: "sync-recent-landscape-dark", in: app)
        XCTAssertTrue(last.isHittable)
        XCTAssertTrue(action.isHittable)
        XCTAssertGreaterThan(action.frame.midX, app.windowFrame.midX)
    }

    func testCompletionNoticeAppearsOnlyOnceOnSync() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-sync-success", "--pumpsync-screenshot-sync-notice"
        ])
        let notice = app.staticTexts["SyncCompletionDetail"]
        revealFormControl(notice, in: app)
        XCTAssertFalse(notice.label.isEmpty)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", notice.label)).count, 1)
        XCTAssertTrue(notice.label.contains("can’t currently save carbohydrates"), notice.label)
        let review = app.buttons["SyncStatusAction"]
        revealFormControl(review, in: app)
        XCTAssertEqual(review.label, "Review Apple Health access")
        XCTAssertTrue(meetsMinimumHitTargetDimension(review.frame.height))
        XCTAssertEqual(app.buttons["SyncNowButton"].label, "Sync now")
        review.tap()
        XCTAssertTrue(app.navigationBars["Apple Health"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["HealthAccessFooter"].exists)
        tapBack(in: app)
        navigate(to: "Settings", in: app)
        navigate(to: "Sync", in: app)
        revealFormControl(notice, in: app)
        XCTAssertTrue(notice.isHittable)
    }

    func testFeedbackTransitionsKeepOnePrimaryAction() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-feedback-sequence"])
        let advance = app.buttons["AdvanceFeedbackFixture"]
        XCTAssertTrue(advance.wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertFeedbackSystemTextSize(advance)
        let ready = app.buttons["SyncNowButton"]
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        let readyFrame = ready.frame
        let checks = ["tandem", "health", "concentration"].map {
            app.descendants(matching: .any)["SyncCheck-\($0)"].firstMatch
        }
        let positions = checks.map { $0.frame.minX }
        func assertChecksStayAligned() {
            for (check, position) in zip(checks, positions) {
                XCTAssertTrue(check.exists)
                XCTAssertEqual(check.frame.minX, position, accuracy: 1)
            }
        }
        for (step, phase) in [(1, "Preparing sync…"), (2, "Downloading pump data…"), (3, "Updating Apple Health…")] {
            advanceFeedback(to: step, in: app)
            let detail = app.staticTexts["SyncProgressDetail"]
            let phaseValue = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", phase), object: detail)
            XCTAssertEqual(XCTWaiter.wait(for: [phaseValue], timeout: 5), .completed)
            XCTAssertFalse(ready.isEnabled)
            XCTAssertEqual(ready.label, "Sync now")
            assertStableButton(ready.frame, readyFrame)
            XCTAssertEqual(app.staticTexts["SyncProgressTitle"].label, "Syncing")
            assertChecksStayAligned()
            if step == 2 { attachScreenshot(named: "sync-button-downloading", from: app) }
        }
        advanceFeedback(to: 4, in: app)
        XCTAssertTrue(ready.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertEqual(ready.label, "Sync now")
        assertStableButton(ready.frame, readyFrame)
        assertChecksStayAligned()
        attachScreenshot(named: "sync-complete-checks", from: app)
        advanceFeedback(to: 5, in: app)
        let title = app.staticTexts["SyncProgressTitle"]
        XCTAssertTrue(title.wait(for: \.label, toEqual: "Couldn’t reach Tandem", timeout: 5))
        XCTAssertEqual(app.staticTexts["SyncProgressDetail"].label, "Check your internet connection, then tap Sync now.")
        XCTAssertEqual(ready.label, "Sync now")
        XCTAssertTrue(ready.isEnabled)
        assertStableButton(ready.frame, readyFrame)
        XCTAssertFalse(app.buttons["Try again"].exists)
        XCTAssertFalse(app.buttons["SyncStatusAction"].exists)
        attachScreenshot(named: "sync-single-recovery-action", from: app)
    }

    /// The toolbar action keeps its size and place while the status card changes.
    private func assertStableButton(
        _ frame: CGRect, _ expectedFrame: CGRect,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(frame.minX, expectedFrame.minX, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(frame.minY, expectedFrame.minY, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(frame.width, expectedFrame.width, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(frame.height, expectedFrame.height, accuracy: 0.5, file: file, line: line)
    }

    func testFeedbackTextAndActionsRemainReachableAtSystemTextSize() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-feedback-sequence"])
        let advance = app.buttons["AdvanceFeedbackFixture"]
        XCTAssertTrue(advance.wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertFeedbackSystemTextSize(advance)
        for step in 1...8 { advanceFeedback(to: step, in: app) }
        let notice = app.staticTexts["SyncCompletionDetail"]
        let bodyHeight = UIFont.preferredFont(forTextStyle: .body).lineHeight
        // Move just the form. The final line must be readable above the pinned action.
        let form = app.collectionViews.firstMatch
        for _ in 0..<32 {
            let viewport = app.visibleContentFrame()
            if notice.exists, notice.frame.maxY <= viewport.maxY + 0.5,
                notice.frame.maxY >= viewport.minY + bodyHeight
            {
                break
            }
            let moveDown = !notice.exists || notice.frame.maxY > viewport.maxY
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            let finish = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: moveDown ? 0.35 : 0.75))
            start.press(forDuration: 0.05, thenDragTo: finish, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        let viewport = app.visibleContentFrame()
        XCTAssertTrue(notice.exists)
        XCTAssertLessThanOrEqual(notice.frame.maxY, viewport.maxY + 0.5)
        XCTAssertGreaterThanOrEqual(notice.frame.maxY, viewport.minY + bodyHeight)
        XCTAssertGreaterThanOrEqual(notice.frame.height, bodyHeight * 0.85)
        attachScreenshot(named: "feedback-notice-final-line", from: app)
        assertToolbarSyncAction(app.buttons["SyncNowButton"], in: app)
    }

    private func assertFeedbackSystemTextSize(_ advance: XCUIElement) {
        let category = UIApplication.shared.preferredContentSizeCategory.rawValue
        let appCategory = (advance.value as? String)?.split(separator: "|").last.map(String.init)
        XCTAssertEqual(appCategory, category, "App and test runner must use the actual system text category")
        let evidence =
            "SYNC_FEEDBACK_TYPOGRAPHY category=\(category) appCategory=\(appCategory ?? "missing") bodyLineHeight=\(UIFont.preferredFont(forTextStyle: .body).lineHeight)"
        print(evidence)
        let attachment = XCTAttachment(string: evidence)
        attachment.name = "feedback-system-text-size"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func advanceFeedback(to step: Int, in app: XCUIApplication) {
        let control = app.buttons["AdvanceFeedbackFixture"]
        XCTAssertTrue(control.isHittable)
        control.tap()
        let predicate = NSPredicate(format: "value BEGINSWITH %@", "\(step)|")
        let advanced = XCTNSPredicateExpectation(predicate: predicate, object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 5), .completed)
    }

    /// Read the current tab after the state change has been observed. iPad can
    /// replace its tab button when adding the badge. Don't keep the old element
    /// or read a different value when reporting an assertion failure.
    func assertSyncTabNeedsAttention(
        _ expected: Bool, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let tab = try app.tabDestination("Sync").snapshot()
        let value = tab.value as? String ?? ""
        let needsAttention = value.contains("Needs attention") || value.contains("!")
        XCTAssertEqual(needsAttention, expected, "Sync tab value “\(value)”", file: file, line: line)
    }

    func testFailureArrivingInSettingsBadgesTheSyncTab() throws {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-feedback-sequence"])
        navigate(to: "Settings", in: app)
        tapNavigationLink("Apple Health", in: app)
        try assertSyncTabNeedsAttention(false, in: app)
        for step in 1...5 { advanceFeedback(to: step, in: app) }
        try assertSyncTabNeedsAttention(true, in: app)
        attachScreenshot(named: "sync-tab-failure-badge", from: app)
        XCTAssertTrue(app.navigationBars["Apple Health"].exists, "A failure never interrupts the current screen")
        navigate(to: "Sync", in: app)
        let title = app.staticTexts["SyncProgressTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Couldn’t reach Tandem")
        XCTAssertEqual(app.buttons["SyncNowButton"].label, "Sync now")
    }

    func testFirstSyncWithNothingNewShowsReadyState() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-ready"])
        let title = app.staticTexts["SyncProgressTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Ready for new records")
        XCTAssertTrue(app.descendants(matching: .any)["EmptyHistory"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["SyncDependencyChips"].firstMatch.exists)
        XCTAssertFalse(app.buttons["HistoryRangeMenu"].exists)
        attachScreenshot(named: "ready-for-new-records", from: app)
    }

    func testQuietWeekKeepsOlderUnsuccessfulImportsReachableFromHistory() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-ready", "--pumpsync-screenshot-extended-history"
        ])
        let range = app.descendants(matching: .any)["HistoryRangeMenu"].firstMatch
        revealFormControl(range, in: app, scrolling: app.syncHistoryList)
        XCTAssertTrue(range.isHittable)
        XCTAssertFalse(app.buttons["RecentSyncRow1"].exists)
        range.tap()
        app.buttons["Past 14 days"].tap()
        let older = app.buttons["RecentSyncRow1"]
        revealFormControl(older, in: app, scrolling: app.syncHistoryList)
        XCTAssertTrue(older.label.contains("Sync failed"), older.label)
        attachScreenshot(named: "history-older-unsuccessful-import", from: app)
    }

    func testSyncShowsHealthSetupBeforeAnUnavailableImport() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-health-setup", "--pumpsync-screenshot-initial-sync"])
        let health = app.buttons["AllowHealthAccessButton"]
        XCTAssertTrue(health.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(health.label, "Continue")
        XCTAssertFalse(app.buttons["SetupStep-1"].exists, "The pre-permission explanation only opens the Health sheet")
        let connection = app.descendants(matching: .any)["SetupConnectedAccount"].firstMatch
        revealFormControl(connection, in: app, above: health)
        XCTAssertEqual(
            connection.label, "Connected to Tandem · US",
            "Expose one connection status without the email or an extra symbol description")
        XCTAssertFalse(app.buttons["Sync now"].exists)
        XCTAssertGreaterThan(health.frame.midY, app.windowFrame.midY)
        XCTAssertFalse(app.navigationBars.buttons["SyncNowButton"].exists)
        attachScreenshot(named: "setup-health", from: app)
        health.tap()
        let continueButton = app.buttons["ConfirmConcentrationButton"]
        XCTAssertTrue(
            continueButton.waitForExistence(timeout: 5),
            "Allowing access moves setup to the concentration step")
        let progress = app.descendants(matching: .any)["SetupProgress"].firstMatch
        XCTAssertEqual(progress.label, "Step 3 of 4, Confirm insulin")
        revealFormControl(continueButton, in: app)
        continueButton.tap()
        XCTAssertTrue(app.buttons["Start first import"].waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, "Step 4 of 4, Choose history")
    }
}
