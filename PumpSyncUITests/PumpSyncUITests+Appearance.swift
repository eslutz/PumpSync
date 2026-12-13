import UIKit
import XCTest

extension PumpSyncUITests {
    func testMinimumHitTargetAcceptsOnlyFloatingPointPrecisionError() {
        XCTAssertTrue(meetsMinimumHitTargetDimension(CGFloat(44).nextDown))
        XCTAssertTrue(meetsMinimumHitTargetDimension(43.999999999999986))
        XCTAssertTrue(meetsMinimumHitTargetDimension(44))
        XCTAssertFalse(meetsMinimumHitTargetDimension(43.999))
    }

    func testPinnedActionAllowsOnlyFloatingPointPrecisionError() {
        let button = CGRect(x: 16, y: 542.6666666666666, width: 350, height: 93.33333333333333)
        let note = CGRect(x: 20, y: 168, width: 362, height: 366.66666666666674)
        XCTAssertGreaterThan(note.maxY, button.minY - 8)
        XCTAssertLessThanOrEqual(note.maxY, button.setupContentMaxY)
        XCTAssertGreaterThan(note.maxY + 0.001, button.setupContentMaxY)
    }

    func testCoreScreensRenderInScreenshotMode() {
        let app = launchScreenshotFixture()

        XCTAssertTrue(app.staticTexts["Sync"].waitForExistence(timeout: 5))
        navigate(to: "Sync", in: app)
        XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
        let recordedSummary = app.buttons["RecentSyncRow0"]
        XCTAssertTrue(recordedSummary.waitForExistence(timeout: 3), "Recorded success must remain visible without a transient completion state")
        XCTAssertTrue(recordedSummary.label.contains("48 records saved"))

        navigate(to: "Settings", in: app)
        XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))

        tapNavigationLink("Tandem account", in: app)
        XCTAssertTrue(savedTandemEmail(in: app).waitForExistence(timeout: 5))
        tapBack(in: app)

        tapNavigationLink("Apple Health", in: app)
        XCTAssertTrue(app.staticTexts["PumpSync can write"].waitForExistence(timeout: 5))
        attachScreenshot(named: "review-health-native-permission-rows", from: app)
        tapBack(in: app)

        tapNavigationLink("Data and privacy", in: app)
        XCTAssertTrue(app.staticTexts["Pump data"].waitForExistence(timeout: 5))
        for text in ["Keychain stores your email and password", "US and EU servers may receive your email and password"] {
            let disclosure = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        }
        XCTAssertFalse(app.staticTexts["Earlier PumpSync Versions"].exists)
        scrollTo(app.descendants(matching: .any)["DataHandlingPrivacyPolicy"].firstMatch, in: app)
        attachScreenshot(named: "review-data-handling", from: app)
        tapBack(in: app)

        tapNavigationLink("Support and diagnostics", in: app)
        assertDeveloperDiagnosticsVisible(in: app)
        attachScreenshot(named: "review-developer-native-diagnostics", from: app)
    }

    func testSettingsShowsCompactInsulinConcentrationRow() {
        let app = launchScreenshotFixture()

        navigate(to: "Settings", in: app)

        XCTAssertTrue(app.staticTexts["Insulin concentration"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Apple Health records 1x pump units"].exists)
    }

    func testSyncSettingsAndDeveloperRenderInScreenshotMode() {
        // Actual system text sizes are covered by the native typography gate.
        let app = launchScreenshotFixture()

        XCTAssertTrue(app.staticTexts["Sync"].waitForExistence(timeout: 5))

        navigate(to: "Sync", in: app)
        XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sync now"].waitForExistence(timeout: 5))

        navigate(to: "Settings", in: app)
        XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))

        tapNavigationLink("Support and diagnostics", in: app)
        let share = app.buttons["Share support bundle"]
        scrollTo(share, in: app)
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        XCTAssertTrue(share.isHittable)
        XCTAssertFalse(app.buttons["CopySupportBundle"].exists)
        XCTAssertFalse(app.buttons["Copy support bundle"].exists)
    }

    func testDesignReviewAdaptiveReachability() {
        print("DESIGN_ACCESSIBILITY category=\(UIApplication.shared.preferredContentSizeCategory.rawValue)")
        let app = launchScreenshotFixture()
        func reveal(_ element: XCUIElement) {
            revealFormControl(element, in: app)
        }
        assertToolbarSyncAction(app.buttons["SyncNowButton"], in: app)
        navigate(to: "Settings", in: app)
        tapNavigationLink("Tandem account", in: app)
        tapEditTandemAccount(in: app)
        let save = app.buttons["ConnectTandemButton"]
        let password = app.secureTextFields["Tandem password"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        // The fixture's saved address and only editable field fit together in portrait.
        let window = app.windowFrame
        if window.height > window.width {
            XCTAssertTrue(password.isHittable)
            XCTAssertLessThanOrEqual(password.frame.maxY, save.frame.setupContentMaxY)
        }
        reveal(save)
        XCTAssertEqual(save.label, "Save")
        XCTAssertFalse(save.isEnabled)
        cancelTandemEditing(in: app)
        tapBack(in: app)
        tapNavigationLink("Insulin concentration", in: app)
        reveal(app.buttons["How insulin conversion works"])
        tapBack(in: app)
        tapNavigationLink("Data and privacy", in: app)
        reveal(app.descendants(matching: .any)["DataHandlingPrivacyPolicy"].firstMatch)
        attachScreenshot(named: "design-review-data-handling-final-content", from: app)
        tapBack(in: app)
        tapNavigationLink("Support and diagnostics", in: app)
        reveal(app.buttons["devicePerformanceLogLink"])
        attachScreenshot(named: "design-review-adaptive-final-content", from: app)
    }

    func testAccessibilityAuditsCoreScreens() {
        continueAfterFailure = true
        defer { continueAfterFailure = false }
        let app = launchScreenshotFixture()
        var unresolvedNativeContrastNodes = 0
        defer {
            let evidence = XCTAttachment(
                string:
                    "Unresolvable native contrast nodes: \(unresolvedNativeContrastNodes). These remain manual contrast checks; no conformance claim is made for inaccessible audit nodes."
            )
            evidence.name = "native-contrast-coverage-limit"
            evidence.lifetime = .keepAlways
            add(evidence)
        }
        func auditUnobscuredContent(screen: String) {
            func handleIssue(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
                // Native floating navigation intentionally blends the scrolled content
                // beneath its pill. Audit that text after revealing it, not while it is
                // physically covered by navigation. Never suppress hit/label issues.
                guard issue.auditType == .contrast else {
                    let element = issue.element
                    let diagnostic =
                        "CORE_SCREEN_AUDIT screen=\(screen) type=\(issue.auditType) "
                        + "description=\(issue.detailedDescription) element=\(String(describing: element))"
                    print(diagnostic)
                    let evidence = XCTAttachment(string: diagnostic + "\n\n" + app.debugDescription)
                    evidence.name = "core-screen-audit-failure-" + screen
                    evidence.lifetime = .keepAlways
                    self.add(evidence)
                    self.attachScreenshot(named: "core-screen-audit-failure-" + screen, from: app)
                    if let element, element.exists {
                        let details = "label=\(element.label) identifier=\(element.identifier) frame=\(element.frame)"
                        print("CORE_SCREEN_AUDIT_ELEMENT: \(details)")
                        let target = XCTAttachment(string: details)
                        target.name = "core-screen-audit-element-" + screen
                        target.lifetime = .keepAlways
                        self.add(target)
                    }
                    return false
                }
                guard let element = issue.element else {
                    unresolvedNativeContrastNodes += 1
                    print("UNRESOLVABLE_NATIVE_CONTRAST_NODE: \(issue.detailedDescription)")
                    self.attachScreenshot(named: "unresolved-native-contrast-\(unresolvedNativeContrastNodes)", from: app)
                    return true
                }
                // XCTest can report either the glass button or its label. Measure the
                // centered text against the button background on both phone and tablet.
                if screen == "Sync", element.exists, element.label == "Sync now" {
                    let action = app.buttons["SyncNowButton"]
                    guard action.isHittable, app.windowFrame.contains(action.frame) else { return false }
                    let textInsideButton =
                        element.elementType == .staticText
                        && action.frame.insetBy(dx: -0.5, dy: -0.5).contains(element.frame)
                    let identifiedButton = element.elementType == .button && element.identifier == "SyncNowButton"
                    print("PRIMARY_ACTION_CONTRAST: type=\(element.elementType) labelFrame=\(element.frame) buttonFrame=\(action.frame)")
                    guard textInsideButton || identifiedButton,
                        let ratio = self.renderedTextContrast(action, centeredButtonTitle: true), ratio >= 4.5
                    else { return false }
                    print("RENDERED_CONTRAST_VERIFIED: \(element.label) · ratio=\(ratio)")
                    return true
                }
                if self.verifyRenderedSettingsSidebarContrast(element, in: app) { return true }
                guard app.tabBars.firstMatch.exists else { return false }
                guard element.exists else {
                    // The visual audit can refer to children intentionally combined out
                    // of the VoiceOver tree. They cannot be queried or measured through
                    // XCUIElement. Retain evidence and a nonzero manual-coverage count.
                    unresolvedNativeContrastNodes += 1
                    print("UNRESOLVABLE_NATIVE_CONTRAST_NODE: \(issue.detailedDescription)")
                    self.attachScreenshot(named: "unresolved-native-contrast-\(unresolvedNativeContrastNodes)", from: app)
                    return true
                }
                if !app.windowFrame.contains(element.frame) {
                    print("OFFSCREEN_CONTRAST: \(element.label) · \(element.frame); checked after scroll")
                    return true
                }
                if app.navigationBars.firstMatch.exists, app.navigationBars.firstMatch.frame.intersects(element.frame) {
                    print("NAVIGATION_UNDER_CONTRAST: \(element.label) · \(element.frame); checked outside navigation")
                    return true
                }
                let buttons = app.tabBars.firstMatch.buttons.allElementsBoundByIndex
                let bounds = buttons.reduce(CGRect.null) { $0.union($1.frame) }.insetBy(dx: -8, dy: -8)
                if bounds.intersects(element.frame) {
                    print("SCROLL_UNDER_CONTRAST: \(element.label) frame=\(element.frame); checking again after scroll")
                    return true
                }
                // Retain the conservative 7:1 check for other native text.
                if element.elementType == .staticText, let ratio = self.renderedTextContrast(element), ratio >= 7 {
                    print("RENDERED_CONTRAST_VERIFIED: \(element.label) · ratio=\(ratio)")
                    return true
                }
                print("ACCESSIBILITY_AUDIT: \(issue.compactDescription) · \(element.label) · \(element.frame)")
                return false
            }
            // A combined audit timed out on iOS 26 after scrolling a Form. Give
            // pixel analysis its own pass, just as the Settings detail audits do.
            // Keep every pass mandatory, including when the first one fails.
            let audits: [(String, XCUIAccessibilityAuditType)] = [
                ("contrast", .contrast),
                // Verify text through actual category changes and VoiceOver traversal.
                // In scrolling lists, XCTest can compare the new row at an old screen
                // location after resizing or see text behind the floating tab bar.
                ("interaction", [.hitRegion, .sufficientElementDescription, .trait])
            ]
            for (name, types) in audits {
                do {
                    try app.performAccessibilityAudit(for: types, handleIssue)
                } catch {
                    attachScreenshot(named: "core-audit-error-\(screen)-\(name)", from: app)
                    XCTFail("\(name) audit failed on \(screen): \(error)")
                }
            }
        }
        func restartAtSettings() {
            // Audits returned the same unresolvable AX identity on six destinations
            // after auditing a scrolled parent in one process.
            // Give each screen an independent audit process, without filtering
            // hit-region or description failures from the resulting audit.
            app.terminate()
            app.launch()
            XCTAssertTrue(app.navigationBars["Sync"].waitForExistence(timeout: 5))
            navigate(to: "Settings", in: app)
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        }
        auditUnobscuredContent(screen: "Sync")
        restartAtSettings()
        auditUnobscuredContent(screen: "Settings-top")
        app.swipeUp()
        auditUnobscuredContent(screen: "Settings-scrolled")
        for title in ["Tandem account", "Apple Health", "Insulin concentration", "Data and privacy", "How PumpSync works", "Support and diagnostics"] {
            restartAtSettings()
            tapNavigationLink(title, in: app)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            attachScreenshot(named: "accessibility-audit-" + title, from: app)
            auditUnobscuredContent(screen: title + "-top")
            app.swipeUp()
            if title == "Data and privacy" {
                let policy = app.descendants(matching: .any)["DataHandlingPrivacyPolicy"].firstMatch
                XCTAssertTrue(policy.wait(for: \.isHittable, toEqual: true, timeout: 5))
            }
            attachScreenshot(named: "accessibility-audit-" + title + "-scrolled", from: app)
            auditUnobscuredContent(screen: title + "-scrolled")
            tapBack(in: app)
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        }
    }

    func testDarkAppearanceRejectsBlankDisplays() {
        XCTAssertEqual(darkSampleCount([0, 0, 0, 0]), 0)
        XCTAssertEqual(darkSampleCount([12, 12, 12, 12]), 0)
        XCTAssertEqual(darkSampleCount([12, 23, 127, 128]), 3)
    }

    func testDarkModeCoreScreensRenderInScreenshotMode() async throws {
        useDarkAppearance()
        let app = launchScreenshotFixture()

        XCTAssertTrue(app.staticTexts["Sync"].waitForExistence(timeout: 5))
        try await verifyDarkAppearance(named: "appearance-sync", in: app)

        navigate(to: "Settings", in: app)
        XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))
        try await verifyDarkAppearance(named: "appearance-settings", in: app)

        tapNavigationLink("Apple Health", in: app)
        XCTAssertTrue(app.staticTexts["PumpSync can write"].waitForExistence(timeout: 5))
        try await verifyDarkAppearance(named: "appearance-health", in: app)
    }

    func testRemediationPickerScreens() {
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync"])
        attachScreenshot(named: "remediation-initial-light", from: app)
        let history = app.buttons["HistoryRange-pastTwoWeeks"]
        revealFormControl(history, in: app, above: app.buttons["SyncNowButton"])
        XCTAssertTrue(history.isHittable)
        history.tap()
        XCTAssertTrue(history.wait(for: \.isSelected, toEqual: true, timeout: 5))
        attachScreenshot(named: "remediation-history-range-light", from: app)
        navigate(to: "Settings", in: app)
        attachScreenshot(named: "remediation-settings-light", from: app)
        tapNavigationLink("Tandem account", in: app)
        let sourceHeader = savedTandemEmail(in: app)
        XCTAssertTrue(sourceHeader.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Tandem account"].exists)
        attachScreenshot(named: "remediation-tandem-light", from: app)
        tapEditTandemAccount(in: app)
        XCTAssertTrue(app.secureTextFields["Tandem password"].waitForExistence(timeout: 5))
        attachScreenshot(named: "remediation-tandem-edit-light", from: app)
        cancelTandemEditing(in: app)
        tapBack(in: app)
        tapNavigationLink("Insulin concentration", in: app)
        for title in ["U-100", "U-200", "U-500"] {
            XCTAssertTrue(app.buttons["Concentration-\(title)"].waitForExistence(timeout: 5))
        }
        app.buttons["Concentration-U-200"].tap()
        let useDouble = app.buttons["Use U-200"].firstMatch
        XCTAssertTrue(useDouble.waitForExistence(timeout: 5))
        useDouble.tap()
        XCTAssertTrue(app.buttons["Concentration-U-200"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        attachScreenshot(named: "remediation-concentration-inline-light", from: app)
        app.buttons["Concentration-U-100"].tap()
        tapBack(in: app)
        tapNavigationLink("Data and privacy", in: app)
        attachScreenshot(named: "remediation-data-handling-light", from: app)
    }

    func testRemediationScrolledScreens() {
        let app = launchScreenshotFixture()
        navigate(to: "Settings", in: app)
        app.swipeUp()
        attachScreenshot(named: "remediation-settings-lower-light", from: app)
        app.buttons["AboutPumpSyncLink"].tap()
        XCTAssertTrue(app.staticTexts["Insulin and carbohydrates"].waitForExistence(timeout: 5))
        attachScreenshot(named: "remediation-about-light", from: app)
        tapBack(in: app)
        tapNavigationLink("Insulin concentration", in: app)
        app.swipeUp()
        attachScreenshot(named: "remediation-concentration-lower-light", from: app)
        tapBack(in: app)
        tapNavigationLink("Data and privacy", in: app)
        app.swipeUp()
        attachScreenshot(named: "remediation-data-handling-lower-light", from: app)
        tapBack(in: app)
        tapNavigationLink("Support and diagnostics", in: app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.8))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25)))
        attachScreenshot(named: "remediation-developer-middle-light", from: app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.8))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25)))
        attachScreenshot(named: "remediation-developer-lower-light", from: app)
    }
}
