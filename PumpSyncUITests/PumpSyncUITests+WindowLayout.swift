import UIKit
import XCTest

extension PumpSyncUITests {
    /// iPad landscape puts the setup header beside its form and the Sync status beside History when the content beside
    /// the tab sidebar is at least 860 pt wide; portrait, and a narrower landscape such as iPad mini's, keep one centred
    /// column.
    func testIPadArrangesSetupAndSyncByWindowShape() throws {
        continueAfterFailure = true
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Two panes need an iPad-sized window") }
        let landscape = launchScreenshotFixture(
            orientation: .landscapeLeft,
            launchArguments: ["--pumpsync-screenshot-initial-sync"])
        let action = landscape.buttons["SyncNowButton"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        attachScreenshot(named: "ipad-landscape-setup-two-pane", from: landscape)
        let title = landscape.staticTexts["SetupTitle"]
        XCTAssertTrue(title.exists)
        let setupWidth = contentWidth(in: landscape)
        if setupWidth >= 864 {
            XCTAssertLessThan(title.frame.maxX, action.frame.minX, "The header sits in the left pane, the action in the right")
            XCTAssertTrue(landscape.buttons["HistoryRange-pastTwoWeeks"].isHittable)
        } else if setupWidth < 856 {
            XCTAssertLessThan(title.frame.maxY, action.frame.minY, "Below 860 pt the header stays above the action")
        }
        landscape.terminate()

        let home = launchScreenshotFixture(orientation: .landscapeLeft, launchArguments: ["--pumpsync-screenshot-sync-success"])
        let row = home.buttons["RecentSyncRow0"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        waitForWindowShape(landscape: true, in: home)
        attachScreenshot(named: "ipad-landscape-sync-two-pane", from: home)
        let status =
            home.staticTexts["SyncCompletionDetail"].exists
            ? home.staticTexts["SyncCompletionDetail"] : home.otherElements["SyncInlineStatus"]
        let homeWidth = contentWidth(in: home)
        if status.exists && homeWidth >= 864 {
            XCTAssertLessThan(status.frame.maxX, row.frame.minX, "The status card sits left of History")
        } else if status.exists && homeWidth < 856 {
            XCTAssertLessThan(status.frame.maxY, row.frame.minY, "Below 860 pt the status card stays above History")
        }
        row.tap()
        let saved = home.staticTexts["SyncSamplesSaved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        let detailRow = home.cells.containing(.staticText, identifier: "SyncSamplesSaved").firstMatch
        XCTAssertTrue(detailRow.exists)
        XCTAssertLessThanOrEqual(detailRow.frame.width, 561, "Pushed pages keep one 560 pt column beside the sidebar")
        home.terminate()

        let portrait = launchScreenshotFixture(orientation: .portrait, launchArguments: ["--pumpsync-screenshot-initial-sync"])
        let portraitAction = portrait.buttons["SyncNowButton"]
        XCTAssertTrue(portraitAction.waitForExistence(timeout: 5))
        waitForWindowShape(landscape: false, in: portrait)
        attachScreenshot(named: "ipad-portrait-setup-column", from: portrait)
        let window = portrait.windowFrame
        XCTAssertLessThanOrEqual(portraitAction.frame.width, 560 * 1.5, "Portrait keeps one capped column")
        XCTAssertEqual(portraitAction.frame.midX, window.midX, accuracy: 2, "The column is centred")
    }

    /// In two panes, History shows its placeholder while the first sync runs, so the right pane is never blank.
    func testIPadTwoPaneFirstSyncShowsHistoryPlaceholder() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Two panes need an iPad-sized window") }
        defer { restorePortraitIfNeeded() }
        let app = launchScreenshotFixture(
            orientation: .landscapeLeft,
            launchArguments: ["--pumpsync-screenshot-initial-sync", "--pumpsync-screenshot-syncing"])
        let title = app.staticTexts["SyncProgressTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        waitForWindowShape(landscape: true, in: app)
        guard contentWidth(in: app) >= 864 else { throw XCTSkip("This iPad's landscape keeps one column") }
        let placeholder = app.descendants(matching: .any)["EmptyHistory"].firstMatch
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5))
        XCTAssertLessThan(title.frame.maxX, placeholder.frame.minX, "The placeholder sits in the History pane")
        attachScreenshot(named: "ipad-first-sync-history-placeholder", from: app)
    }

    /// Rotating between one column and two panes leaves the Sync home as a fresh launch draws it: the large title opens
    /// again in the column, and in two panes the bar is inline and the status card starts level with the History heading,
    /// not below it. The pane check guards iPad, which hasn't shown the 35 pt offset seen on the iPhone Duo; XCTest
    /// can't rotate the Duo's inner screen.
    func testSyncHomeMatchesAFreshLaunchAfterRotating() throws {
        continueAfterFailure = true
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Two panes need an iPad-sized window") }
        defer { restorePortraitIfNeeded() }
        let arguments = ["--pumpsync-screenshot-sync-success"]
        let fresh = launchScreenshotFixture(orientation: .landscapeLeft, launchArguments: arguments)
        XCTAssertTrue(fresh.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
        waitForWindowShape(landscape: true, in: fresh)
        guard contentWidth(in: fresh) >= 864 else { throw XCTSkip("Landscape is too narrow for two panes on this device") }
        assertStatusCardBesideHistory(in: fresh, "A fresh landscape launch")
        let inlineBar = fresh.navigationBars["Sync"]
        XCTAssertTrue(inlineBar.exists, "Two panes show the inline title")
        let inlineBarHeight = inlineBar.frame.height
        fresh.terminate()

        let app = launchScreenshotFixture(orientation: .portrait, launchArguments: arguments)
        XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
        waitForWindowShape(landscape: false, in: app)
        let bar = app.navigationBars["Sync"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let freshBarHeight = largeTitleBarHeight(bar, inlineHeight: inlineBarHeight)
        XCTAssertGreaterThan(freshBarHeight, inlineBarHeight + 30, "A fresh portrait launch shows the large title")

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForWindowShape(landscape: true, in: app)
        assertStatusCardBesideHistory(in: app, "After rotating to landscape")
        XCTAssertEqual(bar.frame.height, inlineBarHeight, accuracy: 2, "Two panes show the inline title after rotating")
        attachScreenshot(named: "sync-home-rotated-to-two-panes", from: app)

        XCUIDevice.shared.orientation = .portrait
        waitForWindowShape(landscape: false, in: app)
        XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        attachScreenshot(named: "sync-home-rotated-to-one-column", from: app)
        let barHeight = largeTitleBarHeight(bar, inlineHeight: inlineBarHeight)
        XCTAssertGreaterThan(barHeight, inlineBarHeight + 30, "The large title opens again in one column")
        XCTAssertEqual(barHeight, freshBarHeight, accuracy: 2, "The bar is as tall as on a fresh launch")
    }

    /// Asserts that the Sync home shows the status card beside History, with the card's top above the bottom of the
    /// History heading: level with it, not a large title's inset below it.
    private func assertStatusCardBesideHistory(
        in app: XCUIApplication, _ moment: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let heading = app.staticTexts["RecentSyncsHeading"]
        let card = app.cells.containing(.any, identifier: "SyncInlineStatus").firstMatch
        for _ in 0..<20 {
            if card.exists && heading.exists && card.frame.maxX < heading.frame.minX {
                print("SYNC HOME \(moment): card \(card.frame), heading \(heading.frame)")
                XCTAssertLessThan(
                    card.frame.minY, heading.frame.maxY,
                    "\(moment), the status card starts level with History", file: file, line: line)
                return
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("\(moment), the Sync home does not show the status card beside History", file: file, line: line)
    }

    /// The navigation bar's height once it has grown at least 30 pt taller than the inline bar, or after 2 seconds.
    private func largeTitleBarHeight(_ bar: XCUIElement, inlineHeight: CGFloat) -> CGFloat {
        for _ in 0..<8 {
            if bar.frame.height > inlineHeight + 30 { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        print("SYNC HOME bar \(bar.frame.height), inline \(inlineHeight)")
        return bar.frame.height
    }

    /// On iPad, Settings shows the selected page beside the list, and the page stays open through rotation.
    func testIPadSettingsKeepsTheSelectedPageThroughRotation() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("The Settings split view needs an iPad") }
        defer { restorePortraitIfNeeded() }
        let app = launchScreenshotFixture(orientation: .landscapeLeft)
        XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
        waitForWindowShape(landscape: true, in: app)
        navigate(to: "Settings", in: app)
        let support = app.buttons["DeveloperLink"]
        XCTAssertTrue(support.waitForExistence(timeout: 5))
        // The first page is chosen for the empty detail column.
        XCTAssertTrue(savedTandemEmail(in: app).waitForExistence(timeout: 5), "Tandem account opens by default")
        tapEditTandemAccount(in: app)
        let passwordCell = app.cells.containing(.secureTextField, identifier: "Tandem password").firstMatch
        let save = app.buttons["ConnectTandemButton"]
        XCTAssertTrue(passwordCell.waitForExistence(timeout: 5))
        XCTAssertEqual(save.label, "Save")
        if passwordCell.frame.width <= 521 {
            XCTAssertEqual(save.frame.minX, passwordCell.frame.minX, accuracy: 2, "The pinned button shares the cards' edges")
            XCTAssertEqual(save.frame.maxX, passwordCell.frame.maxX, accuracy: 2, "The pinned button shares the cards' edges")
        }
        cancelTandemEditing(in: app)
        support.tap()
        let diagnostics = app.buttons["Inspect source data"]
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 5))
        XCTAssertTrue(support.isHittable, "The list stays beside the selected page")
        attachScreenshot(named: "ipad-settings-split-support", from: app)
        let row = app.cells.containing(.button, identifier: "Inspect source data").firstMatch
        XCTAssertTrue(row.exists)
        // The detail column scrolls under the list, so the row frame shows the cap only when the margin counts the list.
        XCTAssertLessThanOrEqual(row.frame.width, 521, "A Settings page is at most 520 pt wide in the detail column")

        XCUIDevice.shared.orientation = .portrait
        waitForWindowShape(landscape: false, in: app)
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 5), "Support is still open after rotating")
        attachScreenshot(named: "ipad-settings-portrait-support", from: app)
        if app.windowFrame.width >= 1000 {
            // Wide enough for the page cap beside the list: centred, at most 520 pt wide.
            XCTAssertLessThanOrEqual(row.frame.width, 521, "The page keeps its width cap after rotating")
        }

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForWindowShape(landscape: true, in: app)
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 5), "Support is still open after rotating back")

