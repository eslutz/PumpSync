import UIKit
import XCTest

extension PumpSyncUITests {
    // XCTest can invoke explicitly selected methods even when they have
    // an @available annotation. Gate the automation service at runtime.
    private var unsupportedVoiceOverService: XCTSkip {
        XCTSkip("XCTest's VoiceOver controls require iOS 27 or later.")
    }

    private func healthSteps(
        in speech: [String], heading: String, lastStep: String
    ) throws -> (heading: Int, lastStep: Int) {
        let start = try XCTUnwrap(speech.firstIndex { $0.contains(heading) && $0.contains("Heading") })
        let steps = [
            expectedHealthProfileStep,
            "Step 2. Tap Apps under Privacy, then PumpSync.",
            "Step 3. " + lastStep
        ]
        var previous = start
        for step in steps {
            let index = try XCTUnwrap(speech.firstIndex { $0.contains(step) }, "Missing instruction: \(step)")
            XCTAssertLessThan(previous, index, step)
            previous = index
        }
        return (start, previous)
    }

    func testVoiceOverSourceDataRefreshAndHealthInstructions() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-preview", "populated"])
        navigate(to: "Settings", in: app)
        tapNavigationLink("Apple Health", in: app)
        let help = app.staticTexts["Change access in Apple Health"]
        revealFormControl(help, in: app)
        let profile = app.descendants(matching: .any)["HealthAccessStep1"].firstMatch
        revealFormControl(profile, in: app)
        XCTAssertEqual(profile.label, expectedHealthProfileStep)
        attachScreenshot(named: "review-health-instructions", from: app)
        try enableVoiceOver()
        let healthSpeech = try recordVoiceOverScreen("health-updated-instructions", maximum: 24)
        let steps = try healthSteps(in: healthSpeech, heading: "Change access in Apple Health",
                                    lastStep: "Turn each permission on or off.")
        let open = try XCTUnwrap(healthSpeech.firstIndex { $0.contains("Open Apple Health") && $0.contains("Button") })
        XCTAssertLessThan(steps.lastStep, open)
        try voiceOver.disable()
        tapBack(in: app)
        tapNavigationLink("Support and diagnostics", in: app)
        tapNavigationLink("Inspect source data", in: app)
        XCTAssertTrue(app.buttons["Refresh records"].waitForExistence(timeout: 8))
        try enableVoiceOver()
        let speech = try recordVoiceOverScreen("source-data-ready", maximum: 30)
        XCTAssertTrue(speech.contains { $0.contains("Refresh records") && $0.contains("Button") })
        try focusVoiceOver("Refresh records", backwards: true)
        app.buttons["Refresh records"].doubleTap()
        XCTAssertTrue(app.buttons["Refresh records"].waitForExistence(timeout: 8))
    }

    func testVoiceOverExplainsHealthAccessBeforeOfferingToOpenHealth() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        try voiceOver.disable()
        let app = launchScreenshotFixture(launchArguments: [
            "--pumpsync-screenshot-health-off", "--pumpsync-screenshot-initial-sync"
        ])
        XCTAssertTrue(app.buttons["OpenHealthApp"].waitForExistence(timeout: 5))
        try enableVoiceOver()
        let speech = try recordVoiceOverScreen("setup-health-off", maximum: 24)
        let heading = try XCTUnwrap(speech.firstIndex { $0.contains("Apple Health access is off") && $0.contains("Heading") })
        let instructions = try healthSteps(in: speech, heading: "Turn it on in Apple Health",
                                           lastStep: "Turn on Insulin Delivery, Carbohydrates, or both.")
        let retry = try XCTUnwrap(speech.firstIndex { $0.contains("Check again") && $0.contains("Button") })
        let open = try XCTUnwrap(speech.firstIndex { $0.contains("Open Apple Health") && $0.contains("Button") })
        XCTAssertLessThan(heading, instructions.heading)
        XCTAssertLessThan(instructions.lastStep, retry)
        XCTAssertLessThan(retry, open)
    }

    func testVoiceOverSyncFocusAndSpeech() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        try voiceOver.disable()
        _ = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-recent-syncs"])
        try enableVoiceOver()
        let speech = try recordVoiceOverScreen("sync-ready", maximum: 24)
        try assertSingleHistoryRange(in: speech)
        let newest = try XCTUnwrap(speech.firstIndex { $0.localizedCaseInsensitiveContains("39 records saved") })
        let earlier = try XCTUnwrap(speech.firstIndex { $0.localizedCaseInsensitiveContains("no new records") })
        XCTAssertLessThan(newest, earlier)
        // The status card names the latest result once; the history row names it once.
        XCTAssertEqual(speech.filter { $0.contains("39 records saved to Apple Health") }.count, 1)
        XCTAssertEqual(speech.filter { $0.contains("39 records saved ,") }.count, 1)
        XCTAssertEqual(speech.filter { $0.contains("Sync now Button") }.count, 1)
        XCTAssertTrue(speech.contains { $0.contains("selected Sync Tab") })
    }

    func testVoiceOverPickerAndSettingsNavigation() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        try voiceOver.disable()
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync"])
        // The form can recycle its header after VoiceOver scrolls to the tab bar.
        if usesSetupDisclosure {
            XCTAssertTrue(app.buttons["SetupProgress"].waitForExistence(timeout: 5))
        }
        try enableVoiceOver()
        let initialSpeech = try recordVoiceOverScreen("initial-import", maximum: 24)
        let current = initialSpeech.filter { $0.contains("Step 4 of 4") && $0.contains("Choose history") }
        XCTAssertEqual(current.count, 1)
        if usesSetupDisclosure {
            XCTAssertTrue(try XCTUnwrap(current.first).contains("Button"))
        } else {
            for title in ["Connect Tandem", "Apple Health", "Confirm insulin"] {
                let step = try XCTUnwrap(initialSpeech.first { $0.contains(title) })
                XCTAssertTrue(step.contains("Completed"), step)
                XCTAssertFalse(step.localizedCaseInsensitiveContains("selected"), step)
            }
        }
        let historySpeech = try XCTUnwrap(initialSpeech.first { $0.contains("Past 14 days") })
        XCTAssertEqual(historySpeech.components(separatedBy: "Past 14 days").count - 1, 1)
        let actionIndex = try XCTUnwrap(initialSpeech.firstIndex { $0.contains("Start first import") })
        let rangeIndex = try XCTUnwrap(initialSpeech.firstIndex(of: historySpeech))
        XCTAssertLessThan(rangeIndex, actionIndex)
        try focusVoiceOver("Past 7 days", backwards: true)
        let week = app.buttons["HistoryRange-pastWeek"]
        let originalHeight = week.frame.height
        week.doubleTap()
        XCTAssertTrue(week.wait(for: \.isSelected, toEqual: true, timeout: 5))
        if UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory {
            XCTAssertEqual(week.frame.height, originalHeight, accuracy: 1, "Selection must keep the row stable")
            print("HISTORY_SELECTION heightBefore=\(originalHeight) heightAfter=\(week.frame.height)")
            attachScreenshot(named: "voiceover-selected-week", from: app)
        }
        try focusVoiceOver("Settings Tab")
        app.tabDestination("Settings").doubleTap()
        XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))
        let settingsSpeech = try recordVoiceOverScreen("settings", maximum: 28)
        try assertSingleHistoryRange(in: settingsSpeech)
    }

    private func assertSingleHistoryRange(in speech: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let range = try XCTUnwrap(speech.first { $0.contains("Show history for") }, file: file, line: line)
        XCTAssertEqual(range.components(separatedBy: "Show history for").count - 1, 1, range, file: file, line: line)
        XCTAssertEqual(range.components(separatedBy: "Past 7 days").count - 1, 1, range, file: file, line: line)
    }

    func testVoiceOverConcentrationSelection() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        let app = launchScreenshotFixture()
        navigate(to: "Settings", in: app)
        tapNavigationLink("Insulin concentration", in: app)
        let standard = app.buttons["Concentration-U-100"]
        let choice = app.buttons["Concentration-U-200"]
        XCTAssertTrue(standard.wait(for: \.isSelected, toEqual: true, timeout: 5))
        try enableVoiceOver()
        try focusVoiceOver("U-200", alsoContaining: "Button")
        XCTAssertTrue(choice.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(choice.isSelected)
        let focused = try voiceOver.currentSpeech().utterance
        XCTAssertTrue(focused.contains("U-200") && focused.contains("Button"), focused)
        let startingFrame = choice.frame
        attachScreenshot(named: "voiceover-before-concentration-change", from: app)
        choice.doubleTap()
        let confirm = app.buttons["Use U-200"].firstMatch
        guard confirm.waitForExistence(timeout: 5) else {
            let after = try voiceOver.currentSpeech().utterance
            recordUIState(named: "voiceover-missing-concentration-confirmation", in: app)
            return XCTFail("Expected a confirmation after activating the U-200 button. VoiceOver focus: \(after)")
        }
        attachScreenshot(named: "voiceover-concentration-confirmation", from: app)
        // The dialog title also contains "Use U-200"; focus the button itself.
        try focusVoiceOver("Use U-200", alsoContaining: "Button")
        confirm.doubleTap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 5))
        // Dismissal and the VoiceOver focus change can finish in different turns.
        // Verify focus left the dialog before navigating the underlying form.
        let after = try waitForSpeech { !$0.hasPrefix("Use U-200") }
        print("VOICEOVER after concentration confirmation: \(after)")
        guard !after.isEmpty, !after.hasPrefix("Use U-200") else {
            recordUIState(named: "voiceover-dismissed-concentration-focus", in: app)
            return XCTFail("VoiceOver did not return to the form after confirmation. Last speech: \(after)")
        }
        try focusVoiceOver("U-200", alsoContaining: "Selected")
        let concentrationSpeech = try voiceOver.currentSpeech().utterance
        print("VOICEOVER concentration-selected: \(concentrationSpeech)")
        XCTAssertEqual(concentrationSpeech.components(separatedBy: "U-200").count - 1, 1)
        XCTAssertTrue(concentrationSpeech.localizedCaseInsensitiveContains("selected"))
        // Speech can return before the form finishes scrolling behind the dialog.
        let viewport = app.visibleContentFrame()
        if viewport.contains(startingFrame) {
            let deadline = ContinuousClock.now + .seconds(5)
            var selectedFrame = choice.frame
            while !viewport.contains(selectedFrame), ContinuousClock.now < deadline {
                RunLoop.current.run(until: Date.now.addingTimeInterval(0.2))
                selectedFrame = choice.frame
            }
            print("VOICEOVER choice before=\(startingFrame) after=\(selectedFrame) visible=\(viewport)")
            XCTAssertTrue(viewport.contains(selectedFrame), "A visible choice should stay in view after confirmation")
        }
        attachScreenshot(named: "voiceover-picker-selections", from: app)
        try focusVoiceOver("Insulin concentration", alsoContaining: "Heading", backwards: true)
    }

    func testVoiceOverSettingsDestinations() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        try voiceOver.disable()
        let app = launchScreenshotFixture()
        navigate(to: "Settings", in: app)
        for title in ["Tandem account", "Apple Health", "Insulin concentration", "Data and privacy", "How PumpSync works", "Support and diagnostics"] {
            tapNavigationLink(title, in: app)
            try enableVoiceOver()
            let speech = try recordVoiceOverScreen(title, maximum: 38)
            XCTAssertTrue(speech.contains { $0.contains("Heading") })
            if title == "Tandem account" {
                XCTAssertTrue(speech.contains { $0.localizedCaseInsensitiveContains("Tandem email") })
                XCTAssertTrue(speech.contains { $0.contains("Manage connection") && $0.contains("Button") })
                XCTAssertFalse(speech.contains { $0.localizedCaseInsensitiveContains("secure text field") })
            }
            if title == "How PumpSync works" {
                let entries = [
                    ("Insulin and carbohydrates", "You can let PumpSync save"),
                    ("Pump history", "PumpSync uses only the pump with the latest activity"),
                    ("Manual sync", "On the Sync tab"),
                    ("Automatic updates", "After your first import"),
                    ("While syncing", "Keep PumpSync open"),
                    ("Last successful sync", "Open Sync details")
                ]
                var remaining = speech[...]
                for (heading, detail) in entries {
                    let index = try XCTUnwrap(remaining.firstIndex { $0.contains(heading) && $0.contains("Heading") }, heading)
                    remaining = remaining[(index + 1)...]
                    let content = try XCTUnwrap(remaining.firstIndex { $0.hasPrefix(detail) }, detail)
                    remaining = remaining[(content + 1)...]
                }
            }
            if title == "Insulin concentration" {
                let concentrationSpeech = try XCTUnwrap(speech.first { $0.contains("U-100") })
                XCTAssertEqual(concentrationSpeech.components(separatedBy: "U-100").count - 1, 1)
            }
            try voiceOver.disable()
            tapBack(in: app)
        }
    }

    func testVoiceOverSavedSettingsAndSignInRecovery() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        for (fixture, heading, action) in [
            ("protected-failure", "Saved data unavailable", "PumpSync support"),
            ("unreadable-account", "Can’t read your saved sign-in", "Remove sign-in")
        ] {
            let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-" + fixture])
            XCTAssertTrue(app.buttons["Check again"].firstMatch.waitForExistence(timeout: 8))
            try enableVoiceOver()
            try focusVoiceOver(heading, alsoContaining: "Heading")
            let speech = try recordVoiceOverScreen(fixture, maximum: 8, fromCurrentFocus: true)
            let retry = try XCTUnwrap(speech.firstIndex { $0.contains("Check again") && $0.contains("Button") })
            if fixture == "protected-failure" {
                XCTAssertTrue(speech[..<retry].contains { $0.contains("verify your settings") })
            }
            let next = try XCTUnwrap(speech.firstIndex { $0.contains(action) }, action)
            XCTAssertLessThan(retry, next)
            XCTAssertTrue(speech[next].contains(fixture == "protected-failure" ? "Link" : "Button"))
            try voiceOver.disable()
            app.terminate()
        }
    }

    func testVoiceOverDiagnosticsAndSourceData() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        try voiceOver.disable()
        let app = launchScreenshotFixture()
        navigate(to: "Settings", in: app)
        tapNavigationLink("Support and diagnostics", in: app)
        for (identifier, title) in [("appEventsLogLink", "App event log"), ("devicePerformanceLogLink", "Device performance diagnostics")] {
            let link = app.buttons[identifier]
            for _ in 0..<6 {
                if link.isHittable { break }
                app.swipeUp()
            }
            link.tap()
            try enableVoiceOver()
            try recordVoiceOverScreen(title, maximum: 20)
            try voiceOver.disable()
            app.buttons["DiagnosticsLogActions"].tap()
            app.buttons["CopyDiagnosticsLog"].tap()
            app.buttons["DiagnosticsLogActions"].tap()
            try enableVoiceOver()
            let actions = try recordVoiceOverScreen(title + "-actions", maximum: 5)
            let isEventLog = title == "App event log"
            let clearAction = isEventLog ? "Clear all app events" : "Clear all performance reports"
            XCTAssertTrue(actions.contains { $0.contains(clearAction) && $0.contains("Button") })
            try voiceOver.disable()
            app.buttons["ClearDiagnosticsLog"].firstMatch.tap()
            try enableVoiceOver()
            let confirmation = try recordVoiceOverScreen(title + "-confirmation", maximum: 6)
            let scope = isEventLog ? "all accounts" : "only local reports"
            let explanation = try XCTUnwrap(confirmation.firstIndex { $0.contains(scope) })
            for action in ["Cancel Button", "Clear Button"] {
                let button = try XCTUnwrap(confirmation.firstIndex { $0.contains(action) })
                XCTAssertLessThan(explanation, button)
            }
            try focusVoiceOver("Cancel", backwards: true)
            app.buttons["Cancel"].doubleTap()
            XCTAssertTrue(app.buttons["ClearDiagnosticsLog"].waitForNonExistence(timeout: 5))
            // Reopen the native menu from a known state after VoiceOver dismisses the alert.
            try voiceOver.disable()
            app.buttons["DiagnosticsLogActions"].tap()
            app.buttons["ClearDiagnosticsLog"].firstMatch.tap()
            try enableVoiceOver()
            try focusVoiceOver("Clear", alsoContaining: "Button")
            app.alerts.buttons["Clear"].firstMatch.doubleTap()
            XCTAssertTrue(app.descendants(matching: .any)["EmptyDiagnosticsLog"].firstMatch.waitForExistence(timeout: 5))
            let heading = isEventLog ? "No app events" : "No reports yet"
            try focusVoiceOver(heading)
            let emptySpeech = try recordVoiceOverScreen(title + "-empty", maximum: 12, fromCurrentFocus: true)
            let emptyMessage = isEventLog ? "Events appear as you use PumpSync" : "iOS sends reports periodically"
            XCTAssertTrue(emptySpeech.first?.contains(heading) == true)
            XCTAssertTrue(emptySpeech.dropFirst().first?.contains(emptyMessage) == true)
            try voiceOver.disable()
            app.buttons["DiagnosticsLogActions"].tap()
            XCTAssertFalse(app.buttons["CopyDiagnosticsLog"].isEnabled)
            dismissLogActions(in: app)
            tapBack(in: app)
        }
        let inspect = app.buttons["Inspect source data"]
        for _ in 0..<6 {
            if inspect.isHittable { break }
            app.swipeDown()
        }
        inspect.tap()
        try enableVoiceOver()
        try recordVoiceOverScreen("source-data-recovery", maximum: 20)
    }

    func testVoiceOverSyncStates() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        for (argument, name) in [
            ("--pumpsync-screenshot-syncing", "syncing"), ("--pumpsync-screenshot-sync-success", "success"),
            ("--pumpsync-screenshot-sync-failure", "failure")
        ] {
            try voiceOver.disable()
            _ = launchScreenshotFixture(launchArguments: [argument])
            try enableVoiceOver()
            try recordVoiceOverScreen(name, maximum: 18)
        }
    }

    @available(iOS 27.0, *)
    private func enableVoiceOver() throws {
        let service = XCUIDevice.shared.voiceOverService
        try service.enable()
        if try focusedSpeech().contains("VoiceOver Gestures") {
            // A fresh simulator can show Apple's one-time introduction. Turning the
            // service off dismisses it; it is not part of the application's flow.
            try service.disable()
            try service.enable()
            _ = try focusedSpeech()
        }
        XCTAssertTrue(service.isEnabled)
    }

    @available(iOS 27.0, *)
    private func focusedSpeech() throws -> String {
        let service = XCUIDevice.shared.voiceOverService
        do {
            return try service.currentSpeech().utterance
        } catch let error as XCUIVoiceOverService.Error where error.code == .noSpeech {
            // Enabling the service does not guarantee an element has focus yet.
            // A VoiceOver navigation gesture establishes focus and returns its speech.
            return try moveVoiceOver()
        }
    }

    @available(iOS 27.0, *)
    @discardableResult
    private func recordVoiceOverScreen(_ name: String, maximum: Int = 30, fromCurrentFocus: Bool = false) throws -> [String] {
        var first = try focusedSpeech()
        if !fromCurrentFocus {
            for _ in 0..<65 {
                let previous = try moveVoiceOver(from: first, backwards: true)
                if previous == first { break }
                first = previous
            }
        }
        var utterances = [first]
        print("VOICEOVER \(name): \(utterances[0])")
        for _ in 0..<maximum {
            let speech = try moveVoiceOver(from: utterances.last)
            print("VOICEOVER \(name): \(speech)")
            if speech == utterances.last { break }
            utterances.append(speech)
        }
        let transcript = XCTAttachment(string: utterances.joined(separator: "\n"))
        transcript.name = "voiceover-" + name + "-speech"
        transcript.lifetime = .keepAlways
        add(transcript)
        attachScreenshot(named: "voiceover-" + name + "-focus", from: XCUIApplication())
        XCTAssertFalse(utterances.isEmpty)
        return utterances
    }

    @available(iOS 27.0, *)
    private func moveVoiceOver(from current: String? = nil, backwards: Bool = false) throws -> String {
        let next = try sendVoiceOverGesture(backwards: backwards)
        // At large sizes a scrolling list can announce its adjustable scroll bar
        // twice while settling. Confirm the boundary before reversing direction.
        if next == current, next.localizedCaseInsensitiveContains("scroll bar") {
            return try sendVoiceOverGesture(backwards: backwards)
        }
        return next
    }

    @available(iOS 27.0, *)
    private func sendVoiceOverGesture(backwards: Bool) throws -> String {
        let service = XCUIDevice.shared.voiceOverService
        func move() throws -> String {
            try backwards ? service.moveBackward().utterance : service.moveForward().utterance
        }
        do {
            return try move()
        } catch let error as NSError where error.domain == "AXVoiceOverAutomationErrorDomain" && error.code == 3 {
            // A navigation transition can briefly leave the automation service unable to send a gesture.
            RunLoop.current.run(until: Date.now.addingTimeInterval(1))
            return try move()
        }
    }

    @available(iOS 27.0, *)
    private func focusVoiceOver(
        _ text: String, alsoContaining additionalText: String? = nil,
        backwards: Bool = false
    ) throws {
        var speech = try focusedSpeech()
        var reverse = backwards
        var reachedBoundary = false
        for _ in 0..<65 {
            if speech.contains(text) {
                if additionalText != nil { print("VOICEOVER matching \(text): \(speech)") }
                if additionalText.map({ speech.localizedCaseInsensitiveContains($0) }) ?? true { return }
            }
            var next = try sendVoiceOverGesture(backwards: reverse)
            if next == speech {
                // VoiceOver can repeat the first item as it starts up. Verify the
                // boundary with a second navigation gesture before changing direction.
                print("VOICEOVER checking boundary while looking for \(text): \(speech)")
                next = try sendVoiceOverGesture(backwards: reverse)
            }
            if next == speech {
                if reachedBoundary { break }
                reachedBoundary = true
                reverse.toggle()
            }
            speech = next
        }
        let requiredText = additionalText.map { "\(text) and \($0)" } ?? text
        XCTFail("VoiceOver could not reach \(requiredText); last speech: \(speech)")
    }

    /// In the Settings split view, choosing a page with VoiceOver moves focus from the list row to the page's title, both
    /// for another page and for the page already shown, which goes back to its top.
    func testVoiceOverSettingsSplitViewFocusesTheChosenPage() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("The Settings split view needs an iPad") }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        try voiceOver.disable()
        // Portrait: in landscape, XCTest's VoiceOver double tap on iOS 27.0 lands away from the element it targets.
        let app = launchScreenshotFixture(orientation: .portrait)
        XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
        waitForWindowShape(landscape: false, in: app)
        navigate(to: "Settings", in: app)
        let support = app.buttons["DeveloperLink"]
        XCTAssertTrue(support.waitForExistence(timeout: 5))
        guard savedTandemEmail(in: app).waitForExistence(timeout: 5) else {
            throw XCTSkip("This window shows Settings as one stack in portrait")
        }
        try enableVoiceOver()
        // The page shown when Settings opens.
        try focusVoiceOver("Tandem account", alsoContaining: "selected")
        app.buttons["TandemAccountLink"].doubleTap()
        try assertVoiceOverOnPageTitle("Tandem account")

        try focusVoiceOver("Support and diagnostics")
        support.doubleTap()
        XCTAssertTrue(support.wait(for: \.isSelected, toEqual: true, timeout: 5), "VoiceOver chooses the page")
        let inspect = app.buttons["Inspect source data"]
        XCTAssertTrue(inspect.waitForExistence(timeout: 5))
        try assertVoiceOverOnPageTitle("Support and diagnostics")
        attachScreenshot(named: "voiceover-settings-split-choice", from: app)

        // The page shown, with a page opened from it.
        try voiceOver.disable()
        inspect.tap()
        let sourceData = app.navigationBars["Source data"]
        XCTAssertTrue(sourceData.waitForExistence(timeout: 5))
        try enableVoiceOver()
        try focusVoiceOver("Support and diagnostics", alsoContaining: "selected")
        support.doubleTap()
        XCTAssertTrue(sourceData.waitForNonExistence(timeout: 5), "Choosing the page shown goes back to its top")
        try assertVoiceOverOnPageTitle("Support and diagnostics")
    }

    /// Observe a system focus transition without moving focus or repeating the action.
    @available(iOS 27.0, *)
    private func waitForSpeech(matching ready: (String) -> Bool) throws -> String {
        let voiceOver = XCUIDevice.shared.voiceOverService
        let deadline = ContinuousClock.now + .seconds(5)
        var speech = ""
        repeat {
            do {
                speech = try voiceOver.currentSpeech().utterance
                if !speech.isEmpty, ready(speech) { return speech }
            } catch let error as XCUIVoiceOverService.Error where error.code == .noSpeech {
                speech = ""
            }
            RunLoop.current.run(until: Date.now.addingTimeInterval(0.2))
        } while ContinuousClock.now < deadline
        return speech
    }

    /// Waits for VoiceOver to reach a Settings page's title after the page is chosen.
    @available(iOS 27.0, *)
    private func assertVoiceOverOnPageTitle(_ title: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let speech = try waitForSpeech { $0.hasPrefix(title) && $0.contains("Heading") }
        print("VOICEOVER settings-split-choice: \(speech)")
        XCTAssertTrue(
            speech.hasPrefix(title) && speech.contains("Heading"),
            "VoiceOver moves to the chosen page's title: \(speech)", file: file, line: line)
    }

    func testVoiceOverIdentifiesTheSavedAccountBeforeRequestingItsPassword() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        try voiceOver.disable()
        let app = launchScreenshotFixture()
        navigate(to: "Settings", in: app)
        tapNavigationLink("Tandem account", in: app)
        let email = try XCTUnwrap(savedTandemEmail(in: app).value as? String)
        tapEditTandemAccount(in: app)
        XCTAssertTrue(app.secureTextFields["Tandem password"].waitForExistence(timeout: 5))
        try enableVoiceOver()
        try focusVoiceOver("Tandem email")
        let speech = try recordVoiceOverScreen("saved-account-password", maximum: 12, fromCurrentFocus: true)
        let heading = try XCTUnwrap(speech.first)
        XCTAssertTrue(heading.hasPrefix("Tandem email") && heading.contains("Heading"), heading)
        XCTAssertEqual(heading.components(separatedBy: email).count - 1, 1, heading)
        let password = try XCTUnwrap(speech.firstIndex {
            $0.contains("Tandem password") && $0.localizedCaseInsensitiveContains("secure text field")
        })
        let note = try XCTUnwrap(speech.firstIndex { $0.contains("PumpSync checks this sign-in") })
        let save = try XCTUnwrap(speech.firstIndex { $0.hasPrefix("Save") && $0.contains("Button") })
        let show = try XCTUnwrap(speech.firstIndex { $0.contains("Show password") && $0.contains("Button") })
        XCTAssertGreaterThan(password, 0)
        XCTAssertLessThan(password, show)
        XCTAssertLessThan(show, note)
        XCTAssertLessThan(note, save)
    }

    func testVoiceOverNamesTandemFieldsAndAnnouncesTheRegionalDisclosure() throws {
        guard #available(iOS 27.0, *) else { throw unsupportedVoiceOverService }
        let voiceOver = XCUIDevice.shared.voiceOverService
        defer { try? voiceOver.disable() }
        try voiceOver.disable()
        let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-new-account"])
        let start = app.buttons["GetStartedButton"]
        XCTAssertTrue(start.wait(for: \.isHittable, toEqual: true, timeout: 5))
        start.tap()
        XCTAssertTrue(app.textFields["TandemSourceEmailField"].waitForExistence(timeout: 5))
        try enableVoiceOver()
        try focusVoiceOver("Tandem Source email", alsoContaining: "Text Field")
        let speech = try recordVoiceOverScreen("regional-sign-in", maximum: 12, fromCurrentFocus: true)
        XCTAssertFalse(speech.contains { $0.localizedCaseInsensitiveContains("username") })
        let password = try XCTUnwrap(speech.firstIndex { $0.contains("Tandem password") && $0.localizedCaseInsensitiveContains("secure text field") })
        // The service can return only the beginning of a long utterance.
        // Check its position in speech and the entire accessible label separately.
        let disclosure = try XCTUnwrap(speech.firstIndex { $0.contains("US and EU servers") })
        let note = app.staticTexts["TandemRegionDisclosure"].label
        XCTAssertTrue(note.contains("US and EU servers") && note.contains("email and password") && note.contains("Keychain"))
        let connect = try XCTUnwrap(speech.firstIndex { $0.contains("Connect") && $0.contains("Button") })
        let show = try XCTUnwrap(speech.firstIndex { $0.contains("Show password") && $0.contains("Button") })
        XCTAssertLessThan(password, show)
        XCTAssertLessThan(show, disclosure)
        XCTAssertLessThan(disclosure, connect)
    }
}
