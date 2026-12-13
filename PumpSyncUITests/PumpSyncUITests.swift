import UIKit
import XCTest

@MainActor
final class PumpSyncUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    var usesSetupDisclosure: Bool {
        let category = UIApplication.shared.preferredContentSizeCategory
        return category.isAccessibilityCategory || category == .extraExtraLarge || category == .extraExtraExtraLarge
    }

    /// The simulated Home button can leave the app foregrounded on a second display.
    /// Require a real background transition before testing what survives it.
    func backgroundAndReactivate(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        if settings.state == .notRunning {
            addTeardownBlock { @MainActor in settings.terminate() }
        }
        settings.activate()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 5), file: file, line: line)
        XCTAssertTrue(
            app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended,
            "PumpSync must leave the foreground. State \(app.state.rawValue)", file: file, line: line)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), file: file, line: line)
    }

    func testAppLaunches() {
        let app = launchScreenshotFixture()
        XCTAssertTrue(app.syncNowAction.waitForExistence(timeout: 5))
        navigate(to: "Settings", in: app)
        XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))
    }

    /// The action belongs to the native navigation bar even on short phone displays.
    func assertToolbarSyncAction(
        _ action: XCUIElement, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(action.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(action.isHittable, file: file, line: line)
        let bar = app.navigationBars.firstMatch
        XCTAssertTrue(
            bar.frame.insetBy(dx: 0, dy: -8).contains(action.frame), "Sync now stays in the navigation bar",
            file: file, line: line)
    }

    func meetsMinimumHitTargetDimension(_ dimension: CGFloat) -> Bool {
        // Accessibility frames can lose a few floating-point bits when their
        // coordinates are converted. Keep the 44-point requirement while
        // tolerating only numerical noise, not a visibly smaller hit target.
        dimension >= 44 - 1e-9
    }

    /// Register cleanup with XCTest so a stop-on-failure assertion cannot
    /// leave the next test or the simulator in a different appearance.
    func useDarkAppearance() {
        let previous = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = previous }
        print("APPEARANCE_BEFORE rawValue=\(previous.rawValue)")
        XCUIDevice.shared.appearance = .dark
    }

    /// Check the system setting and wait for the actual grouped surfaces to change.
    func verifyDarkAppearance(
        named name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let side = 24
        let deadline = ContinuousClock.now + .seconds(5)
        var screenshot = app.visibleScreenshot()
        var darkPixels = try darkPixelCount(in: screenshot, side: side)
        while darkPixels <= side * side / 2 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(150))
            screenshot = app.visibleScreenshot()
            darkPixels = try darkPixelCount(in: screenshot, side: side)
        }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        print("DARK_APPEARANCE screen=\(name) darkPixels=\(darkPixels) total=\(side * side)")
        XCTAssertEqual(XCUIDevice.shared.appearance, .dark, file: file, line: line)
        XCTAssertGreaterThan(darkPixels, side * side / 2, "Expected dark grouped surfaces on \(name)", file: file, line: line)
    }

    private func darkPixelCount(in screenshot: XCUIScreenshot, side: Int) throws -> Int {
        let image = try XCTUnwrap(screenshot.image.cgImage)
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let values = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return withExtendedLifetime(context) {
            darkSampleCount(UnsafeBufferPointer(start: values, count: side * side))
        }
    }

    /// An inactive display can return an entirely black bitmap, even in Light Mode.
    func darkSampleCount(_ samples: some Collection<UInt8>) -> Int {
        guard let first = samples.first, samples.contains(where: { $0 != first }) else { return 0 }
        return samples.count { $0 < 128 }
    }

    /// The width the app chooses its arrangement from: the window, less the iPad tab sidebar when it is showing. The tab
    /// rows are inset by the same amount on each side of the sidebar.
    func contentWidth(in app: XCUIApplication) -> CGFloat {
        let window = app.windowFrame
        let tab = app.cells.containing(.staticText, identifier: "Settings").firstMatch
        guard tab.exists, tab.frame.maxX < window.midX else { return window.width }
        return window.width - (tab.frame.maxX + tab.frame.minX)
    }

    /// Wait for the requested rotation. Reversing it on the first stale
    /// frame can interrupt the animation and make XCTest wait a full minute.
    func waitForWindowShape(
        landscape: Bool, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let window = app.windows.firstMatch
        var previousSize: CGSize?
        let deadline = ContinuousClock.now + .seconds(10)
        repeat {
            let size = window.frame.size
            let matches = landscape ? size.width > size.height : size.height > size.width
            if matches, size.width > 0, size.height > 0, size == previousSize { return }
            previousSize = size
            RunLoop.current.run(until: Date.now.addingTimeInterval(0.25))
        } while ContinuousClock.now < deadline
        XCTFail("The window did not settle in \(landscape ? "landscape" : "portrait"): \(window.frame)", file: file, line: line)
    }

    func launchScreenshotFixture(
        orientation: UIDeviceOrientation = .portrait,
        launchArguments: [String] = [],
        launchEnvironment: [String: String] = [:]
    ) -> XCUIApplication {
        if #available(iOS 27.0, *) {
            // Restore normal gestures even if an earlier VoiceOver run was interrupted.
            do { try XCUIDevice.shared.voiceOverService.disable() } catch { XCTFail("Could not restore normal simulator gestures: \(error)") }
        }
        XCUIDevice.shared.orientation = orientation

        let app = XCUIApplication()
        app.launchArguments = ["--pumpsync-screenshot-mode"] + launchArguments
        app.launchEnvironment["PUMPSYNC_SCREENSHOT_MODE"] = "1"
        for (key, value) in launchEnvironment {
            app.launchEnvironment[key] = value
        }
        app.launch()
        return app
    }

    func dismissSyntheticPasswordPrompt(in app: XCUIApplication) -> Bool {
        // iPhone shows the AutoFill prompt as a sheet; iPad shows it as an alert.
        let sheet =
            app.sheets["Save Password?"].firstMatch.exists
            ? app.sheets["Save Password?"].firstMatch : app.alerts["Save Password?"].firstMatch
        guard sheet.exists else { return false }
        let decline = sheet.buttons["Not Now"].firstMatch
        guard decline.wait(for: \.isHittable, toEqual: true, timeout: 5) else {
            XCTFail("The AutoFill sheet must allow declining the synthetic password")
            return false
        }
        decline.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        return true
    }

    func dismissLogActions(in app: XCUIApplication) {
        let copy = app.buttons["CopyDiagnosticsLog"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        // At the largest text sizes the menu can cover most of a compact screen.
        // Choose the side of the menu with the most space, even on a side toolbar.
        let menu = copy.frame.union(app.buttons["ShareDiagnosticsLog"].frame)
            .union(app.buttons["ClearDiagnosticsLog"].firstMatch.frame)
        let window = app.windows.firstMatch
        let bounds = window.frame
        let gaps: [(CGFloat, CGPoint)] = [
            (bounds.maxY - menu.maxY, CGPoint(x: bounds.midX, y: (bounds.maxY + menu.maxY) / 2)),
            (menu.minY - bounds.minY, CGPoint(x: bounds.midX, y: (bounds.minY + menu.minY) / 2)),
            (menu.minX - bounds.minX, CGPoint(x: (bounds.minX + menu.minX) / 2, y: bounds.midY)),
            (bounds.maxX - menu.maxX, CGPoint(x: (bounds.maxX + menu.maxX) / 2, y: bounds.midY))
        ]
        guard let (width, point) = gaps.max(by: { $0.0 < $1.0 }), width > 0 else {
            XCTFail("No space to dismiss the Log actions menu")
            return
        }
        let offset = CGVector(dx: point.x - bounds.minX, dy: point.y - bounds.minY)
        window.coordinate(withNormalizedOffset: .zero).withOffset(offset).tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
    }

    func tapBack(in app: XCUIApplication) {
        // The Duo can place Back in a side toolbar. Some runtimes expose it as Other.
        let back = app.descendants(matching: .any).matching(identifier: "BackButton").firstMatch
        if back.exists { back.tap(); return }
        // In the Settings split view the list stays beside the page, so there is nothing to go back to.
        if app.buttons["TandemAccountLink"].exists && app.buttons["TandemAccountLink"].isHittable { return }
        app.navigationBars.buttons.firstMatch.tap()
    }

    func navigate(to title: String, in app: XCUIApplication) {
        let destination = app.tabDestination(title)
        XCTAssertTrue(destination.waitForExistence(timeout: 5), "Could not find navigation item \(title)")
        destination.tap()
    }

    func tapNavigationLink(_ title: String, in app: XCUIApplication) {
        let identifier = [
            "Tandem account": "TandemAccountLink",
            "Apple Health": "AppleHealthLink",
            "Insulin concentration": "InsulinConcentrationLink",
            "How PumpSync works": "AboutPumpSyncLink",
            "Data and privacy": "DataHandlingLink",
            "Support and diagnostics": "DeveloperLink"
        ][title]

        if let identifier {
            let identifiedLink = app.buttons[identifier]
            if identifiedLink.waitForExistence(timeout: 2) {
                revealFormControl(identifiedLink, in: app)
                XCTAssertTrue(identifiedLink.isHittable, "Navigation link must be reachable: \(title)")
                identifiedLink.tap()
                return
            }
        }

        let link = app.buttons[title]
        if link.waitForExistence(timeout: 2) {
            scrollTo(link, in: app)
            link.tap()
            return
        }

        let cell = app.cells.containing(.staticText, identifier: title).firstMatch
        scrollTo(cell, in: app)
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "Could not find navigation link \(title)")
        cell.tap()
    }

    func assertDeveloperDiagnosticsVisible(in app: XCUIApplication) {
        revealDeveloperDiagnosticsSection(in: app)
        for (identifier, title) in [
            ("appEventsLogLink", "App event log"),
            ("devicePerformanceLogLink", "Device performance diagnostics")
        ] {
            let link = app.buttons[identifier]
            scrollTo(link, in: app)
            XCTAssertTrue(link.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts[title].exists)
            XCTAssertTrue(link.isHittable)
        }
        let share = app.buttons["Share support bundle"]
        scrollTo(share, in: app)
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        XCTAssertTrue(share.isHittable)
    }

    func revealDeveloperDiagnosticsSection(in app: XCUIApplication) {
        let header = app.staticTexts["Diagnostics"]
        scrollTo(header, in: app)
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertTrue(header.isHittable)
    }

    /// Editing hides Back. Cancel discards the draft, then Back returns to the summary.
    func cancelTandemEditing(in app: XCUIApplication) {
        // AutoFill can offer to save the typed password before Cancel is reachable.
        _ = dismissSyntheticPasswordPrompt(in: app)
        let cancel = app.navigationBars.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 5))
        cancel.tap()
        _ = dismissSyntheticPasswordPrompt(in: app)
        XCTAssertTrue(app.buttons["EditSavedTandemAccount"].waitForExistence(timeout: 5))
        tapBack(in: app)
        // Wait for the detail stack to pop before a caller looks for another Back button.
        XCTAssertTrue(app.navigationBars["Manage connection"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(savedTandemEmail(in: app).waitForExistence(timeout: 5))
    }

    func savedTandemEmail(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["SavedTandemEmail"].firstMatch
    }

    func openManageTandemConnection(in app: XCUIApplication) {
        let manage = app.buttons["ManageTandemConnection"]
        revealFormControl(manage, in: app, dismissingPasswordPrompt: true)
        manage.tap()
        XCTAssertTrue(app.navigationBars["Manage connection"].waitForExistence(timeout: 5))
    }

    func tapEditTandemAccount(in app: XCUIApplication) {
        openManageTandemConnection(in: app)
        // After a draft is cancelled, AutoFill can present its save sheet over the summary.
        let edit = app.buttons["EditSavedTandemAccount"]
        let deadline = Date.now.addingTimeInterval(15)
        while Date.now < deadline {
            if dismissSyntheticPasswordPrompt(in: app) { continue }
            if edit.exists && edit.isHittable { edit.tap(); return }
            RunLoop.current.run(until: Date.now.addingTimeInterval(0.2))
        }
        recordUIState(named: "could-not-edit-tandem", in: app)
        XCTFail("Update saved password must be reachable on the Manage connection screen")
    }

    func revealFormControl(
        _ element: XCUIElement, in app: XCUIApplication,
        dismissingPasswordPrompt: Bool = false, above pinnedAction: XCUIElement? = nil,
        searchingUp: Bool = false, scrolling list: XCUIElement? = nil
    ) {
        for _ in 0..<48 {
            let scroll = list ?? (app.collectionViews.firstMatch.exists
                ? app.collectionViews.firstMatch
                : app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app)
            // AutoFill can present its sheet after the reopened form already has focus.
            if dismissingPasswordPrompt && dismissSyntheticPasswordPrompt(in: app) { continue }
            // Rows not loaded yet are searched for downward unless the caller knows they are above.
            var offset = searchingUp ? 0.25 : -0.25
            let actionEdge = pinnedAction?.frame.setupContentMaxY
            if element.exists {
                let window = app.windowFrame
                let isBehindBottomTabBar = app.bottomTabEdge(in: window).map { element.frame.midY >= $0 - 8 } ?? false
                // The pinned bar includes an 8-point inset before its button. Being
                // hittable in that inset can still leave the last line under the edge.
                let overlapsPinnedAction = actionEdge.map { element.frame.maxY > $0 } ?? false
                if element.isHittable && !isBehindBottomTabBar && !overlapsPinnedAction { return }
                let distanceToCenter = element.frame.midY - window.midY
                let distance = min(0.4, max(0.08, abs(distanceToCenter) / max(1, scroll.frame.height)))
                offset = distanceToCenter < 0 && !overlapsPinnedAction ? distance : -distance
            }
            // Native rows may not exist until they approach the viewport. Small,
            // slow drags reveal them without full-swipe momentum skipping the target.
            dragForm(scroll, by: offset, above: actionEdge, in: app)
        }
        recordUIState(named: "unreachable-form-control", in: app)
        XCTFail("Form control must be reachable: \(element)")
    }

    private func dragForm(_ scroll: XCUIElement, by offset: CGFloat, above actionEdge: CGFloat?, in app: XCUIApplication) {
        var anchor: CGFloat = 0.5
        var distance = offset
        // On compact displays with the keyboard open the center of the list can be
        // inside the pinned button. Keep both ends of the drag in the exposed form.
        if let actionEdge, scroll.frame.midY >= actionEdge {
            let frame = scroll.frame
            let top = max(frame.minY, app.visibleContentFrame().minY)
            guard frame.height > 0, actionEdge > top else {
                XCTFail("The pinned action leaves no visible form content")
                return
            }
            anchor = ((top + actionEdge) * 0.5 - frame.minY) / frame.height
            let limit = 0.4 * (actionEdge - top) / frame.height
            distance = min(limit, max(-limit, offset))
        }
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: anchor))
        let finish = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: anchor + distance))
        start.press(forDuration: 0.05, thenDragTo: finish, withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<24 {
            let edge = app.bottomTabEdge(in: app.windowFrame)
            let isBehindBottomTabBar = edge.map { element.exists && element.frame.midY >= $0 - 8 } ?? false
            if element.isHittable && !isBehindBottomTabBar { return }
            let scroll = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.scrollViews.firstMatch
            guard scroll.exists else { return }
            if element.exists && element.frame.midY < scroll.frame.midY { scroll.swipeDown() } else { scroll.swipeUp() }
        }
    }

    func attachScreenshot(named name: String, from app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.visibleScreenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func recordUIState(named name: String, in app: XCUIApplication) {
        attachScreenshot(named: name, from: app)
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name + "-hierarchy"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("UISTATE \(name)\n\(app.debugDescription)")
    }
}

@MainActor
extension XCUIApplication {
    /// On an open Duo, XCTest can return a black app crop with the right dimensions while the main screen
    /// is the sleeping cover. Match the app's pixel bounds to the active screen instead of assuming an index.
    func visibleScreenshot() -> XCUIScreenshot {
        guard state == .runningForeground else { return screenshot() }
        let screens = XCUIScreen.screens
        if screens.count > 1 {
            let crop = screenshot()
            guard let target = crop.image.cgImage else { return crop }
            for screen in screens {
                let capture = screen.screenshot()
                if let image = capture.image.cgImage, image.width == target.width, image.height == target.height {
                    return capture
                }
            }
            return crop
        }
        // On iPad after a rotation, the window crop can still have the old portrait bounds.
        return XCUIDevice.shared.orientation.isLandscape ? XCUIScreen.main.screenshot() : screenshot()
    }
}
