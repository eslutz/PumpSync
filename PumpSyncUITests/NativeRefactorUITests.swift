import XCTest
import UIKit

@MainActor
final class NativeRefactorUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testToolbarSyncActionAndDetailsContainOrderedCounts() {
        let app = fixture()
        let progress = app.buttons["RecentSyncRow0"]
        let action = app.buttons["SyncNowButton"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertLessThan(action.frame.midY, progress.frame.minY)
        XCTAssertFalse(app.staticTexts["Insulin concentration"].exists)
        XCTAssertFalse(app.staticTexts["SyncRecordsReceived"].exists)
        capture("native-sync", app: app)
        open("RecentSyncRow0", app: app)
        let received = app.staticTexts["SyncRecordsReceived"]
        let saved = app.staticTexts["SyncSamplesSaved"]
        XCTAssertTrue(received.waitForExistence(timeout: 5))
        XCTAssertTrue(saved.exists)
        XCTAssertLessThan(received.frame.minY, saved.frame.minY)
        settings(app)
        open("InsulinConcentrationLink", app: app)
        XCTAssertTrue(app.navigationBars["Insulin concentration"].waitForExistence(timeout: 3))
    }

    func testSavedTandemAccountIsReachableFromSettings() {
        let app = fixture()
        settings(app)
        XCTAssertEqual(app.buttons.matching(identifier: "TandemAccountLink").count, 1)
        let account = app.buttons["TandemAccountLink"]
        let summary = [account.label, account.value as? String].compactMap { $0 }.joined(separator: " ")
        XCTAssertTrue(summary.contains("Connected"))
        XCTAssertTrue(summary.contains("US"))
        XCTAssertFalse(summary.contains("demo"))
        capture("native-settings", app: app)
        open("TandemAccountLink", app: app)
        XCTAssertTrue(app.buttons["ManageTandemConnection"].waitForExistence(timeout: 5))
        capture("native-tandem", app: app)
    }

    func testPerformanceShowsStructuredMeasurementsAndOptionalReportData() {
        let app = fixture()
        developer(app)
        open("devicePerformanceLogLink", app: app)
        open("Performance metrics", app: app)
        assertReadableText("This report may include multiple syncs.", app: app,
            bodyLineHeight: UIFont.preferredFont(forTextStyle: .subheadline).lineHeight,
            evidenceName: "native-typography-report-context")
        let lineHeight = UIFont.preferredFont(forTextStyle: .body).lineHeight
        revealEnd(of: app.staticTexts["From"].firstMatch, in: app, minimumVisibleHeight: lineHeight)
        revealEnd(of: app.staticTexts["Measurements"].firstMatch, in: app, minimumVisibleHeight: lineHeight)
        let cpu = app.staticTexts["PerformanceMeasurement-CPU time"]
        revealEnd(of: cpu, in: app, minimumVisibleHeight: lineHeight)
        XCTAssertTrue(app.staticTexts["CPU time"].exists)
        XCTAssertEqual(cpu.label, "CPU time, 1 sec")
        assertDiagnosticExportActions(app)
        XCTAssertFalse(app.staticTexts["DiagnosticRecordDetail"].exists)
        capture("native-performance", app: app)
        open("Report data", app: app)
        let detail = app.staticTexts["DiagnosticRecordDetail"].firstMatch
        revealEnd(of: detail, in: app, minimumVisibleHeight: lineHeight)
        XCTAssertFalse(detail.label.isEmpty)
    }

