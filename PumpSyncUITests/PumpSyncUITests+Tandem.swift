import UIKit
import XCTest

extension PumpSyncUITests {
    func testConnectionRecoveryOpensTandemAccount() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-connection-failure"])
        let recovery = app.buttons["SyncStatusAction"]
        revealFormControl(recovery, in: app)
        XCTAssertEqual(recovery.label, "Reconnect to Tandem")
        XCTAssertFalse(app.buttons["SyncNowButton"].isEnabled, "Reconnect must come before retrying a rejected sign-in")
        XCTAssertEqual(app.staticTexts["SyncProgressTitle"].label, "Tandem sign-in needs updating")
        XCTAssertTrue(meetsMinimumHitTargetDimension(recovery.frame.height))
        attachScreenshot(named: "connection-recovery", from: app)
        recovery.tap()
        XCTAssertTrue(app.navigationBars["Sign in again"].waitForExistence(timeout: 5))
        XCTAssertTrue(savedTandemEmail(in: app).exists)
        XCTAssertFalse(app.textFields["TandemSourceEmailField"].exists)
        let password = app.secureTextFields["Tandem password"]
        let signIn = app.buttons["ConnectTandemButton"]
        XCTAssertEqual(signIn.label, "Sign in")
        revealFormControl(password, in: app, above: signIn)
        XCTAssertTrue(password.isHittable)
        attachScreenshot(named: "saved-account-reconnect", from: app)
    }

    func testUnreadableSignInRequiresConfirmationToResetSetup() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-unreadable-account"])
        checkTabAudits(in: app, tab: .sync) { pass in
            checkInvalidSignIn(in: app, pass: pass)
        }
    }

    private func checkInvalidSignIn(in app: XCUIApplication, pass: TabAuditPass) {
        let check = app.buttons["RetryKeychainRead"]
        let remove = app.buttons["RemoveInvalidSignIn"]
        XCTAssertTrue(check.waitForExistence(timeout: 8))
        attachScreenshot(named: "unreadable-sign-in-heading", from: app)
        auditTabContent(app, screen: "unreadable-sign-in", pass: pass, additional: [.trait, .elementDetection])
        scrollTo(check, in: app)
        XCTAssertTrue(check.isHittable)
        XCTAssertTrue(app.visibleContentFrame().contains(check.frame))
        check.tap()
        revealFormControl(remove, in: app)
        if remove.frame.maxY > app.visibleContentFrame().maxY { app.swipeUp() }
        XCTAssertTrue(app.visibleContentFrame().contains(remove.frame))
        XCTAssertTrue(meetsMinimumHitTargetDimension(check.frame.height))
        XCTAssertTrue(meetsMinimumHitTargetDimension(remove.frame.height))
        XCTAssertFalse(app.buttons["Sync now"].exists)
        XCTAssertFalse(app.buttons["GetStartedButton"].exists)
        attachScreenshot(named: "unreadable-sign-in", from: app)
        remove.tap()
        let effect = app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Records in Apple Health won’t change.")).firstMatch
        XCTAssertTrue(effect.waitForExistence(timeout: 5))
        attachScreenshot(named: "remove-invalid-sign-in-confirmation", from: app)
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 5))
        remove.tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["GetStartedButton"].waitForExistence(timeout: 5))
        XCTAssertFalse(check.exists)
    }

    func testCancelDuringValidationKeepsTheSavedAccount() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-preview", "loading"])
        navigate(to: "Settings", in: app)
        tapNavigationLink("Tandem account", in: app)
        let email = savedTandemEmail(in: app).value as? String
        XCTAssertNotNil(email)
        tapEditTandemAccount(in: app)
        let password = app.secureTextFields["Tandem password"]
        let save = app.buttons["ConnectTandemButton"]
        revealFormControl(password, in: app, above: save)
        password.tap()
        password.typeText("replacement-only\n")
        revealFormControl(save, in: app, dismissingPasswordPrompt: true)
        save.tap()
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: false, timeout: 5))
        cancelTandemEditing(in: app)
        XCTAssertEqual(savedTandemEmail(in: app).value as? String, email)
        XCTAssertTrue(app.staticTexts["Connected to Tandem"].exists)
        tapEditTandemAccount(in: app)
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(app.secureTextFields["Tandem password"].exists)
    }

    func testTandemManagementReauthenticatesTheSavedAccount() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-connection-failure"])
        navigate(to: "Settings", in: app)
        tapNavigationLink("Tandem account", in: app)
        XCTAssertTrue(app.staticTexts["Sign-in needed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Syncing is paused."].exists)
        XCTAssertFalse(app.buttons["Reconnect to Tandem"].exists)
        XCTAssertFalse(app.buttons["DisconnectTandemAccount"].exists)
        let email = savedTandemEmail(in: app).value as? String
        attachScreenshot(named: "tandem-account-sign-in-needed", from: app)
        openManageTandemConnection(in: app)
        let edit = app.buttons["EditSavedTandemAccount"]
        XCTAssertEqual(edit.label, "Sign in again")
        attachScreenshot(named: "tandem-manage-reconnect", from: app)
        edit.tap()
        let password = app.secureTextFields["Tandem password"]
        let save = app.buttons["ConnectTandemButton"]
        revealFormControl(password, in: app, above: save)
        XCTAssertEqual(savedTandemEmail(in: app).value as? String, email)
        XCTAssertFalse(app.textFields["TandemSourceEmailField"].exists)
        password.tap()
        password.typeText("synthetic-only\n")
        revealFormControl(save, in: app, dismissingPasswordPrompt: true)
        save.tap()
        revealFormControl(edit, in: app, dismissingPasswordPrompt: true)
        XCTAssertEqual(edit.label, "Update saved password")
        tapBack(in: app)
        XCTAssertTrue(app.staticTexts["Connected to Tandem"].waitForExistence(timeout: 5))
        XCTAssertEqual(savedTandemEmail(in: app).value as? String, email)
    }

    func testSavedAccountEditingCancelPreservesSavedSummary() throws {
        let app = launchScreenshotFixture()
        navigate(to: "Settings", in: app)
        tapNavigationLink("Tandem account", in: app)
        let email = try XCTUnwrap(savedTandemEmail(in: app).value as? String)
        XCTAssertFalse(email.isEmpty)
        XCTAssertFalse(app.secureTextFields["Tandem password"].exists)
        tapEditTandemAccount(in: app)
        let password = app.secureTextFields["Tandem password"]
        let save = app.buttons["ConnectTandemButton"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        XCTAssertEqual(save.label, "Save")
        let heading = savedTandemEmail(in: app)
        XCTAssertEqual(heading.value as? String, email)
        let contrast = try XCTUnwrap(renderedTextContrast(heading))
        print("SAVED_ACCOUNT heading contrast=\(contrast) password=\(password.frame) action=\(save.frame)")
        XCTAssertGreaterThanOrEqual(contrast, 4.5)
        attachScreenshot(named: "saved-password-first-view", from: app)
        revealFormControl(password, in: app, above: save)
        XCTAssertLessThanOrEqual(password.frame.maxY, save.frame.setupContentMaxY)
        XCTAssertFalse(app.buttons["TandemRegionPicker"].exists, "The region is detected at sign-in")
        XCTAssertEqual(password.value as? String, "Required")
        XCTAssertFalse(save.isEnabled)
        password.tap()
        password.typeText("unsaved-password\n")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(
            app.navigationBars.descendants(matching: .any).matching(identifier: "BackButton").firstMatch.exists,
            "Cancel is the only way out of editing")
        cancelTandemEditing(in: app)
        XCTAssertTrue(savedTandemEmail(in: app).waitForExistence(timeout: 3))
        XCTAssertFalse(password.exists)
        XCTAssertEqual(savedTandemEmail(in: app).value as? String, email)
        XCTAssertTrue(app.buttons["ManageTandemConnection"].exists)
        tapEditTandemAccount(in: app)
        revealFormControl(password, in: app, dismissingPasswordPrompt: true, above: save)
        assertEmptyField(password)
        XCTAssertFalse(save.isEnabled)
    }

    func testRevealedPasswordResetsWhenEmptiedAndClearsInBackground() throws {
        let app = launchScreenshotFixture()
        navigate(to: "Settings", in: app)
        tapNavigationLink("Tandem account", in: app)
        let email = try XCTUnwrap(savedTandemEmail(in: app).value as? String)
        tapEditTandemAccount(in: app)
        let password = app.secureTextFields["Tandem password"]
        let revealed = app.staticTexts["TandemPasswordPreview"]
        let show = app.buttons["Show password"]
        let save = app.buttons["ConnectTandemButton"]
        revealFormControl(password, in: app, above: save)
        XCTAssertFalse(show.isEnabled)
        password.tap()
        // typeText sends hardware events, which can hide a docked keyboard.
        let key = app.keyboards.firstMatch.keys["x"].firstMatch
        let softwareKey = key.wait(for: \.isHittable, toEqual: true, timeout: 3)
        if softwareKey { key.tap() } else { password.typeText("x") }
        show.tap()
        XCTAssertTrue(revealed.waitForExistence(timeout: 5))
        XCTAssertEqual(revealed.value as? String, "x")
        XCTAssertTrue(password.exists)
        XCTAssertFalse(app.textFields["Tandem password"].exists)
        assertPasswordPreview(revealed, in: app, withKeyboard: softwareKey)
        password.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(revealed.waitForNonExistence(timeout: 5), "Clearing a visible entry must secure the next one")
        XCTAssertFalse(show.isEnabled)
        XCTAssertFalse(save.isEnabled)

        // Switching visibility must not require another tap to resume typing.
        password.typeText("y")
        XCTAssertFalse(revealed.exists)
        show.tap()
        XCTAssertTrue(revealed.waitForExistence(timeout: 5))
        password.typeText("z")
        XCTAssertEqual(revealed.value as? String, "yz")
        let hide = app.buttons["Hide password"]
        XCTAssertTrue(hide.isHittable)
        XCTAssertTrue(hide.isEnabled)
        hide.tap()
        XCTAssertTrue(revealed.waitForNonExistence(timeout: 5))
        XCTAssertTrue(password.exists)
        XCTAssertTrue(save.isEnabled)
        password.typeText("w")
        show.tap()
        XCTAssertTrue(revealed.waitForExistence(timeout: 5))
        XCTAssertEqual(revealed.value as? String, "yzw")
        password.typeText("0123456789")
        XCTAssertEqual(revealed.value as? String, "yzw0123456789")
        attachScreenshot(named: "password-scroll-preview", from: app)

        backgroundAndReactivate(app)
        revealFormControl(password, in: app, dismissingPasswordPrompt: true, above: save)
        XCTAssertFalse(revealed.exists)
        assertEmptyField(password)
        XCTAssertFalse(show.isEnabled)
        XCTAssertFalse(save.isEnabled)
        XCTAssertEqual(savedTandemEmail(in: app).value as? String, email)
        attachScreenshot(named: "password-after-background", from: app)
    }

    private func assertPasswordPreview(_ revealed: XCUIElement, in app: XCUIApplication, withKeyboard: Bool) {
        let keyboard = app.keyboards.firstMatch
        let window = app.windowFrame
        let keyboardTop = keyboard.exists ? min(window.maxY, keyboard.frame.minY) : window.maxY
        let save = app.buttons["ConnectTandemButton"].frame
        let field = app.secureTextFields["Tandem password"]
        print("PASSWORD_PREVIEW key=\(withKeyboard) field=\(field.frame) preview=\(revealed.frame) action=\(save) keyboardY=\(keyboardTop)")
        attachScreenshot(named: "password-preview-typing", from: app)
        XCTAssertTrue(field.value(forKey: "hasKeyboardFocus") as? Bool ?? false)
        let hide = app.buttons["Hide password"]
        XCTAssertTrue(hide.isHittable)
        let top = app.visibleContentFrame().minY
        let bottom = min(save.setupContentMaxY, keyboardTop)
        for element in [revealed, field, hide] {
            XCTAssertGreaterThanOrEqual(element.frame.minY, top)
            XCTAssertLessThanOrEqual(element.frame.maxY, bottom)
        }
    }

    func testTandemSignInFieldsAndRegionalDisclosureAreReachable() throws {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-new-account"])
        let start = app.buttons["GetStartedButton"]
        XCTAssertTrue(start.wait(for: \.isHittable, toEqual: true, timeout: 5))
        start.tap()
        let connect = app.buttons["ConnectTandemButton"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        XCTAssertFalse(connect.isEnabled)
        let disclosure = app.staticTexts["TandemRegionDisclosure"]
        let category = UIApplication.shared.preferredContentSizeCategory
        let window = app.windowFrame
        if category == .large, !UIAccessibility.isBoldTextEnabled, window.width >= 375, window.height >= 667 {
            XCTAssertTrue(disclosure.exists)
            XCTAssertLessThanOrEqual(
                disclosure.frame.maxY, connect.frame.setupContentMaxY,
                "At standard text the entire note should appear above Connect without scrolling")
        }
        attachScreenshot(named: "sign-in-initial", from: app)
        try app.performAccessibilityAudit(for: [.hitRegion, .trait, .textClipped, .sufficientElementDescription])

        // Changing size in place can move fields under the native action bar.
        // Verify each real system size and measure contrast after revealing the text.
        let body = UIFont.preferredFont(forTextStyle: .body).lineHeight
        let footnote = UIFont.preferredFont(forTextStyle: .footnote).lineHeight
        let email = app.textFields["TandemSourceEmailField"]
        let password = app.secureTextFields["Tandem password"]
        for field in [email, password] {
            revealFormControl(field, in: app, above: connect)
            XCTAssertTrue(field.isHittable)
            XCTAssertEqual(field.placeholderValue, "Required")
            XCTAssertGreaterThanOrEqual(field.frame.height, 0.85 * body)
            XCTAssertLessThanOrEqual(field.frame.maxY, connect.frame.setupContentMaxY)
        }
        XCTAssertEqual(email.label, "Tandem Source email")
        attachScreenshot(named: "sign-in-fields", from: app)

        revealFormControl(disclosure, in: app, above: connect)
        XCTAssertTrue(disclosure.isHittable)
        for phrase in ["Tandem’s US and EU servers", "email and password", "Keychain"] {
            XCTAssertTrue(disclosure.label.contains(phrase))
        }
        XCTAssertGreaterThanOrEqual(disclosure.frame.height, 0.85 * footnote)
        // A side rail does not necessarily expose a horizontal navigation bar.
        // Keep the whole note inside the window and at least one line clear of any top bar.
        XCTAssertTrue(window.contains(disclosure.frame), "The disclosure stays inside the visible window")
        XCTAssertGreaterThanOrEqual(disclosure.frame.maxY, app.visibleContentFrame().minY + footnote)
        XCTAssertLessThanOrEqual(disclosure.frame.maxY, connect.frame.setupContentMaxY)
        let buttonRatio = try XCTUnwrap(renderedTextContrast(connect, centeredButtonTitle: true))
        let noteRatio = try XCTUnwrap(renderedTextContrast(disclosure))
        print("SIGNIN_TEST category=\(category.rawValue) note=\(disclosure.frame) contrast=\(noteRatio) button=\(buttonRatio)")
        XCTAssertGreaterThanOrEqual(buttonRatio, 4.5)
        XCTAssertGreaterThanOrEqual(noteRatio, 4.5)
        attachScreenshot(named: "sign-in-disclosure", from: app)
    }

    func testFreshInstallConnectsDirectlyFromSync() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-new-account"])
        let account = app.buttons["GetStartedButton"]
        XCTAssertTrue(account.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(account.label, "Get started")
        XCTAssertTrue(app.staticTexts["Welcome to PumpSync"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["SetupProgress"].exists)
        XCTAssertFalse(app.buttons["Sync now"].exists)
        XCTAssertGreaterThan(account.frame.midY, app.windowFrame.midY)
        XCTAssertFalse(app.navigationBars.buttons["SyncNowButton"].exists)
        attachScreenshot(named: "setup", from: app)
        navigate(to: "Settings", in: app)
        XCTAssertTrue(app.buttons["TandemAccountLink"].exists)
        XCTAssertFalse(app.buttons["SubscriptionSettingsLink"].exists)
        XCTAssertFalse(app.textFields["Server URL"].exists)
        tapNavigationLink("Data and privacy", in: app)
        XCTAssertFalse(app.staticTexts["Earlier PumpSync Versions"].exists)
        navigate(to: "Sync", in: app)
        account.tap()
        let progress = app.descendants(matching: .any)["SetupProgress"].firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, "Step 1 of 4, Connect Tandem")
        XCTAssertFalse(app.buttons["SetupStep-4"].exists, "Setup cannot skip ahead to an unreached step")
        let save = app.buttons["ConnectTandemButton"]
        // Reveal the entire field above the pinned action before tapping it.
        let username = app.textFields["TandemSourceEmailField"]
        revealFormControl(username, in: app, above: save)
        XCTAssertEqual(username.label, "Tandem Source email")
        XCTAssertEqual(username.placeholderValue, "Required")
        attachScreenshot(named: "setup-before-sign-in", from: app)
        username.tap()
        username.typeText("fixture@example.invalid\n")
        let password = app.secureTextFields["Tandem password"]
        revealFormControl(password, in: app, above: save)
        password.tap()
        password.typeText("fixture-rejected\n")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertEqual(save.label, "Connect")
        attachScreenshot(named: "setup-connect", from: app)
        save.tap()
        let notice = app.descendants(matching: .any)["SetupNotice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "A rejected sign-in is explained in place")
        XCTAssertTrue(notice.label.contains("Tandem didn’t accept this sign-in"))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertEqual(save.label, "Try again")
        attachScreenshot(named: "setup-connect-rejected", from: app)
        let reset = app.descendants(matching: .any)["ResetTandemPassword"].firstMatch
        revealFormControl(reset, in: app, above: save)
        XCTAssertEqual(reset.label, "Reset password in Tandem Source")
        XCTAssertTrue(reset.isHittable)
        XCTAssertGreaterThanOrEqual(reset.frame.height, 44)
        attachScreenshot(named: "setup-password-reset", from: app)
        // A secure field clears when editing begins again.
        revealFormControl(password, in: app, above: save, searchingUp: true)
        password.tap()
        password.typeText("fixture-only\n")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        save.tap()
        XCTAssertTrue(
            app.buttons["ConnectTandemButton"].waitForNonExistence(timeout: 10),
            "A first connection returns to setup")
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, "Step 3 of 4, Confirm insulin")
        attachScreenshot(named: "direct-tandem-account-connected", from: app)
        let continueButton = app.buttons["ConfirmConcentrationButton"]
        // AutoFill may offer to save the new sign-in over the next step.
        revealFormControl(continueButton, in: app, dismissingPasswordPrompt: true)
        continueButton.tap()
        XCTAssertTrue(app.buttons["Start first import"].waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, "Step 4 of 4, Choose history")
    }

    func testTandemDraftClearsAllUnsavedFieldsOnBackAndTabExit() {
        for leaveByTab in [false, true] {
            let app = launchScreenshotFixture()
            navigate(to: "Settings", in: app)
            tapNavigationLink("Tandem account", in: app)
            let savedUsername = savedTandemEmail(in: app).value as? String
            let switchAccount = app.buttons["SwitchTandemAccount"]
            let connect = app.buttons["ConnectTandemButton"]
            openManageTandemConnection(in: app)
            revealFormControl(switchAccount, in: app)
            switchAccount.tap()
            let username = app.textFields["TandemSourceEmailField"]
            let password = app.secureTextFields["Tandem password"]
            revealFormControl(app.staticTexts["TandemRegionDisclosure"], in: app, above: connect)
            revealFormControl(username, in: app, above: connect, searchingUp: true)
            assertEmptyField(username)
            XCTAssertEqual(username.label, "Tandem Source email")
            replaceText(in: username, with: "unsaved@pumpsync.example\n", app: app)
            revealFormControl(password, in: app, above: connect)
            password.tap()
            password.typeText("unsaved-password\n")
            _ = dismissSyntheticPasswordPrompt(in: app)
            XCTAssertTrue(app.navigationBars.buttons["Cancel"].exists, "Editing a saved sign-in can be cancelled")

            if leaveByTab {
                navigate(to: "Sync", in: app)
                XCTAssertTrue(app.navigationBars["Sync"].waitForExistence(timeout: 5))
                reopenTandemAfterDiscardingPassword(using: app.buttons["Settings"].firstMatch, in: app, destination: "Manage connection")
                tapBack(in: app)
            } else {
                cancelTandemEditing(in: app)
            }
            XCTAssertTrue(savedTandemEmail(in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(savedTandemEmail(in: app).value as? String, savedUsername)
            XCTAssertFalse(password.exists)
            openManageTandemConnection(in: app)
            revealFormControl(switchAccount, in: app)
            switchAccount.tap()
            for field in [username, password] {
                revealFormControl(field, in: app, above: connect)
                assertEmptyField(field)
            }
            XCTAssertTrue(connect.isHittable)
            XCTAssertFalse(connect.isEnabled)
            app.terminate()
        }
    }

    func testFirstTimeTandemDraftIsDiscardedOnBack() {
        let app = launchScreenshotFixture()
        navigate(to: "Settings", in: app)
        tapNavigationLink("Tandem account", in: app)
        openManageTandemConnection(in: app)
        let remove = app.buttons["DisconnectTandemAccount"]
        revealFormControl(remove, in: app)
        remove.tap()
        let confirmation = app.alerts["Disconnect Tandem?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(confirmation.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Apple Health")).firstMatch.exists)
        attachScreenshot(named: "tandem-native-disconnect-alert", from: app)
        confirmation.buttons["Cancel"].tap()
        XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let edit = app.buttons["EditSavedTandemAccount"]
        revealFormControl(edit, in: app, searchingUp: true)
        XCTAssertEqual(edit.label, "Update saved password")
        revealFormControl(remove, in: app)
        remove.tap()
        confirmation.buttons["Disconnect"].tap()
        let username = app.textFields["TandemSourceEmailField"]
        let password = app.secureTextFields["Tandem password"]
        let connect = app.buttons["ConnectTandemButton"]
        XCTAssertTrue(username.waitForExistence(timeout: 5))
        replaceText(in: username, with: "unsaved@pumpsync.example", app: app)
        revealFormControl(password, in: app, above: connect)
        password.tap()
        password.typeText("unsaved-password\n")
        XCTAssertTrue(connect.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        leaveTandemAccountPage(in: app)
        reopenTandemAfterDiscardingPassword(using: app.buttons["TandemAccountLink"], in: app)
        revealFormControl(username, in: app, dismissingPasswordPrompt: true, above: connect)
        assertEmptyField(username)
        revealFormControl(password, in: app, above: connect)
        assertEmptyField(password)
        XCTAssertFalse(app.buttons["TandemRegionPicker"].exists)
        revealFormControl(connect, in: app, dismissingPasswordPrompt: true)
        XCTAssertEqual(connect.label, "Connect")
        XCTAssertFalse(connect.isEnabled)
    }

    private func reopenTandemAfterDiscardingPassword(
        using control: XCUIElement, in app: XCUIApplication,
        destination title: String = "Tandem account"
    ) {
        // AutoFill can present its sheet after Back has already exposed Settings.
        // Watch the sheet and the real navigation target until Tandem is visible.
        let destination = app.navigationBars[title]
        // On iPad the prompt is an alert, and while it is up each step waits up to a minute for the app to idle.
        let deadline = Date.now.addingTimeInterval(180)
        while Date.now < deadline {
            if dismissSyntheticPasswordPrompt(in: app) { continue }
            // On iPad the floating tab bar covers the middle of the navigation bar, so its Back button shows it is on top.
            if destination.exists && (destination.isHittable || destination.buttons["BackButton"].isHittable) {
                return
            } else if control.exists && control.isHittable {
                control.tap()
            } else {
                RunLoop.current.run(until: Date.now.addingTimeInterval(0.2))
            }
        }
        recordUIState(named: "could-not-reopen-tandem", in: app)
        XCTFail("The Tandem account screen must reopen after discarding a credential draft")
    }

    /// Leaves the Tandem account page: Back in the Settings stack, or another page in the iPad split view, where the
    /// list stays beside the page and there is no Back.
    private func leaveTandemAccountPage(in app: XCUIApplication) {
        _ = dismissSyntheticPasswordPrompt(in: app)
        // The list is hittable beside the page only in the split view; in the stack it is covered by the page.
        let otherPage = app.buttons["AppleHealthLink"]
        if otherPage.exists && otherPage.isHittable {
            otherPage.tap()
            XCTAssertTrue(app.navigationBars["Apple Health"].waitForExistence(timeout: 10))
        } else {
            tapBack(in: app)
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        }
        XCTAssertTrue(app.navigationBars["Tandem account"].waitForNonExistence(timeout: 5))
    }

    private func replaceText(in field: XCUIElement, with text: String, app: XCUIApplication) {
        revealFormControl(field, in: app, above: app.buttons["ConnectTandemButton"])
        field.tap()
        for surface in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            let tip = surface.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "sliding your finger across the letters")).firstMatch
            if tip.exists, surface.buttons["Continue"].exists { surface.buttons["Continue"].tap() }
        }
        let existing = field.value as? String ?? ""
        if existing != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
        }
        field.typeText(text)
    }

    private func assertEmptyField(_ field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        let value = field.value as? String ?? ""
        XCTAssertTrue(
            value.isEmpty || value == field.placeholderValue,
            "An abandoned edit must reload the empty saved field: \(field.identifier)")
    }
}