        // A page opened from a Settings page keeps the cap too.
        app.buttons["InsulinConcentrationLink"].tap()
        let explanationLink = app.buttons["How insulin conversion works"]
        XCTAssertTrue(explanationLink.waitForExistence(timeout: 5))
        explanationLink.tap()
        XCTAssertTrue(app.navigationBars["Insulin conversion"].waitForExistence(timeout: 5))
        // A full-width row that only the pushed page has; the Settings list beside it also shows "U-100".
        let factorRow = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label == %@ AND value == %@", "U-100", "Multiply by 1")
        ).firstMatch
        XCTAssertTrue(factorRow.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(
            factorRow.frame.minX, app.buttons["InsulinConcentrationLink"].frame.maxX,
            "The measured row is on the pushed page, beside the Settings list")
        XCTAssertLessThanOrEqual(factorRow.frame.width, 521, "Pushed Settings pages are at most 520 pt wide")
        XCTAssertGreaterThan(factorRow.frame.width, 300, "The measured row spans the page")
    }

    /// Settings keeps the pages opened from a Settings page when rotation switches it between its stack and split view.
    func testSettingsKeepsOpenedPagesWhenItSwitchesContainers() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Rotation switches Settings containers only on iPad") }
        defer { restorePortraitIfNeeded() }
        let app = launchScreenshotFixture(orientation: .portrait)
        XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
        waitForWindowShape(landscape: false, in: app)
        guard app.windowFrame.width < 760 else {
            throw XCTSkip("This iPad shows the Settings split view in portrait too, so rotating does not switch containers")
        }
        navigate(to: "Settings", in: app)
        tapNavigationLink("Insulin concentration", in: app)
        let explanationLink = app.buttons["How insulin conversion works"]
        revealFormControl(explanationLink, in: app)
        explanationLink.tap()
        let explanation = app.navigationBars["Insulin conversion"]
        XCTAssertTrue(explanation.waitForExistence(timeout: 5))

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForWindowShape(landscape: true, in: app)
        let concentration = app.buttons["InsulinConcentrationLink"]
        XCTAssertTrue(concentration.waitForExistence(timeout: 5))
        XCTAssertTrue(concentration.isHittable, "Landscape shows the list beside the page")
        XCTAssertTrue(explanation.waitForExistence(timeout: 5), "The opened page stays open in the split view")
        attachScreenshot(named: "ipad-settings-split-keeps-opened-page", from: app)

        XCUIDevice.shared.orientation = .portrait
        waitForWindowShape(landscape: false, in: app)
        XCTAssertTrue(explanation.waitForExistence(timeout: 5), "The opened page stays open back in the stack")
        tapBack(in: app)
        XCTAssertTrue(
            app.navigationBars["Insulin concentration"].waitForExistence(timeout: 5),
            "Back returns to the page it was opened from")
    }

    func testIPadSettingsRetainsDiagnosticDetailsAcrossLayouts() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Settings splits into columns on iPad") }
        defer { restorePortraitIfNeeded() }
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-diagnostics"])
        waitForWindowShape(landscape: false, in: app)
        navigate(to: "Settings", in: app)
        tapNavigationLink("Support and diagnostics", in: app)

        for (log, list, row, title, expected) in [
            ("devicePerformanceLogLink", "Performance", "Performance metrics", "Report", "CPU time, 1 sec"),
            ("appEventsLogLink", "App event log", "Manual sync completed", "App event", "Records received, 48")
        ] {
            tapNavigationLink(log, in: app)
            tapNavigationLink(row, in: app)
            let detail = app.navigationBars[title]
            XCTAssertTrue(detail.waitForExistence(timeout: 5))
            for landscape in [true, false] {
                XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
                waitForWindowShape(landscape: landscape, in: app)
                let name = log + (landscape ? "-landscape" : "-portrait")
                if !detail.waitForExistence(timeout: 5) { recordUIState(named: name + "-lost", in: app) }
                XCTAssertTrue(detail.exists, "Changing the Settings layout must keep the selected entry open")
                // LabeledContent exposes one combined value and separate, noninteractive text nodes.
                let measurement = app.staticTexts.matching(NSPredicate(format: "label == %@", expected)).firstMatch
                let height = UIFont.preferredFont(forTextStyle: .body).lineHeight
                revealEnd(of: measurement, in: app, minimumVisibleHeight: height)
                XCTAssertEqual(measurement.label, expected)
                XCTAssertGreaterThanOrEqual(measurement.frame.height, height * 0.85)
                attachScreenshot(named: name, from: app)
            }
            tapBack(in: app)
            XCTAssertTrue(app.navigationBars[list].waitForExistence(timeout: 5))
            tapBack(in: app)
            XCTAssertTrue(app.buttons[log].waitForExistence(timeout: 5))
        }
    }

    /// The docked keyboard must not make a portrait window look landscape and swap the setup step being typed into.
    func testIPadKeyboardKeepsSetupInOneColumn() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Only a wide iPad can reach two panes") }
        let app = launchScreenshotFixture(orientation: .portrait, launchArguments: ["--pumpsync-screenshot-new-account"])
        let start = app.buttons["GetStartedButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        waitForWindowShape(landscape: false, in: app)
        guard app.windowFrame.width >= 860 else {
            throw XCTSkip("A portrait window this narrow cannot reach two panes with the keyboard up")
        }
        revealFormControl(start, in: app)
        start.tap()
        let username = app.textFields["TandemSourceEmailField"]
        XCTAssertTrue(username.waitForExistence(timeout: 5))
        username.tap()
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: username)], timeout: 5) != .completed {
            recordUIState(named: "ipad-setup-username-after-first-tap", in: app)
            // The first tap after launch can only activate the window.
            username.tap()
        }
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: username)], timeout: 5),
            .completed, "The username field takes keyboard focus")
        // With a hardware keyboard connected, iPad shows only a shortcuts bar. Its keyboard button docks the full one,
        // which is what can make a portrait window shorter than it is wide.
        let keyboard = app.keyboards.firstMatch
        if keyboard.waitForExistence(timeout: 5), keyboard.frame.height < 200 {
            let show = keyboard.buttons.matching(
                NSPredicate(
                    format: "label CONTAINS[c] %@ OR identifier CONTAINS[c] %@",
                    "keyboard", "keyboard")
            ).firstMatch
            if show.exists { show.tap() }
        }
        var isDocked = false
        for _ in 0..<10 where !isDocked {
            isDocked = keyboard.exists && keyboard.frame.height >= 200
            if !isDocked { RunLoop.current.run(until: Date.now.addingTimeInterval(0.5)) }
        }
        guard isDocked else {
            recordUIState(named: "ipad-portrait-setup-no-docked-keyboard", in: app)
            throw XCTSkip("No full keyboard docked, so the window never became shorter than it is wide")
        }
        let window = app.windowFrame
        XCTAssertLessThan(window.width, window.height)
        XCTAssertGreaterThan(
            window.width, window.height - keyboard.frame.height,
            "The docked keyboard leaves the visible area wider than it is tall")
        // Check while the keyboard is docked: typing sends hardware key events, which can collapse it to the bar again.
        RunLoop.current.run(until: Date.now.addingTimeInterval(1))
        let title = app.staticTexts["SetupTitle"]
        XCTAssertTrue(title.exists)
        XCTAssertLessThan(title.frame.maxY, username.frame.minY, "The header stays above the fields in one column")
        XCTAssertTrue(username.value(forKey: "hasKeyboardFocus") as? Bool ?? false, "The field keeps keyboard focus")
        attachScreenshot(named: "ipad-portrait-setup-keyboard", from: app)
        let sample = "pilot"
        username.typeText(sample)
        // XCTest may still see a partial value as the keyboard changes size.
        // Wait for this exact input without retyping any missing characters.
        let complete = NSPredicate(format: "value == %@", sample)
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: complete, object: username)], timeout: 5)
        if result != .completed { recordUIState(named: "ipad-incomplete-username", in: app) }
        XCTAssertEqual(result, .completed, "The entire username must reach the field")
        XCTAssertEqual(username.value as? String, sample, "The field kept what was typed")
        attachScreenshot(named: "ipad-portrait-setup-typed", from: app)
    }

    private func restorePortraitIfNeeded() {
        if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
    }
}