    func testEventsGroupStagesWithoutLosingTheirTimeline() {
        let app = fixture()
        developer(app)
        open("appEventsLogLink", app: app)
        XCTAssertTrue(app.staticTexts["Manual sync completed"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(identifier: "Manual sync completed").count, 1)
        XCTAssertFalse(app.staticTexts["Manual sync recovering"].exists)
        capture("native-events", app: app)
        open("Manual sync completed", app: app)
        XCTAssertTrue(app.staticTexts["Records received"].waitForExistence(timeout: 5))
        open("Recorded stages", app: app)
        XCTAssertTrue(app.staticTexts["Manual sync recovering"].waitForExistence(timeout: 3))
        capture("native-event-timeline", app: app)
    }

    func testHistoryAndSettingsTextFollowsSystemSize() {
        let app = fixture()
        let body = UIFont.preferredFont(forTextStyle: .body).lineHeight
        let footnote = UIFont.preferredFont(forTextStyle: .footnote).lineHeight
        let category = UIApplication.shared.preferredContentSizeCategory
        print("CORE_TYPOGRAPHY category=\(category.rawValue) body=\(body) footnote=\(footnote)")

        // Form rows move when text grows. Check the actual text and final
        // line after scrolling, even if the old frame is now offscreen.
        func verify(_ element: XCUIElement, _ name: String, minimumLine: CGFloat) {
            revealEnd(of: element, in: app, minimumVisibleHeight: minimumLine)
            XCTAssertGreaterThanOrEqual(ceil(element.frame.height), ceil(minimumLine * 0.85))
            print("CORE_TYPOGRAPHY \(name) frame=\(element.frame) label=\(element.label)")
            capture("native-type-" + name, app: app)
        }
        for (label, name) in [("Tandem · US", "tandem"), ("Apple Health", "health"), ("U-100", "concentration")] {
            let item = app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch
            verify(item, name, minimumLine: footnote)
        }
        verify(app.staticTexts["RecentSyncsHeading"], "history", minimumLine: UIFont.preferredFont(forTextStyle: .title3).lineHeight)
        let range = app.buttons["HistoryRangeMenu"]
        verify(range, "range", minimumLine: UIFont.preferredFont(forTextStyle: .subheadline).lineHeight)
        XCTAssertTrue(range.isHittable)
        XCTAssertEqual(range.value as? String, "Past 7 days")
        let row = app.buttons["RecentSyncRow0"]
        verify(row, "result", minimumLine: body)
        XCTAssertTrue(row.label.contains("48 records saved"))
        XCTAssertTrue(row.label.contains("48 received"))

        settings(app)
        open("AppleHealthLink", app: app)
        let health = app.buttons["OpenHealthApp"]
        verify(health, "open-health", minimumLine: body)
        XCTAssertTrue(health.isHittable)
        back(app)
        open("InsulinConcentrationLink", app: app)
        assertReadableText("Applies to future imports only. Your pump settings don’t change.",
            app: app, bodyLineHeight: footnote, evidenceName: "native-type-future-imports")
        back(app)
        verify(app.staticTexts["Help"].firstMatch, "help", minimumLine: footnote)
        open("DataHandlingLink", app: app)
        let privacy = app.descendants(matching: .any)["DataHandlingPrivacyPolicy"].firstMatch
        verify(privacy, "privacy", minimumLine: body)
        XCTAssertTrue(privacy.isHittable)
        back(app)
        open("DeveloperLink", app: app)
        assertReadableText("Share app and sync diagnostics for troubleshooting. Pump records and sign-in details are excluded.",
            app: app, bodyLineHeight: footnote, evidenceName: "native-type-privacy-note")
        back(app)
        verify(app.staticTexts["AppVersionFooter"], "version", minimumLine: footnote)
    }

    func testNativeTypographyAndFinalContentFollowSystemTextSize() {
        // The validation script changes the actual simulator setting before
        // starting this process. Do not inject a SwiftUI or launch-font override.
        let category = UIApplication.shared.preferredContentSizeCategory
        let bodyLineHeight = UIFont.preferredFont(forTextStyle: .body).lineHeight
        let standardBodyLineHeight = UIFont.preferredFont(forTextStyle: .body,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).lineHeight
        let environment = "NATIVE_TYPOGRAPHY category=\(category.rawValue) bodyLineHeight=\(bodyLineHeight) standardBodyLineHeight=\(standardBodyLineHeight)"
        print(environment)
        attachText(environment, named: "native-system-typography")

        let app = fixture(arguments: ["--pumpsync-screenshot-recent-syncs"])
        let saved = app.buttons["RecentSyncRow0"]
        revealEnd(of: saved, in: app, minimumVisibleHeight: bodyLineHeight)
        XCTAssertTrue(saved.label.contains("39 records saved"))
        // The whole tappable row must grow to fit its time and result.
        XCTAssertGreaterThanOrEqual(saved.frame.height, bodyLineHeight * 0.85)
        if category.isAccessibilityCategory {
            XCTAssertGreaterThan(bodyLineHeight, standardBodyLineHeight)
            XCTAssertGreaterThan(saved.frame.height, standardBodyLineHeight * 3)
        }
        let measurement = "NATIVE_TYPOGRAPHY samplesSavedHeight=\(saved.frame.height) category=\(category.rawValue)"
        print(measurement)
        attachText(measurement, named: "native-samples-saved-size")
        capture("native-typography-sync", app: app)
        let lastRun = app.buttons["RecentSyncRow4"]
        revealEnd(of: lastRun, in: app, minimumVisibleHeight: bodyLineHeight)
        XCTAssertTrue(lastRun.label.contains("Sync failed"))
        XCTAssertFalse(lastRun.label.contains("Background"))
        capture("native-typography-timeline-final-row", app: app)
        XCTAssertTrue(app.syncNowAction.wait(for: \.isHittable, toEqual: true, timeout: 5))

        settings(app)
        // Follow the Settings row order. At maximum text size, revealing a
        // later row can recycle earlier rows out of the accessibility tree.
        open("TandemAccountLink", app: app)
        XCTAssertTrue(app.navigationBars["Tandem account"].waitForExistence(timeout: 5))
        capture("native-typography-tandem-edit", app: app)
        assertReadableText("Manage connection", app: app, bodyLineHeight: bodyLineHeight,
            evidenceName: "native-typography-manage-connection")
        open("ManageTandemConnection", app: app)
        open("EditSavedTandemAccount", app: app)
        XCTAssertTrue(app.secureTextFields["Tandem password"].waitForExistence(timeout: 5))
        assertReadableText("PumpSync checks this sign-in with Tandem and saves it in Keychain on this device.",
            app: app, bodyLineHeight: bodyLineHeight, evidenceName: "native-typography-tandem-instructions")
        // Editing hides Back: Cancel returns to Manage connection first.
        let cancel = app.navigationBars.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.secureTextFields["Tandem password"].exists)
        back(app)
        XCTAssertTrue(app.navigationBars["Manage connection"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Tandem account"].waitForExistence(timeout: 5))
        back(app)

        open("AppleHealthLink", app: app)
        assertReadableText("PumpSync never reads Health data.",
            app: app, bodyLineHeight: bodyLineHeight, evidenceName: "native-typography-health-explanation")
        let finalStep = app.descendants(matching: .any)["HealthAccessStep3"].firstMatch
        revealEnd(of: finalStep, in: app, minimumVisibleHeight: bodyLineHeight)
        XCTAssertTrue(finalStep.label.contains("Turn each permission on or off."))
        capture("native-typography-health-access-steps", app: app)
        back(app)
        assertReadableText("U-100", app: app, bodyLineHeight: bodyLineHeight,
            evidenceName: "native-typography-settings-concentration")
        open("AboutPumpSyncLink", app: app)
        assertReadableText("Open Sync details for counts and times. Previously imported records are skipped to prevent duplicates.",
            app: app, bodyLineHeight: bodyLineHeight, evidenceName: "native-typography-about-final-paragraph")
    }

    func testAccessibilityAuditsTandemAndPerformance() {
        let app = fixture()
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let hasAffectedTopTabs = version.majorVersion == 27 && version.minorVersion == 2
            && UIDevice.current.userInterfaceIdiom == .pad && app.buttons["ToggleSideBar"].firstMatch.exists
        auditSettingsDetails(app, expectsSystemTabFindings: hasAffectedTopTabs)
        if hasAffectedTopTabs {
            // On 27.2 a minimal two-tab SwiftUI app reports two unattributed UILabel
            // findings with top tabs and zero with those tabs hidden. Audit the real
            // details again with the same content and no system tab strip.
            app.terminate()
            app.launchArguments.append("--pumpsync-audit-without-system-tabs")
            app.launch()
            auditSettingsDetails(app, expectsSystemTabFindings: false)
        }
    }

    private func auditSettingsDetails(_ app: XCUIApplication, expectsSystemTabFindings: Bool) {
        settings(app)
        open("TandemAccountLink", app: app)
        XCTAssertTrue(app.buttons["ManageTandemConnection"].waitForExistence(timeout: 5))
        capture("native-tandem-accessibility", app: app)
        audit(app, screen: "Tandem", expectsSystemTabFindings: expectsSystemTabFindings)

        // Keep the audit diagnostics independent between destinations.
        app.terminate()
        app.launch()
        settings(app)
        open("DeveloperLink", app: app)
        open("devicePerformanceLogLink", app: app)
        open("Performance metrics", app: app)
        let cpu = app.staticTexts["PerformanceMeasurement-CPU time"]
        XCTAssertTrue(cpu.waitForExistence(timeout: 5))
        XCTAssertEqual(cpu.label, "CPU time, 1 sec")
        assertDiagnosticExportActions(app)
        capture("native-performance-accessibility", app: app)
        audit(app, screen: "Performance", expectsSystemTabFindings: expectsSystemTabFindings)
    }

    private func audit(_ app: XCUIApplication, screen: String, expectsSystemTabFindings: Bool) {
        continueAfterFailure = true
        defer { continueAfterFailure = false }
        let checkingContentOnly = app.launchArguments.contains("--pumpsync-audit-without-system-tabs")
        if checkingContentOnly {
            XCTAssertFalse(app.buttons["arrow.triangle.2.circlepath"].firstMatch.exists,
                "The second audit must remove the system tab strip.")
        }
        var systemTabFindings = 0
        do {
            let auditTypes: [XCUIAccessibilityAuditType] = [.contrast,
                [.hitRegion, .textClipped, .dynamicType, .sufficientElementDescription]]
            for types in auditTypes {
                try app.performAccessibilityAudit(for: types) { issue in
                    let element = issue.element
                    let evidence = "NATIVE_DETAIL_AUDIT screen=\(screen) type=\(issue.auditType) "
                        + "description=\(issue.detailedDescription) element=\(String(describing: element))"
                    print(evidence)
                    self.attachText(evidence, named: "native-detail-audit-\(screen)")
                    if let element, element.exists {
                        self.attachText("label=\(element.label) identifier=\(element.identifier) frame=\(element.frame)",
                            named: "native-detail-audit-element-\(screen)")
                    }
                    self.attachText(app.debugDescription, named: "native-detail-audit-hierarchy-\(screen)")
                    if expectsSystemTabFindings, element == nil, issue.auditType == .dynamicType,
                        issue.detailedDescription == "User will not be able to change the font size of this UILabel" {
                        systemTabFindings += 1
                        return systemTabFindings <= 2
                    }
                    if issue.auditType == .contrast, let element,
                        self.verifyRenderedSettingsSidebarContrast(element, in: app) { return true }
                    return false
                }
            }
            if expectsSystemTabFindings {
                XCTAssertEqual(systemTabFindings, 2, "Reassess the measured iPadOS 27.2 top-tab behavior if it changes.")
            }
        } catch {
            XCTFail("\(screen) accessibility audit failed: \(error)")
        }
    }

    private func fixture(arguments: [String] = []) -> XCUIApplication {
        // A previous run can leave an iPad in landscape, where tabs move to a sidebar.
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--pumpsync-screenshot-mode", "--pumpsync-screenshot-diagnostics"] + arguments
        app.launchEnvironment["PUMPSYNC_SCREENSHOT_MODE"] = "1"
        app.launch()
        return app
    }

    private func settings(_ app: XCUIApplication) {
        let destination = app.tabDestination("Settings")
        XCTAssertTrue(destination.waitForExistence(timeout: 5), "Could not find the Settings tab")
        destination.tap()
    }

    private func developer(_ app: XCUIApplication) {
        settings(app)
        open("DeveloperLink", app: app)
    }

    private func assertDiagnosticExportActions(_ app: XCUIApplication) {
        let copy = app.buttons["CopyDiagnosticEntry"]
        var openedOverflow = false
        if !copy.isHittable {
            let fallback = app.buttons["DiagnosticExportActions"]
            let nativeOverflow = app.navigationBars.buttons["More"].firstMatch
            let overflow = fallback.exists ? fallback : nativeOverflow
            if !overflow.waitForExistence(timeout: 3) {
                attachText(app.debugDescription, named: "diagnostic-toolbar-hierarchy")
            }
            XCTAssertTrue(overflow.isHittable, "Native toolbar export actions must remain reachable")
            overflow.tap()
            openedOverflow = true
        }
        XCTAssertTrue(copy.waitForExistence(timeout: 3))
        XCTAssertTrue(copy.isEnabled)
        XCTAssertTrue(app.buttons["Share entry"].exists)
        if openedOverflow { app.tap() }
    }

    private func back(_ app: XCUIApplication) {
        let button = app.descendants(matching: .any).matching(identifier: "BackButton").firstMatch
        // In the iPad split view the Settings list stays beside the page, so there is no Back to tap.
        if !button.waitForExistence(timeout: 3), app.buttons["TandemAccountLink"].isHittable { return }
        XCTAssertTrue(button.exists)
        button.tap()
    }

    private func assertReadableText(_ text: String, app: XCUIApplication,
        bodyLineHeight: CGFloat, evidenceName: String) {
        let element = app.staticTexts.matching(NSPredicate(format: "label == %@", text)).firstMatch
        revealEnd(of: element, in: app, minimumVisibleHeight: bodyLineHeight)
        XCTAssertEqual(element.label, text)
        // SwiftUI reports pixel-aligned frames. On 27.2 a single body line measures
        // 20.33 or 20.5 pt against a fractional 20.64 pt minimum.
        XCTAssertGreaterThanOrEqual(ceil(element.frame.height), ceil(bodyLineHeight * 0.85))
        if UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory {
            let standard = UIFont.preferredFont(forTextStyle: .body,
                compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
            XCTAssertGreaterThan(element.frame.height, standard.lineHeight)
        }
        attachText("\(text)\nFrame: \(element.frame)", named: evidenceName + "-text")
        capture(evidenceName, app: app)
    }

    private func revealEnd(of element: XCUIElement, in app: XCUIApplication, minimumVisibleHeight: CGFloat) {
        // A paragraph can be taller than a compact screen at maximum text size.
        // Verify its final line is reachable rather than requiring the entire
        // paragraph to fit onscreen or treating native wrapping as clipping.
        for _ in 0..<20 {
            let navigationBar = app.navigationBars.firstMatch
            let tabBar = app.tabBars.firstMatch
            let navigationBottom = navigationBar.exists ? navigationBar.frame.maxY : app.frame.minY
            // Native Form footers can end exactly at the tab bar's edge.
            // Their text frame remains unobscured there; an extra margin
            // would incorrectly reject the final line at the scroll limit.
            let tabsTop = tabBar.exists && tabBar.frame.midY > app.frame.midY
                ? tabBar.frame.minY : app.frame.maxY - 8
            let action = app.buttons["SyncNowButton"]
            let isTopAction = action.exists && action.frame.midY < app.frame.midY
            let top = isTopAction ? max(navigationBottom, action.frame.maxY) : navigationBottom
            let bottom = action.exists && !isTopAction ? min(tabsTop, action.frame.minY) : tabsTop
            if element.exists {
                let frame = element.frame
                let finalLineHeight = min(minimumVisibleHeight, frame.height)
                if frame.width > 0, frame.height > 0, frame.maxY <= bottom,
                    frame.maxY - finalLineHeight >= top,
                    frame.minX >= app.frame.minX, frame.maxX <= app.frame.maxX {
                    print("NATIVE_TEXT_VISIBILITY frame=\(frame) top=\(top) bottom=\(bottom) finalLineHeight=\(finalLineHeight)")
                    return
                }
                // A long paragraph's center can remain outside the viewport
                // even when its final line is visible. Use line geometry here;
                // interactive controls are separately required to be hittable.
                let desiredEndY = bottom - finalLineHeight * 0.5
                let distanceToEnd = frame.maxY - desiredEndY
                let identity = element.identifier.isEmpty ? element.label : element.identifier
                // The identifier overload rejects long paragraph labels.
                let descendant = NSPredicate(format: "identifier == %@ OR label == %@", identity, identity)
                let containingScroll = app.scrollViews.containing(descendant).firstMatch
                let containingList = app.collectionViews.containing(descendant).firstMatch
                let scroll = containingList.exists ? containingList
                    : containingScroll.exists ? containingScroll
                    : app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch
                    : app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app
                let distance = min(0.4, max(0.08, abs(distanceToEnd) / max(1, scroll.frame.height)))
                let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                let finish = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5,
                    dy: 0.5 + (distanceToEnd < 0 ? distance : -distance)))
                start.press(forDuration: 0.05, thenDragTo: finish, withVelocity: .slow, thenHoldForDuration: 0.1)
            } else {
                app.swipeUp()
            }
        }
        attachText(app.debugDescription, named: "unreachable-final-line-hierarchy")
        capture("unreachable-final-line", app: app)
        XCTFail("Could not reveal the final line of \(element.label)")
    }

    private func open(_ identifier: String, app: XCUIApplication) {
        for _ in 0..<20 {
            let button = app.buttons[identifier].firstMatch
            let cell = app.cells.containing(.staticText, identifier: identifier).firstMatch
            let target = button.exists ? button : cell
            // Native Form rows can still be exposed beneath the floating tab
            // bar. Bring their center into content before XCTest taps it.
            let tabBar = app.tabBars.firstMatch
            let navigationBar = app.navigationBars.firstMatch
            let top = navigationBar.exists ? navigationBar.frame.maxY : app.frame.minY
            let bottom = tabBar.exists && tabBar.frame.midY > app.frame.midY
                ? tabBar.frame.minY - 8 : app.frame.maxY - 8
            let scroll = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch
                : app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app
            var distanceToCenter = scroll.frame.height * 0.25
            if target.exists {
                let center = target.frame.midY
                if target.isHittable && center >= top && center < bottom { target.tap(); return }
                distanceToCenter = center - (top + bottom) * 0.5
            }
            // Full swipes can alternate past a tall row at accessibility sizes.
            let distance = min(0.25, max(0.08, abs(distanceToCenter) / max(1, scroll.frame.height)))
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let finish = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5,
                dy: 0.5 + (distanceToCenter < 0 ? distance : -distance)))
            start.press(forDuration: 0.05, thenDragTo: finish, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        attachText(app.debugDescription, named: "unreachable-navigation-row-hierarchy")
        capture("unreachable-navigation-row", app: app)
        XCTFail("Could not reach \(identifier)")
    }

    private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachText(_ text: String, named name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
