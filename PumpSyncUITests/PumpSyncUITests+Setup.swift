import UIKit
import XCTest

extension PumpSyncUITests {
    func testFirstImportFailureNamesTheVisibleRetryAction() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-initial-sync", "--pumpsync-screenshot-sync-failure"
        ])
        let action = app.buttons["SyncNowButton"]
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(action.label, "Start first import")
        XCTAssertTrue(action.isEnabled)
        let detail = app.staticTexts["SyncProgressDetail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertTrue(detail.label.contains(action.label), detail.label)
        attachScreenshot(named: "first-import-retry", from: app)
    }

    func testInitialImportRangeControlsTheActionAndLocksWhileRunning() {
        let ready = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync"])
        let fromNow = ready.buttons["HistoryRange-startFromNow"]
        let week = ready.buttons["HistoryRange-pastWeek"]
        let action = ready.buttons["SyncNowButton"]
        XCTAssertTrue(fromNow.waitForExistence(timeout: 5))
        XCTAssertTrue(fromNow.isSelected, "Start from now is the default")
        XCTAssertEqual(action.label, "Start first import")
        revealFormControl(week, in: ready, above: action)
        week.tap()
        XCTAssertTrue(week.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(fromNow.isSelected)
        XCTAssertEqual(action.label, "Start first import")
        ready.terminate()
        let running = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync", "--pumpsync-screenshot-syncing"])
        let title = running.staticTexts["SyncProgressTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Running your first sync")
        XCTAssertFalse(running.buttons["HistoryRange-pastWeek"].exists)
        XCTAssertFalse(running.buttons["SyncNowButton"].isEnabled)
        if contentWidth(in: running) < 856 {
            XCTAssertFalse(
                running.descendants(matching: .any)["EmptyHistory"].firstMatch.exists,
                "One column shows no History until the first sync finishes")
        }
        attachScreenshot(named: "first-import-in-progress", from: running)
    }

    func testFirstImportButtonFinishesOneDemoAttemptAndEnablesTheNextSync() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync", "--pumpsync-app-preview"])
        let start = app.buttons["SyncNowButton"]
        XCTAssertTrue(start.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(start.label, "Start first import")
        XCTAssertFalse(app.buttons["RecentSyncRow0"].exists)
        start.tap()
        let first = app.buttons["RecentSyncRow0"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertTrue(first.label.contains("6 records saved"), first.label)
        XCTAssertFalse(app.buttons["RecentSyncRow1"].exists)
        let again = app.buttons["SyncNowButton"]
        XCTAssertTrue(again.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertEqual(again.label, "Sync now")
        again.tap()
        XCTAssertTrue(app.buttons["RecentSyncRow1"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["RecentSyncRow2"].exists)
        XCTAssertTrue(again.isEnabled)
        attachScreenshot(named: "two-manual-imports", from: app)
    }

    func testWelcomeShowsRecordTypesAndKeepsThePrivacyNoteReachable() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-new-account"])
        let action = app.buttons["GetStartedButton"]
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 8))
        attachScreenshot(named: "welcome-first-view", from: app)
        let window = app.windowFrame
        for name in ["WelcomeInsulin", "WelcomeCarbohydrates", "WelcomePrivacy"] {
            let element = app.descendants(matching: .any)[name].firstMatch
            if UIApplication.shared.preferredContentSizeCategory == .large, window.height >= 667, window.width >= 375 {
                XCTAssertTrue(element.isHittable, name)
            } else {
                revealFormControl(element, in: app, above: action)
            }
            XCTAssertTrue(element.exists, name)
            if name == "WelcomePrivacy" {
                XCTAssertTrue(element.label.contains("Keychain"), element.debugDescription)
            } else if UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory {
                attachScreenshot(named: "welcome-\(name)", from: app)
            }
            XCTAssertLessThanOrEqual(element.frame.maxY, action.frame.setupContentMaxY, "\(name) should end above Get started")
        }
        XCTAssertTrue(action.isHittable)
        attachScreenshot(named: "welcome-privacy", from: app)
    }

    func testSettingsCanConfirmTheStandardChoiceBeforeTheFirstImport() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-concentration-setup",
            "--pumpsync-screenshot-initial-sync"
        ])
        let confirm = app.buttons["ConfirmConcentrationButton"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        navigate(to: "Settings", in: app)
        let link = app.buttons["InsulinConcentrationLink"]
        revealFormControl(link, in: app)
        attachScreenshot(named: "settings-before-confirmation", from: app)
        let summary = [link.label, link.value as? String].compactMap { $0 }.joined(separator: " ")
        XCTAssertTrue(summary.contains("Not set"), summary)
        link.tap()
        let standard = app.buttons["Concentration-U-100"]
        revealFormControl(standard, in: app)
        XCTAssertFalse(standard.isSelected, "The setup suggestion is not a saved choice")
        attachScreenshot(named: "settings-no-saved-concentration", from: app)
        let originalCenter = standard.frame.midY
        standard.tap()
        XCTAssertTrue(standard.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(standard.isHittable)
        XCTAssertEqual(standard.frame.midY, originalCenter, accuracy: 2)
        XCTAssertTrue(app.visibleContentFrame().contains(CGPoint(x: standard.frame.midX, y: standard.frame.midY)))
        attachScreenshot(named: "settings-standard-selected", from: app)
        navigate(to: "Sync", in: app)
        XCTAssertTrue(app.buttons["Start first import"].waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.exists)
        XCTAssertFalse(app.buttons["RecentSyncRow0"].exists)
        attachScreenshot(named: "settings-confirmed-before-import", from: app)
    }

    func testUnreadableConcentrationNeedsAChoiceBeforeAnExistingAccountCanSync() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-invalid-concentration"])
        let sync = app.buttons["SyncNowButton"]
        XCTAssertTrue(sync.waitForExistence(timeout: 5))
        XCTAssertFalse(sync.isEnabled)
        let attention = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "Needs attention", "!")
        XCTAssertTrue(attention.evaluate(with: app.tabDestination("Sync")))
        navigate(to: "Settings", in: app)
        tapNavigationLink("Support and diagnostics", in: app)
        let inspect = app.buttons["Inspect source data"]
        let reason = app.staticTexts["InspectSourceDataUnavailableReason"]
        XCTAssertTrue(inspect.waitForExistence(timeout: 5))
        XCTAssertFalse(inspect.isEnabled)
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        XCTAssertTrue(reason.label.contains("insulin concentration"))

        navigate(to: "Sync", in: app)
        let review = app.buttons["ReviewConcentration"]
        revealFormControl(review, in: app)
        attachScreenshot(named: "unreadable-concentration", from: app)
        review.tap()
        let standard = app.buttons["Concentration-U-100"]
        revealFormControl(standard, in: app)
        XCTAssertFalse(standard.isSelected, "An unreadable setting is not a U-100 selection")
        standard.tap()
        XCTAssertTrue(standard.wait(for: \.isSelected, toEqual: true, timeout: 5))
        tapNavigationLink("How insulin conversion works", in: app)
        tapBack(in: app)
        tapBack(in: app)
        XCTAssertTrue(sync.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(review.exists)
        XCTAssertFalse(attention.evaluate(with: app.tabDestination("Sync")))
        XCTAssertFalse(app.buttons["Start first import"].exists)
        navigate(to: "Settings", in: app)
        XCTAssertTrue(inspect.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(reason.exists)
    }

    func testUnboundConcentrationRequiresAnExplicitChoiceBeforeTheFirstImport() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-unbound-concentration",
            "--pumpsync-screenshot-initial-sync"
        ])
        let confirm = app.buttons["ConfirmConcentrationButton"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.isEnabled)
        XCTAssertFalse(app.buttons["Start first import"].exists)
        for value in ["U-100", "U-200", "U-500"] {
            let choice = app.buttons["Concentration-\(value)"]
            revealFormControl(choice, in: app, above: confirm)
            XCTAssertFalse(choice.isSelected)
        }
        attachScreenshot(named: "unbound-concentration-review", from: app)
        let standard = app.buttons["Concentration-U-100"]
        revealFormControl(standard, in: app, above: confirm, searchingUp: true)
        standard.tap()
        XCTAssertTrue(confirm.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["Start first import"].waitForExistence(timeout: 5))
    }

    func testSetupConfirmsANonStandardConcentrationBeforeHistory() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-concentration-setup",
            "--pumpsync-screenshot-initial-sync"
        ])
        let progress = app.descendants(matching: .any)["SetupProgress"].firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, "Step 3 of 4, Confirm insulin")
        let standard = app.buttons["Concentration-U-100"]
        let concentrated = app.buttons["Concentration-U-500"]
        let continueButton = app.buttons["ConfirmConcentrationButton"]
        // At the largest text sizes the header fills the screen and the rows load only when scrolled to.
        revealFormControl(standard, in: app, above: continueButton)
        XCTAssertTrue(standard.wait(for: \.isSelected, toEqual: true, timeout: 5), "U-100 is the standard choice")
        attachScreenshot(named: "setup-concentration", from: app)
        // On compact screens the link sits below the fold, under the pinned Continue.
        let conversion = app.buttons["InsulinConversionLink"]
        revealFormControl(conversion, in: app, above: continueButton)
        XCTAssertTrue(conversion.isHittable)
        revealFormControl(concentrated, in: app, above: continueButton, searchingUp: true)
        concentrated.tap()
        let confirmation = app.alerts["Use U-500?"]
        let use = confirmation.buttons["Use U-500"]
        XCTAssertTrue(use.waitForExistence(timeout: 5), "A non-standard concentration asks for confirmation")
        XCTAssertTrue(app.staticTexts["Use U-500?"].exists, "Setup asks without mentioning future imports")
        XCTAssertFalse(app.staticTexts["Use U-500 for future imports?"].exists)
        XCTAssertTrue(confirmation.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "5 times the reported insulin to Apple Health")).firstMatch.exists)
        attachScreenshot(named: "setup-concentration-confirm", from: app)
        confirmation.buttons["Cancel"].tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 5))
        revealFormControl(standard, in: app, above: continueButton, searchingUp: true)
        XCTAssertTrue(standard.wait(for: \.isSelected, toEqual: true, timeout: 5), "Cancel keeps the standard choice")
        revealFormControl(concentrated, in: app, above: continueButton)
        concentrated.tap()
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        use.tap()
        XCTAssertTrue(concentrated.wait(for: \.isSelected, toEqual: true, timeout: 5))
        continueButton.tap()
        XCTAssertTrue(app.buttons["Start first import"].waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, "Step 4 of 4, Choose history")
        let summary = app.staticTexts["With U-500, PumpSync multiplies every insulin amount in this range by 5."]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        attachScreenshot(named: "first-import-factor", from: app)
        navigate(to: "Settings", in: app)
        tapNavigationLink("Insulin concentration", in: app)
        let savedChoice = app.buttons["Concentration-U-500"]
        revealFormControl(savedChoice, in: app)
        XCTAssertTrue(
            savedChoice.wait(for: \.isSelected, toEqual: true, timeout: 5),
            "The setup choice is the saved concentration")
    }

    func testUnavailableHealthAfterSetupCanBeRecheckedFromTheDashboard() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-health-unavailable"])
        let title = app.staticTexts["SyncProgressTitle"]
        XCTAssertTrue(title.wait(for: \.label, toEqual: "Apple Health is unavailable", timeout: 5))
        XCTAssertFalse(app.buttons["SyncNowButton"].isEnabled)
        let review = app.buttons["SyncStatusAction"]
        revealFormControl(review, in: app)
        review.tap()
        let retry = app.buttons["CheckHealthAccessAgain"]
        revealFormControl(retry, in: app)
        retry.tap()
        XCTAssertTrue(app.staticTexts["HealthUnavailable"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["OpenHealthApp"].exists)
    }

    func testUnavailableHealthOffersRecheckWithoutSendingPeopleToHealth() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync", "--pumpsync-screenshot-health-unavailable"])
        let retry = app.buttons["CheckHealthAccessAgain"]
        XCTAssertTrue(retry.wait(for: \.isHittable, toEqual: true, timeout: 5))
        retry.tap()
        assertHealthHeading("Apple Health is unavailable", above: retry, in: app)
        attachScreenshot(named: "setup-health-unavailable", from: app)
        XCTAssertFalse(app.buttons["OpenHealthApp"].exists)
        XCTAssertFalse(app.buttons["AllowHealthAccessButton"].exists)
        navigate(to: "Settings", in: app)
        tapNavigationLink("Apple Health", in: app)
        let status = app.staticTexts["HealthUnavailable"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.isHittable)
        XCTAssertFalse(app.staticTexts["PumpSync can write"].exists)
        XCTAssertFalse(app.buttons["OpenHealthApp"].exists)
        XCTAssertFalse(app.staticTexts["Change access in the Health app"].exists)
        revealFormControl(retry, in: app)
        attachScreenshot(named: "settings-health-unavailable", from: app)
    }

    func testFailedHealthRequestExplainsRetryAndCanContinue() {
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-health-setup", "--pumpsync-screenshot-initial-sync",
            "--pumpsync-screenshot-health-error"
        ])
        let request = app.buttons["AllowHealthAccessButton"]
        XCTAssertTrue(request.wait(for: \.isHittable, toEqual: true, timeout: 5))
        // Start the request after scrolling. Its result must bring the new heading into view.
        let connection = app.descendants(matching: .any)["SetupConnectedAccount"].firstMatch
        revealFormControl(connection, in: app, above: request)
        request.tap()
        assertHealthHeading("Access request failed", above: request, in: app)
        attachScreenshot(named: "setup-health-retry", from: app)
        let message = app.staticTexts["PumpSync couldn’t request Apple Health access. Try again."]
        revealFormControl(message, in: app, above: request)
        XCTAssertTrue(request.isEnabled)
        request.tap()
        XCTAssertTrue(app.buttons["ConfirmConcentrationButton"].waitForExistence(timeout: 5))
        XCTAssertFalse(message.exists)
    }

    func testSetupExplainsHealthAccessThatIsOff() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-health-off", "--pumpsync-screenshot-initial-sync"])
        let openHealth = app.buttons["OpenHealthApp"]
        XCTAssertTrue(openHealth.wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertHealthHeading("Apple Health access is off", above: openHealth, in: app)
        XCTAssertEqual(app.descendants(matching: .any)["SetupProgress"].firstMatch.label, "Step 2 of 4, Apple Health")
        attachScreenshot(named: "setup-health-off-heading", from: app)
        let step = app.descendants(matching: .any)["HealthAccessStep1"].firstMatch
        revealFormControl(step, in: app, above: openHealth)
        let destination = UIDevice.current.userInterfaceIdiom == .pad ? "Profile" : "picture or initials"
        XCTAssertTrue(step.label.contains("Summary") && step.label.contains(destination), step.label)
        attachScreenshot(named: "setup-health-profile", from: app)
        let choice = app.descendants(matching: .any)["HealthAccessStep3"].firstMatch
        revealFormControl(choice, in: app, above: openHealth)
        XCTAssertTrue(choice.label.contains("Insulin Delivery, Carbohydrates, or both"), choice.label)
        // On compact screens the Health app steps push Check again below the fold.
        let checkAgain = app.buttons["CheckHealthAccessAgain"]
        revealFormControl(checkAgain, in: app, above: openHealth)
        XCTAssertTrue(checkAgain.isHittable)
        XCTAssertFalse(app.buttons["AllowHealthAccessButton"].exists, "iOS asks only once")
        attachScreenshot(named: "setup-health-off", from: app)
    }

    private func assertHealthHeading(_ expected: String, above action: XCUIElement, in app: XCUIApplication) {
        let heading = app.staticTexts["SetupTitle"]
        XCTAssertTrue(heading.wait(for: \.label, toEqual: expected, timeout: 5))
        XCTAssertTrue(heading.isHittable)
        XCTAssertGreaterThanOrEqual(heading.frame.minY, app.windowFrame.minY)
        XCTAssertLessThanOrEqual(heading.frame.maxY, action.frame.setupContentMaxY)
    }

    private func revisit(_ number: Int, _ description: String, above action: String, in app: XCUIApplication) {
        let progress = app.descendants(matching: .any)["SetupProgress"].firstMatch
        let step = app.buttons["SetupStep-\(number)"]
        if usesSetupDisclosure {
            let disclosure = app.buttons["SetupProgress"]
            revealFormControl(disclosure, in: app, searchingUp: true)
            disclosure.tap()
            let button = app.buttons[action]
            revealFormControl(step, in: app, above: button)
            XCTAssertLessThanOrEqual(step.frame.maxY, button.frame.setupContentMaxY)
            if number == 3 { attachScreenshot(named: "review-setup-steps", from: app) }
        } else {
            revealFormControl(step, in: app, searchingUp: true)
        }
        let window = app.windowFrame
        XCTAssertGreaterThanOrEqual(step.frame.minX, window.minX)
        XCTAssertLessThanOrEqual(step.frame.maxX, window.maxX)
        XCTAssertTrue(meetsMinimumHitTargetDimension(step.frame.height))
        if number < 4 { XCTAssertEqual(step.value as? String, "Completed") }
        step.tap()
        XCTAssertTrue(progress.wait(for: \.label, toEqual: "Step \(number) of 4, \(description)", timeout: 5))
    }

    func testSetupProgressRevisitsReachedStepsAndKeepsHistoryChoice() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync"])
        let lastRange = app.buttons["HistoryRange-pastTwoWeeks"]
        revealFormControl(lastRange, in: app, above: app.buttons["SyncNowButton"])
        lastRange.tap()

        revisit(3, "Confirm insulin", above: "SyncNowButton", in: app)
        revisit(2, "Apple Health", above: "ConfirmConcentrationButton", in: app)
        revisit(1, "Connect Tandem", above: "ContinueFromHealthButton", in: app)
        // The saved account action can be below the fold on compact screens.
        let edit = app.buttons["EditSavedTandemAccount"]
        revealFormControl(edit, in: app, above: app.buttons["ContinueFromTandemButton"])
        XCTAssertTrue(edit.isHittable)

        revisit(4, "Choose history", above: "ContinueFromTandemButton", in: app)
        revealFormControl(lastRange, in: app, above: app.buttons["SyncNowButton"])
        XCTAssertTrue(lastRange.isSelected)
    }

    func testRevisingAConfirmedConcentrationAlsoAppliesWhenUsingTheStepControl() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync"])
        let start = app.buttons["SyncNowButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        revisit(3, "Confirm insulin", above: "SyncNowButton", in: app)
        let choice = app.buttons["Concentration-U-200"]
        revealFormControl(choice, in: app, above: app.buttons["ConfirmConcentrationButton"])
        choice.tap()
        let use = app.alerts["Use U-200?"].buttons["Use U-200"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        use.tap()
        XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 5))

        revisit(4, "Choose history", above: "ConfirmConcentrationButton", in: app)
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(start.label, "Start first import")
        let summary = app.staticTexts["With U-200, PumpSync multiplies every insulin amount in this range by 2."]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        attachScreenshot(named: "review-import-conversion", from: app)
        navigate(to: "Settings", in: app)
        tapNavigationLink("Insulin concentration", in: app)
        revealFormControl(choice, in: app)
        XCTAssertTrue(choice.isSelected, "A confirmed change cannot be lost by returning through the step control")
        let standard = app.buttons["Concentration-U-100"]
        revealFormControl(standard, in: app, searchingUp: true)
        standard.tap()
        XCTAssertTrue(standard.wait(for: \.isSelected, toEqual: true, timeout: 5))
        navigate(to: "Sync", in: app)
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Start from now or include up to 14 days of pump history."].waitForExistence(timeout: 5))
    }

    func testLeavingTheAppDismissesConcentrationConfirmationsWithoutChangingTheChoice() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        if settings.state == .notRunning {
            addTeardownBlock { @MainActor in settings.terminate() }
        }
        for setup in [false, true] {
            let arguments = setup ? ["--pumpsync-screenshot-concentration-setup", "--pumpsync-screenshot-initial-sync"] : []
            let app = launchScreenshotFixture(launchArguments: arguments)
            if !setup {
                navigate(to: "Settings", in: app)
                tapNavigationLink("Insulin concentration", in: app)
            }
            let standard = app.buttons["Concentration-U-100"]
            let proposed = app.buttons["Concentration-U-200"]
            let primary = setup ? app.buttons["ConfirmConcentrationButton"] : nil
            revealFormControl(proposed, in: app, above: primary)
            proposed.tap()
            let use = app.buttons["Use U-200"].firstMatch
            XCTAssertTrue(use.waitForExistence(timeout: 5))
            // The simulated Home button can leave the app foregrounded on
            // a second display. Switch apps and require a real background state.
            settings.activate()
            XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 5))
            XCTAssertTrue(
                app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended,
                "PumpSync must leave the foreground with the confirmation open. State \(app.state.rawValue)")
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            XCTAssertTrue(use.waitForNonExistence(timeout: 5))
            revealFormControl(standard, in: app, above: primary, searchingUp: true)
            XCTAssertTrue(standard.isSelected)
            if let primary { XCTAssertTrue(primary.isEnabled) }
            attachScreenshot(named: setup ? "resumed-setup-selection" : "resumed-settings-selection", from: app)
            app.terminate()
        }
    }

    func testConcentrationChoicesHaveNativeSelectionAndAccessibleTargets() {
        let app = launchScreenshotFixture()
        navigate(to: "Settings", in: app)
        tapNavigationLink("Insulin concentration", in: app)
        XCTAssertTrue(app.navigationBars["Insulin concentration"].exists)
        let standard = app.buttons["Concentration-U-100"]
        XCTAssertTrue(standard.waitForExistence(timeout: 5))
        XCTAssertTrue(standard.isSelected)
        for (title, factor) in [("U-200", 2), ("U-500", 5)] {
            let choice = app.buttons["Concentration-\(title)"]
            revealFormControl(choice, in: app)
            XCTAssertTrue(
                meetsMinimumHitTargetDimension(choice.frame.height),
                "Choice target must be at least 44 points: \(choice.frame)")
            choice.tap()
            let confirm = app.buttons["Use \(title)"].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 5), "A non-standard concentration asks for confirmation")
            let effect = "\(factor) times the reported insulin to Apple Health"
            XCTAssertTrue(app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", effect)).firstMatch.exists)
            if title == "U-500" { attachScreenshot(named: "concentration-u500-confirmation", from: app) }
            dismissConfirmation(in: app)
            XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
            // At maximum text size iOS can recycle the first row while
            // a lower one is visible. Check each selection on screen.
            revealFormControl(choice, in: app)
            XCTAssertFalse(choice.isSelected)
            revealFormControl(standard, in: app, searchingUp: true)
            XCTAssertTrue(standard.wait(for: \.isSelected, toEqual: true, timeout: 5), "Cancel keeps the current setting")
        }
        let double = app.buttons["Concentration-U-200"]
        revealFormControl(double, in: app)
        double.tap()
        let useDouble = app.buttons["Use U-200"].firstMatch
        XCTAssertTrue(useDouble.waitForExistence(timeout: 5))
        useDouble.tap()
        XCTAssertTrue(double.wait(for: \.isSelected, toEqual: true, timeout: 5))
        attachScreenshot(named: "concentration-native-inline-selection", from: app)
        revealFormControl(standard, in: app, searchingUp: true)
        XCTAssertFalse(standard.isSelected, "Only one concentration may be selected")
        standard.tap()
        XCTAssertTrue(standard.wait(for: \.isSelected, toEqual: true, timeout: 5), "U-100 needs no confirmation")
        let conversion = app.buttons["How insulin conversion works"]
        revealFormControl(conversion, in: app)
        conversion.tap()
        XCTAssertTrue(app.navigationBars["Insulin conversion"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Current Selection"].exists)
        attachScreenshot(named: "review-insulin-conversion-overview", from: app)
        for (concentration, multiplier) in [("U-100", "1"), ("U-200", "2"), ("U-500", "5")] {
            let factor = app.descendants(matching: .any).matching(
                NSPredicate(
                    format: "label == %@ AND value == %@", concentration, "Multiply by \(multiplier)")
            ).firstMatch
            revealFormControl(factor, in: app)
            XCTAssertTrue(factor.isHittable, "Each conversion factor must be readable and accessible")
        }
        attachScreenshot(named: "review-insulin-conversion-factors", from: app)
        let finalGuidance = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label CONTAINS %@", "Confirm your concentration against your insulin prescription")
        ).firstMatch
        revealFormControl(finalGuidance, in: app)
        XCTAssertTrue(finalGuidance.isHittable)
        attachScreenshot(named: "review-insulin-conversion-final-guidance", from: app)
    }

    func testInitialImportPickerRemainsReachable() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync"])
        let action = app.buttons["SyncNowButton"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        let window = app.windowFrame
        let expectAllAtOnce =
            UIApplication.shared.preferredContentSizeCategory == .large && !UIAccessibility.isBoldTextEnabled
            && window.width >= 375 && window.height >= 667 && window.width < window.height
        for item in ["startFromNow", "pastTwoDays", "pastWeek", "pastTwoWeeks"] {
            let row = app.buttons["HistoryRange-\(item)"]
            if expectAllAtOnce {
                XCTAssertTrue(row.waitForExistence(timeout: 5))
            } else {
                revealFormControl(row, in: app, above: action)
            }
            XCTAssertTrue(row.isHittable, item)
            XCTAssertTrue(meetsMinimumHitTargetDimension(row.frame.height), "Small hit area for \(item)")
            XCTAssertGreaterThanOrEqual(row.frame.minX, window.minX, item)
            XCTAssertLessThanOrEqual(row.frame.maxX, window.maxX, item)
            XCTAssertGreaterThanOrEqual(row.frame.minY, window.minY, item)
            XCTAssertLessThanOrEqual(row.frame.maxY, action.frame.setupContentMaxY, "\(item) overlaps the pinned bar")
        }
        if expectAllAtOnce { attachScreenshot(named: "initial-import-all-choices", from: app) }
        let last = app.buttons["HistoryRange-pastTwoWeeks"]
        XCTAssertTrue(last.label.contains("14 days"))
        attachScreenshot(named: "initial-import-picker-reachable", from: app)
        last.tap()
        XCTAssertTrue(last.wait(for: \.isSelected, toEqual: true, timeout: 5))
    }

    /// Scrolled to the end, the last range and its footer stay above the pinned bar instead of behind the button.
    func testSetupActionBarKeepsScrolledContentAboveButton() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync"])
        let action = app.buttons["SyncNowButton"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        let last = app.buttons["HistoryRange-pastTwoWeeks"]
        revealFormControl(last, in: app, above: action)
        XCTAssertTrue(last.isHittable)
        XCTAssertTrue(last.label.contains("Past 14 days"))
        XCTAssertLessThanOrEqual(last.frame.maxY, action.frame.setupContentMaxY, "The last range must end above the action bar")
        let footer = app.staticTexts["SetupHistoryFooter"]
        revealFormControl(footer, in: app, above: action)
        XCTAssertTrue(footer.exists, "The last line must be reachable")
        XCTAssertTrue(footer.label.contains("once to your most recent pump"))
        XCTAssertTrue(footer.label.contains("Basal intervals use their end time"))
        XCTAssertTrue(footer.isHittable)
        XCTAssertLessThanOrEqual(footer.frame.maxY, action.frame.setupContentMaxY, "The footer ends above the action bar")
        attachScreenshot(named: "setup-action-bar-scrolled-to-end", from: app)
    }

    /// Confirmation dialogs present as popovers on current iOS: a phone may show no Cancel button.
    private func dismissConfirmation(in app: XCUIApplication) {
        let cancel = app.buttons["Cancel"].firstMatch
        let outside = app.otherElements["PopoverDismissRegion"].firstMatch
        if cancel.exists && cancel.isHittable {
            cancel.tap()
        } else if outside.exists {
            outside.tap()
        } else {
            app.navigationBars.firstMatch.staticTexts.firstMatch.tap()
        }
    }
}
