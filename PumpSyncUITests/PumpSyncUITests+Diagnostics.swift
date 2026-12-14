import XCTest

extension PumpSyncUITests {
    func testUnverifiedSettingsBlockSyncAndOfferRetryAndSupport() throws {
        continueAfterFailure = true
        defer { continueAfterFailure = false }
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-protected-failure"])
        let retry = app.buttons["Check again"]
        let support = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "PumpSync support")).firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["SyncNowButton"].exists)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        attachScreenshot(named: "protected-settings", from: app)
        try app.performAccessibilityAudit(for: .contrast)
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait, .elementDetection, .textClipped, .dynamicType])
        scrollTo(retry, in: app)
        XCTAssertGreaterThanOrEqual(retry.frame.height, 44)
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        XCTAssertTrue(support.waitForExistence(timeout: 5))
        scrollTo(support, in: app)
        XCTAssertGreaterThanOrEqual(support.frame.height, 44)
        XCTAssertTrue(support.isHittable)
        XCTAssertFalse(app.buttons["SyncNowButton"].exists)
        attachScreenshot(named: "protected-settings-recovery", from: app)
    }

    func testSourceDataReadyStatesAndRefreshUseNativeNavigation() {
        for state in ["empty", "populated"] {
            let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-preview", state])
            navigate(to: "Settings", in: app)
            tapNavigationLink("Support and diagnostics", in: app)
            tapNavigationLink("Inspect source data", in: app)
            let refresh = app.buttons["Refresh records"].firstMatch
            XCTAssertTrue(refresh.wait(for: \.isHittable, toEqual: true, timeout: 8))
            let loaded = app.staticTexts["PreviewLoadedAt"]
            revealFormControl(loaded, in: app)
            XCTAssertTrue(loaded.label.hasPrefix("Loaded "))
            attachScreenshot(named: "review-source-" + state, from: app)
            refresh.tap()
            XCTAssertTrue(refresh.wait(for: \.isEnabled, toEqual: true, timeout: 8))
            if state == "empty" {
                revealFormControl(app.staticTexts["No records in this time range"], in: app, searchingUp: true)
                XCTAssertFalse(app.staticTexts["0 records"].exists)
                attachScreenshot(named: "review-source-empty-records", from: app)
            }
            // Follow the list in reading order. At large text sizes the rows
            // below the summary may not exist before the first scroll.
            revealFormControl(app.staticTexts["PreviewSafetyNotice"], in: app)
            // At larger text sizes iOS 26 exposes the individual headings
            // underneath each row. Find the accessible row with its actual value.
            let start = Date(timeIntervalSince1970: 1_791_158_400)
            let end = start.addingTimeInterval(86_400)
            revealLabeledRow("Start", value: start.formatted(date: .abbreviated, time: .shortened), in: app)
            revealLabeledRow("End", value: end.formatted(date: .abbreviated, time: .shortened), in: app)
            revealLabeledRow("Time zone", value: TimeZone.current.identifier, in: app)
            XCTAssertFalse(app.buttons["Time range"].exists)
            XCTAssertTrue(refresh.isHittable)
            attachScreenshot(named: "review-source-" + state + "-range", from: app)
            if state == "populated" {
                checkSourceRecordDetails(in: app)
            }
            tapBack(in: app)
            XCTAssertTrue(app.navigationBars["Support and diagnostics"].exists)
            if state == "populated" {
                let log = app.buttons["appEventsLogLink"]
                scrollTo(log, in: app)
                log.tap()
                let readyEvent = app.buttons.matching(
                    NSPredicate(
                        format: "label CONTAINS %@ AND label CONTAINS %@", "Import preview", "records available")
                ).firstMatch
                revealFormControl(readyEvent, in: app)
                XCTAssertTrue(readyEvent.isHittable)
                readyEvent.tap()
                revealFormControl(app.staticTexts["Summary"], in: app)
                revealLabeledRow("Records available", value: "3", in: app)
                XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "purpose=real")).firstMatch.exists)
                attachScreenshot(named: "review-import-preview-readable-event", from: app)
            }
            app.terminate()
        }
    }

    private func revealLabeledRow(_ name: String, value: String, in app: XCUIApplication) {
        let row = app.staticTexts.matching(
            NSPredicate(
                format: "label == %@ OR (label == %@ AND value == %@)", "\(name), \(value)", name, value
            )
        ).firstMatch
        revealFormControl(row, in: app)
    }

    private func checkSourceRecordDetails(in app: XCUIApplication) {
        let records = app.sourceRecordList
        func revealDetail(_ prefix: String) {
            let detail = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
            revealFormControl(detail, in: app, scrolling: records)
            XCTAssertGreaterThan(detail.label.count, prefix.count)
        }
        let point = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Carbohydrates")).firstMatch
        revealFormControl(point, in: app, scrolling: records)
        XCTAssertFalse(point.identifier.contains("fixture-"))
        XCTAssertFalse(point.identifier.contains("Synthetic pump"))
        attachScreenshot(named: "review-source-populated-records", from: app)
        point.tap()
        revealDetail("Time: ")
        attachScreenshot(named: "review-source-point", from: app)
        let basal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Basal insulin")).firstMatch
        revealFormControl(basal, in: app, scrolling: records)
        basal.tap()
        revealDetail("Apple Health equivalent: ")
        revealDetail("Start: ")
        revealDetail("End: ")
        attachScreenshot(named: "review-source-interval", from: app)
    }

    func testSourceDataLoadingCanCancelAndNavigateBack() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-preview", "loading"])
        navigate(to: "Settings", in: app)
        tapNavigationLink("Support and diagnostics", in: app)
        tapNavigationLink("Inspect source data", in: app)
        XCTAssertTrue(app.staticTexts["PreviewSafetyNotice"].waitForExistence(timeout: 8))
        let cancel = app.buttons["Cancel"]
        for _ in 0..<8 {
            if cancel.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(cancel.isHittable)
        attachScreenshot(named: "review-source-loading", from: app)
        cancel.tap()
        XCTAssertTrue(app.buttons["Load records"].waitForExistence(timeout: 5))
        tapBack(in: app)
        XCTAssertTrue(app.navigationBars["Support and diagnostics"].exists)
    }

    func testPreviewEntryPointsLiveOnlyInDiagnostics() {
        let app = launchScreenshotFixture()
        XCTAssertFalse(app.buttons["Preview Import"].exists)
        navigate(to: "Settings", in: app)
        XCTAssertFalse(app.buttons["Sample Preview"].exists)
        tapNavigationLink("Support and diagnostics", in: app)
        let inspect = app.buttons["Inspect source data"]
        if !inspect.isHittable { app.swipeUp() }
        XCTAssertTrue(inspect.waitForExistence(timeout: 5))
        inspect.tap()
        XCTAssertTrue(app.staticTexts["PreviewSafetyNotice"].waitForExistence(timeout: 5))
    }

    func testDeveloperDiagnosticsActionsUseUniqueAccessibleNames() {
        let app = launchScreenshotFixture()

        navigate(to: "Settings", in: app)
        tapNavigationLink("Support and diagnostics", in: app)

        assertDeveloperDiagnosticsVisible(in: app)
        XCTAssertTrue(app.staticTexts["Support bundle"].exists)
        attachScreenshot(named: "support-bundle-section", from: app)
    }

    func testDisconnectedAccountCanClearHiddenEventsWithoutSharingThem() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-new-account", "--pumpsync-screenshot-diagnostics"
        ])
        navigate(to: "Settings", in: app)
        tapNavigationLink("Support and diagnostics", in: app)
        let events = app.buttons["appEventsLogLink"]
        revealFormControl(events, in: app)
        events.tap()
        XCTAssertTrue(app.descendants(matching: .any)["EmptyDiagnosticsLog"].firstMatch.waitForExistence(timeout: 5))
        let menu = app.buttons["DiagnosticsLogActions"]
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        menu.tap()
        let copy = app.buttons["CopyDiagnosticsLog"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        XCTAssertFalse(copy.isEnabled)
        let share = app.buttons["ShareDiagnosticsLog"]
        XCTAssertTrue(share.exists)
        XCTAssertFalse(share.isEnabled)
        let clear = app.buttons["ClearDiagnosticsLog"].firstMatch
        XCTAssertTrue(clear.isEnabled)
        clear.tap()
        let confirm = app.alerts.buttons["Clear"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        menu.tap()
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        XCTAssertFalse(clear.isEnabled)
    }

    func testDiagnosticsNavigationCopyAndClear() {
        let app = launchScreenshotFixture()
        checkTabAudits(in: app, tab: .settings) { pass in
            checkLogActions(in: app, pass: pass)
        }
    }

    private func checkLogActions(in app: XCUIApplication, pass: TabAuditPass) {
        navigate(to: "Settings", in: app)
        tapNavigationLink("Support and diagnostics", in: app)
        for identifier in ["appEvents", "devicePerformance"] {
            let link = app.buttons[identifier + "LogLink"]
            for _ in 0..<8 { if link.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(link.isHittable)
            link.tap()
            let title = identifier == "appEvents" ? "App event log" : "Performance"
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            let actions = app.buttons["DiagnosticsLogActions"]
            XCTAssertTrue(actions.wait(for: \.isHittable, toEqual: true, timeout: 5))
            attachScreenshot(named: identifier + "-summary", from: app)
            actions.tap()
            let copy = app.buttons["CopyDiagnosticsLog"]
            XCTAssertTrue(copy.waitForExistence(timeout: 3))
            XCTAssertTrue(copy.isEnabled)
            copy.tap()
            app.buttons["DiagnosticsLogActions"].tap()
            let copiedLabel = identifier == "appEvents" ? "All app events copied" : "All performance reports copied"
            XCTAssertTrue(app.buttons["CopyDiagnosticsLog"].wait(for: \.label, toEqual: copiedLabel, timeout: 5))
            app.buttons["ClearDiagnosticsLog"].firstMatch.tap()
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
            let question = identifier == "appEvents" ? "Clear all events?" : "Clear all reports?"
            XCTAssertTrue(app.alerts[question].exists)
            let cancel = app.alerts.buttons["Cancel"]
            let confirm = app.alerts.buttons["Clear"]
            attachScreenshot(named: identifier + "-clear-confirmation", from: app)
            guard cancel.wait(for: \.isHittable, toEqual: true, timeout: 4),
                confirm.isHittable
            else {
                XCTFail("Both log confirmation actions must be visible and reachable")
                return
            }
            XCTAssertTrue(app.windowFrame.contains(cancel.frame))
            XCTAssertTrue(app.windowFrame.contains(confirm.frame))
            let scope = identifier == "appEvents" ? "This affects all accounts." : "This clears only local reports."
            let message = app.alerts.firstMatch.staticTexts[scope]
            XCTAssertTrue(message.exists)
            XCTAssertTrue(app.windowFrame.contains(message.frame))
            XCTAssertLessThanOrEqual(message.frame.maxY, min(confirm.frame.minY, cancel.frame.minY))
            cancel.tap()
            XCTAssertFalse(app.descendants(matching: .any)["EmptyDiagnosticsLog"].firstMatch.exists)
            app.buttons["DiagnosticsLogActions"].tap()
            app.buttons["ClearDiagnosticsLog"].firstMatch.tap()
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
            confirm.tap()
            XCTAssertTrue(app.descendants(matching: .any)["EmptyDiagnosticsLog"].firstMatch.waitForExistence(timeout: 5))
            let heading = identifier == "appEvents" ? "No app events" : "No reports yet"
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", heading)).firstMatch.exists)
            attachScreenshot(named: identifier + "-empty-state", from: app)
            auditTabContent(app, screen: identifier + "-empty", pass: pass, additional: [.trait, .elementDetection])
            app.buttons["DiagnosticsLogActions"].tap()
            XCTAssertFalse(app.buttons["CopyDiagnosticsLog"].isEnabled)
            dismissLogActions(in: app)
            tapBack(in: app)
            XCTAssertTrue(link.waitForExistence(timeout: 5))
        }
    }

    func testInspectionUsesAConfirmedChoiceWithoutRequestingHealthAccess() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-health-setup", "--pumpsync-screenshot-initial-sync",
            "--pumpsync-screenshot-preview", "populated"
        ])
        let allow = app.buttons["AllowHealthAccessButton"]
        XCTAssertTrue(allow.waitForExistence(timeout: 8))
        navigate(to: "Settings", in: app)
        tapNavigationLink("Insulin concentration", in: app)
        let choice = app.buttons["Concentration-U-100"]
        revealFormControl(choice, in: app)
        XCTAssertFalse(choice.isSelected)
        choice.tap()
        XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 5))
        attachScreenshot(named: "concentration-before-health-access", from: app)
        if !app.buttons["DeveloperLink"].isHittable { tapBack(in: app) }
        tapNavigationLink("Support and diagnostics", in: app)
        tapNavigationLink("Inspect source data", in: app)
        XCTAssertTrue(app.staticTexts["PreviewSafetyNotice"].waitForExistence(timeout: 8))
        let record = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Carbohydrates")).firstMatch
        revealFormControl(record, in: app)
        XCTAssertTrue(record.isHittable)
        attachScreenshot(named: "source-before-health-access", from: app)

        navigate(to: "Sync", in: app)
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Start first import"].exists)
        XCTAssertFalse(app.buttons["RecentSyncRow0"].exists)
        attachScreenshot(named: "health-still-undecided-after-inspection", from: app)
    }

    func testSourceInspectionWaitsForConfirmationDuringSetup() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-concentration-setup",
            "--pumpsync-screenshot-initial-sync"
        ])
        let confirm = app.buttons["ConfirmConcentrationButton"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        navigate(to: "Settings", in: app)
        tapNavigationLink("Support and diagnostics", in: app)
        let inspect = app.buttons["Inspect source data"]
        let reason = app.staticTexts["InspectSourceDataUnavailableReason"]
        XCTAssertTrue(inspect.waitForExistence(timeout: 5))
        XCTAssertFalse(inspect.isEnabled)
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        XCTAssertTrue(reason.label.contains("Sync tab"))
        XCTAssertTrue(reason.label.contains("Settings"))

        navigate(to: "Sync", in: app)
        revealFormControl(confirm, in: app)
        confirm.tap()
        XCTAssertTrue(app.buttons["Start first import"].waitForExistence(timeout: 5))
        navigate(to: "Settings", in: app)
        XCTAssertTrue(inspect.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(reason.exists)
        XCTAssertFalse(app.staticTexts["PreviewSafetyNotice"].exists)
    }
}
