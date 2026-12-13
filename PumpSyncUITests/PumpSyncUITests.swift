import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

@MainActor
final class PumpSyncUITests: XCTestCase {
  override func setUp() {
    super.setUp()
    continueAfterFailure = false

  }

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
      for label in ["Start", "End"] {
        let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        revealFormControl(row, in: app)
      }
      // iOS 26 can expose a second, non-interactive "Time zone" label
      // underneath the LabeledContent row. Verify the announced value too.
      let zone = TimeZone.current.identifier
      revealLabeledRow("Time zone", value: zone, in: app)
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
        let readyEvent = app.buttons.matching(NSPredicate(
          format: "label CONTAINS %@ AND label CONTAINS %@", "Import preview", "records available")).firstMatch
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
    let row = app.staticTexts.matching(NSPredicate(
      format: "label == %@ OR (label == %@ AND value == %@)", "\(name), \(value)", name, value
    )).firstMatch
    revealFormControl(row, in: app)
  }

  private func checkSourceRecordDetails(in app: XCUIApplication) {
    func revealDetail(_ prefix: String) {
      let detail = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
      revealFormControl(detail, in: app)
      XCTAssertGreaterThan(detail.label.count, prefix.count)
    }
    let point = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Carbohydrates")).firstMatch
    revealFormControl(point, in: app)
    XCTAssertFalse(point.identifier.contains("fixture-"))
    XCTAssertFalse(point.identifier.contains("Synthetic pump"))
    attachScreenshot(named: "review-source-populated-records", from: app)
    point.tap()
    revealDetail("Time: ")
    attachScreenshot(named: "review-source-point", from: app)
    let basal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Basal insulin")).firstMatch
    revealFormControl(basal, in: app)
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

  @available(iOS 27.0, *)
  func testVoiceOverSourceDataRefreshAndHealthInstructions() throws {
    let voiceOver = XCUIDevice.shared.voiceOverService
    defer { try? voiceOver.disable() }
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-preview", "populated"])
    navigate(to: "Settings", in: app)
    tapNavigationLink("Apple Health", in: app)
    XCTAssertTrue(app.staticTexts["Change access in the Health app"].waitForExistence(timeout: 5))
    attachScreenshot(named: "review-health-instructions", from: app)
    try enableVoiceOver()
    let healthSpeech = try recordVoiceOverScreen("health-updated-instructions", maximum: 24)
    XCTAssertTrue(healthSpeech.contains { $0.contains("Open the Health app") })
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

  @available(iOS 27.0, *)
  func testVoiceOverSyncFocusAndSpeech() throws {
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

  private var usesCompactSetupMenu: Bool {
    let category = UIApplication.shared.preferredContentSizeCategory
    return category.isAccessibilityCategory || category == .extraExtraLarge || category == .extraExtraExtraLarge
  }

  @available(iOS 27.0, *)
  func testVoiceOverPickerAndSettingsNavigation() throws {
    let voiceOver = XCUIDevice.shared.voiceOverService
    defer { try? voiceOver.disable() }
    try voiceOver.disable()
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync"])
    // The form can recycle its header after VoiceOver scrolls to the tab bar.
    if usesCompactSetupMenu {
      XCTAssertTrue(app.buttons["SetupProgress"].waitForExistence(timeout: 5))
    }
    try enableVoiceOver()
    let initialSpeech = try recordVoiceOverScreen("initial-import", maximum: 24)
    let current = initialSpeech.filter { $0.contains("Step 4 of 4") && $0.contains("Choose history") }
    XCTAssertEqual(current.count, 1)
    if usesCompactSetupMenu {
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

  @available(iOS 27.0, *)
  func testVoiceOverConcentrationSelection() throws {
    let voiceOver = XCUIDevice.shared.voiceOverService
    defer { try? voiceOver.disable() }
    let app = launchScreenshotFixture()
    navigate(to: "Settings", in: app)
    tapNavigationLink("Tandem account", in: app)
    tapEditTandemAccount(in: app)
    XCTAssertFalse(app.buttons["TandemRegionPicker"].exists, "The region is detected at sign-in")
    cancelTandemEditing(in: app)
    tapBack(in: app)
    tapNavigationLink("Insulin concentration", in: app)
    try enableVoiceOver()
    let choice = app.buttons["Concentration-U-200"]
    XCTAssertTrue(choice.waitForExistence(timeout: 5))
    try focusVoiceOver("U-200")
    choice.doubleTap()
    let confirm = app.buttons["Use U-200"].firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    // The dialog title also contains "Use U-200"; focus the button itself.
    try focusVoiceOver("Use U-200", alsoContaining: "Button")
    confirm.doubleTap()
    XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
    XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 5))
    try focusVoiceOver("U-200", alsoContaining: "Selected")
    let concentrationSpeech = try voiceOver.currentSpeech().utterance
    print("VOICEOVER concentration-selected: \(concentrationSpeech)")
    XCTAssertEqual(concentrationSpeech.components(separatedBy: "U-200").count - 1, 1)
    XCTAssertTrue(concentrationSpeech.localizedCaseInsensitiveContains("selected"))
    attachScreenshot(named: "voiceover-picker-selections", from: app)
    try focusVoiceOver("Insulin concentration", alsoContaining: "Heading", backwards: true)
  }

  @available(iOS 27.0, *)
  func testVoiceOverSettingsDestinations() throws {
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

  @available(iOS 27.0, *)
  func testVoiceOverSavedSettingsAndSignInRecovery() throws {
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

  @available(iOS 27.0, *)
  func testVoiceOverDiagnosticsAndSourceData() throws {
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

  @available(iOS 27.0, *)
  func testVoiceOverSyncStates() throws {
    let voiceOver = XCUIDevice.shared.voiceOverService
    defer { try? voiceOver.disable() }
    for (argument, name) in [("--pumpsync-screenshot-syncing", "syncing"), ("--pumpsync-screenshot-sync-success", "success"), ("--pumpsync-screenshot-sync-failure", "failure")] {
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
  private func focusVoiceOver(_ text: String, alsoContaining additionalText: String? = nil,
                             backwards: Bool = false) throws {
    var speech = try focusedSpeech()
    var reverse = backwards
    var reachedBoundary = false
    for _ in 0..<65 {
      if speech.contains(text) {
        if additionalText != nil { print("VOICEOVER matching \(text): \(speech)") }
        if additionalText.map({ speech.localizedCaseInsensitiveContains($0) }) ?? true { return }
      }
      let next = try moveVoiceOver(from: speech, backwards: reverse)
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
  @available(iOS 27.0, *)
  func testVoiceOverSettingsSplitViewFocusesTheChosenPage() throws {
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

  /// Waits for VoiceOver to reach a Settings page's title after the page is chosen.
  @available(iOS 27.0, *)
  private func assertVoiceOverOnPageTitle(_ title: String, file: StaticString = #filePath, line: UInt = #line) throws {
    let voiceOver = XCUIDevice.shared.voiceOverService
    var speech = ""
    for _ in 0..<12 {
      speech = try voiceOver.currentSpeech().utterance
      if speech.hasPrefix(title) && speech.contains("Heading") { break }
      Thread.sleep(forTimeInterval: 0.25)
    }
    print("VOICEOVER settings-split-choice: \(speech)")
    XCTAssertTrue(speech.hasPrefix(title) && speech.contains("Heading"),
                  "VoiceOver moves to the chosen page's title: \(speech)", file: file, line: line)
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
    revealFormControl(password, in: app, above: app.buttons["ConnectTandemButton"])
    XCTAssertTrue(password.isHittable)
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
    XCTAssertTrue(unobscuredContent(in: app).contains(check.frame))
    check.tap()
    revealFormControl(remove, in: app)
    if remove.frame.maxY > unobscuredContent(in: app).maxY { app.swipeUp() }
    XCTAssertTrue(unobscuredContent(in: app).contains(remove.frame))
    XCTAssertTrue(meetsMinimumHitTargetDimension(check.frame.height))
    XCTAssertTrue(meetsMinimumHitTargetDimension(remove.frame.height))
    XCTAssertFalse(app.buttons["Sync now"].exists)
    XCTAssertFalse(app.buttons["GetStartedButton"].exists)
    attachScreenshot(named: "unreadable-sign-in", from: app)
    remove.tap()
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

  func testAppLaunches() {
    let app = launchScreenshotFixture()
    XCTAssertTrue(app.syncNowAction.waitForExistence(timeout: 5))
    navigate(to: "Settings", in: app)
    XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))
  }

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
    XCTAssertEqual(app.otherElements["SyncStageBar"].value as? String, "Step 1 of 3")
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
    revealFormControl(details, in: app)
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
    XCTAssertLessThan(initialPosition, app.frame.midY)
    XCTAssertGreaterThan(action.frame.midX, app.frame.midX)
    for (index, count, trigger) in [
      (0, 39, "Started manually"), (1, 0, "Started when the app opened"),
      (2, 18, "Started in the background"), (3, 7, "Started in the background")
    ] {
      let row = app.buttons["RecentSyncRow\(index)"]
      revealFormControl(row, in: app)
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
      XCTAssertLessThan(app.syncNowAction.frame.midY, app.frame.midY)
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
    let history = app.collectionViews.firstMatch
    let scrollStart = history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48))
    let scrollEnd = history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.33))
    scrollStart.press(forDuration: 0.05, thenDragTo: scrollEnd, withVelocity: .slow, thenHoldForDuration: 0.1)
    attachScreenshot(named: "sync-recent-scrolling-under-controls", from: app)
    let failed = app.buttons["RecentSyncRow4"]
    revealFormControl(failed, in: app)
    XCTAssertFalse(failed.label.contains("background"))
    XCTAssertTrue(failed.label.contains("Sync failed"))
    XCTAssertTrue(action.isHittable)
    XCTAssertLessThan(action.frame.midY, app.frame.midY)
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
    revealFormControl(tenDaysAgo, in: app)
    XCTAssertTrue(tenDaysAgo.label.contains("10 records saved"))
    XCTAssertFalse(app.buttons["RecentSyncRow6"].exists)

    navigate(to: "Settings", in: app)
    revealFormControl(picker, in: app)
    assertSelection("Past 14 days")
    picker.tap()
    app.buttons["Past 30 days"].tap()
    navigate(to: "Sync", in: app)
    let twentyOneDaysAgo = app.buttons["RecentSyncRow6"]
    revealFormControl(twentyOneDaysAgo, in: app)
    XCTAssertTrue(twentyOneDaysAgo.label.contains("21 records saved"))
    navigate(to: "Settings", in: app)
    revealFormControl(picker, in: app)
    assertSelection("Past 30 days")
  }

  func testRecentSyncsInLandscapeWithDarkAppearance() async throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Compact iPhone landscape") }
    useDarkAppearance()
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    let app = launchScreenshotFixture(orientation: .landscapeLeft, launchArguments: [
      "--pumpsync-screenshot-recent-syncs"
    ])
    let syncTab = app.tabDestination("Sync")
    let settingsTab = app.tabDestination("Settings")
    let hasSideRail = syncTab.exists && settingsTab.exists
      && abs(syncTab.frame.midX - settingsTab.frame.midX) < 2
      && abs(syncTab.frame.midY - settingsTab.frame.midY) > 20
    if !hasSideRail {
      XCTAssertGreaterThan(app.frame.width, app.frame.height)
    }
    let action = app.syncNowAction
    let last = app.buttons["RecentSyncRow4"]
    revealFormControl(last, in: app)
    let history = app.collectionViews.firstMatch
    // Scroll inside the form, clear of the system bars.
    let start = history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let end = history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
    try await verifyDarkAppearance(named: "sync-recent-landscape-dark")
    XCTAssertTrue(last.isHittable)
    XCTAssertTrue(action.isHittable)
    XCTAssertGreaterThan(action.frame.midX, app.frame.midX)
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
    for (step, phase) in [(1, "Preparing sync…"), (2, "Downloading pump data…"), (3, "Updating Apple Health…")] {
      advanceFeedback(to: step, in: app)
      let detail = app.staticTexts["SyncProgressDetail"]
      let phaseValue = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", phase), object: detail)
      XCTAssertEqual(XCTWaiter.wait(for: [phaseValue], timeout: 5), .completed)
      XCTAssertFalse(ready.isEnabled)
      XCTAssertEqual(ready.label, "Sync now")
      assertStableButton(ready.frame, readyFrame)
      XCTAssertEqual(app.staticTexts["SyncProgressTitle"].label, "Syncing")
      if step == 2 { attachScreenshot(named: "sync-button-downloading", from: app) }
    }
    advanceFeedback(to: 4, in: app)
    XCTAssertTrue(ready.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    XCTAssertEqual(ready.label, "Sync now")
    assertStableButton(ready.frame, readyFrame)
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
  private func assertStableButton(_ frame: CGRect, _ expectedFrame: CGRect,
                                  file: StaticString = #filePath, line: UInt = #line) {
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
      let viewport = unobscuredContent(in: app)
      if notice.exists, notice.frame.maxY <= viewport.maxY + 0.5,
         notice.frame.maxY >= viewport.minY + bodyHeight { break }
      let moveDown = !notice.exists || notice.frame.maxY > viewport.maxY
      let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
      let finish = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: moveDown ? 0.35 : 0.75))
      start.press(forDuration: 0.05, thenDragTo: finish, withVelocity: .slow, thenHoldForDuration: 0.1)
    }
    let viewport = unobscuredContent(in: app)
    XCTAssertTrue(notice.exists)
    XCTAssertLessThanOrEqual(notice.frame.maxY, viewport.maxY + 0.5)
    XCTAssertGreaterThanOrEqual(notice.frame.maxY, viewport.minY + bodyHeight)
    XCTAssertGreaterThanOrEqual(notice.frame.height, bodyHeight * 0.85)
    attachScreenshot(named: "feedback-notice-final-line", from: app)
    assertToolbarSyncAction(app.buttons["SyncNowButton"], in: app)
  }

  /// The action belongs to the native navigation bar even on short phone displays.
  private func assertToolbarSyncAction(_ action: XCUIElement, in app: XCUIApplication,
                                       file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(action.waitForExistence(timeout: 5), file: file, line: line)
    XCTAssertTrue(action.isHittable, file: file, line: line)
    let bar = app.navigationBars.firstMatch
    XCTAssertTrue(bar.frame.insetBy(dx: 0, dy: -8).contains(action.frame), "Sync now stays in the navigation bar",
                  file: file, line: line)
  }

  private func assertFeedbackSystemTextSize(_ advance: XCUIElement) {
    let category = UIApplication.shared.preferredContentSizeCategory.rawValue
    let appCategory = (advance.value as? String)?.split(separator: "|").last.map(String.init)
    XCTAssertEqual(appCategory, category, "App and test runner must use the actual system text category")
    let evidence = "SYNC_FEEDBACK_TYPOGRAPHY category=\(category) appCategory=\(appCategory ?? "missing") bodyLineHeight=\(UIFont.preferredFont(forTextStyle: .body).lineHeight)"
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

  private func unobscuredContent(in app: XCUIApplication) -> CGRect {
    let frame = app.frame
    let navigation = app.navigationBars.firstMatch
    let tabs = app.tabBars.firstMatch
    let navigationBottom = navigation.exists ? max(frame.minY, navigation.frame.maxY) : frame.minY
    let action = app.buttons["SyncNowButton"]
    let tabsTop = tabs.exists && tabs.frame.midY > frame.midY ? min(frame.maxY, tabs.frame.minY) : frame.maxY
    let isTopAction = action.exists && action.frame.midY < frame.midY
    let top = isTopAction ? max(navigationBottom, action.frame.maxY) : navigationBottom
    let bottom = action.exists && !isTopAction ? min(tabsTop, action.frame.minY) : tabsTop
    return CGRect(x: frame.minX, y: top, width: frame.width, height: max(0, bottom - top))
  }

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
      XCTAssertFalse(running.descendants(matching: .any)["EmptyHistory"].firstMatch.exists,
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

  func testMinimumHitTargetAcceptsOnlyFloatingPointPrecisionError() {
    XCTAssertTrue(meetsMinimumHitTargetDimension(CGFloat(44).nextDown))
    XCTAssertTrue(meetsMinimumHitTargetDimension(43.999999999999986))
    XCTAssertTrue(meetsMinimumHitTargetDimension(44))
    XCTAssertFalse(meetsMinimumHitTargetDimension(43.999))
  }

  private func meetsMinimumHitTargetDimension(_ dimension: CGFloat) -> Bool {
    // Accessibility frames can lose a few floating-point bits when their
    // coordinates are converted. Keep the 44-point requirement while
    // tolerating only numerical noise, not a visibly smaller hit target.
    dimension >= 44 - 1e-9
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
    XCTAssertFalse(app.staticTexts["Earlier PumpSync Versions"].exists)
    scrollTo(app.descendants(matching: .any)["DataHandlingPrivacyPolicy"].firstMatch, in: app)
    attachScreenshot(named: "review-data-handling", from: app)
    tapBack(in: app)

    tapNavigationLink("Support and diagnostics", in: app)
    assertDeveloperDiagnosticsVisible(in: app)
    attachScreenshot(named: "review-developer-native-diagnostics", from: app)
  }

  func testDeveloperDiagnosticsActionsUseUniqueAccessibleNames() {
    let app = launchScreenshotFixture()

    navigate(to: "Settings", in: app)
    tapNavigationLink("Support and diagnostics", in: app)

    assertDeveloperDiagnosticsVisible(in: app)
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
            confirm.isHittable else {
        XCTFail("Both log confirmation actions must be visible and reachable")
        return
      }
      XCTAssertTrue(app.frame.contains(cancel.frame))
      XCTAssertTrue(app.frame.contains(confirm.frame))
      let scope = identifier == "appEvents" ? "This affects all accounts." : "This clears only local reports."
      let message = app.alerts.firstMatch.staticTexts[scope]
      XCTAssertTrue(message.exists)
      XCTAssertTrue(app.frame.contains(message.frame))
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

  func testSavedAccountEditingCancelPreservesSavedSummary() {
    let app = launchScreenshotFixture()
    navigate(to: "Settings", in: app)
    tapNavigationLink("Tandem account", in: app)
    XCTAssertTrue(savedTandemEmail(in: app).exists)
    XCTAssertFalse(app.secureTextFields["Tandem password"].exists)
    tapEditTandemAccount(in: app)
    let password = app.secureTextFields["Tandem password"]
    XCTAssertTrue(password.waitForExistence(timeout: 3))
    XCTAssertEqual(password.value as? String, "Required")
    password.tap()
    password.typeText("unsaved-password\n")
    XCTAssertFalse(app.navigationBars.descendants(matching: .any).matching(identifier: "BackButton").firstMatch.exists,
                   "Cancel is the only way out of editing")
    cancelTandemEditing(in: app)
    XCTAssertTrue(savedTandemEmail(in: app).waitForExistence(timeout: 3))
    XCTAssertFalse(password.exists)
    XCTAssertTrue(app.buttons["ManageTandemConnection"].exists)
    tapEditTandemAccount(in: app)
    assertEmptyField(password)
  }

  func testFailureArrivingInSettingsBadgesTheSyncTab() {
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-feedback-sequence"])
    navigate(to: "Settings", in: app)
    tapNavigationLink("Apple Health", in: app)
    let syncTab = app.tabDestination("Sync")
    XCTAssertTrue(syncTab.waitForExistence(timeout: 5))
    let attention = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "Needs attention", "!")
    XCTAssertFalse(attention.evaluate(with: syncTab))
    for step in 1...5 { advanceFeedback(to: step, in: app) }
    let badged = XCTNSPredicateExpectation(predicate: attention, object: syncTab)
    XCTAssertEqual(XCTWaiter.wait(for: [badged], timeout: 5), .completed,
                   "The Sync tab names a failure: \(String(describing: syncTab.value))")
    attachScreenshot(named: "sync-tab-failure-badge", from: app)
    XCTAssertTrue(app.navigationBars["Apple Health"].exists, "A failure never interrupts the current screen")
    navigate(to: "Sync", in: app)
    let title = app.staticTexts["SyncProgressTitle"]
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertEqual(title.label, "Couldn’t reach Tandem")
    XCTAssertEqual(app.buttons["SyncNowButton"].label, "Sync now")
  }

  func testWelcomeShowsRecordTypesAndKeepsThePrivacyNoteReachable() {
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-new-account"])
    let action = app.buttons["GetStartedButton"]
    XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 8))
    attachScreenshot(named: "welcome-first-view", from: app)
    let window = app.windows.firstMatch.frame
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
      XCTAssertLessThanOrEqual(element.frame.maxY, action.frame.minY - 8, "\(name) should end above Get started")
    }
    XCTAssertTrue(action.isHittable)
    attachScreenshot(named: "welcome-privacy", from: app)
  }

  @available(iOS 27.0, *)
  func testVoiceOverNamesTandemFieldsAndAnnouncesTheRegionalDisclosure() throws {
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
    XCTAssertLessThan(password, disclosure)
    XCTAssertLessThan(disclosure, connect)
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
    let window = app.windows.firstMatch.frame
    if category == .large, !UIAccessibility.isBoldTextEnabled, window.width >= 375, window.height >= 667 {
      XCTAssertTrue(disclosure.exists)
      XCTAssertLessThanOrEqual(disclosure.frame.maxY, connect.frame.minY - 8,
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
      XCTAssertLessThanOrEqual(field.frame.maxY, connect.frame.minY - 8)
    }
    XCTAssertEqual(email.label, "Tandem Source email")
    attachScreenshot(named: "sign-in-fields", from: app)

    revealFormControl(disclosure, in: app, above: connect)
    XCTAssertTrue(disclosure.isHittable)
    for phrase in ["Tandem’s US and EU servers", "email and password", "Keychain"] {
      XCTAssertTrue(disclosure.label.contains(phrase))
    }
    XCTAssertGreaterThanOrEqual(disclosure.frame.height, 0.85 * footnote)
    XCTAssertGreaterThanOrEqual(disclosure.frame.maxY, app.navigationBars.firstMatch.frame.maxY + footnote)
    XCTAssertLessThanOrEqual(disclosure.frame.maxY, connect.frame.minY - 8)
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
    XCTAssertGreaterThan(account.frame.midY, app.frame.midY)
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
    XCTAssertTrue(app.buttons["ConnectTandemButton"].waitForNonExistence(timeout: 10),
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

  func testSettingsCanConfirmTheStandardChoiceBeforeTheFirstImport() {
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-concentration-setup",
                                                        "--pumpsync-screenshot-initial-sync"])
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
    XCTAssertTrue(unobscuredContent(in: app).contains(CGPoint(x: standard.frame.midX, y: standard.frame.midY)))
    attachScreenshot(named: "settings-standard-selected", from: app)
    navigate(to: "Sync", in: app)
    XCTAssertTrue(app.buttons["Start first import"].waitForExistence(timeout: 5))
    XCTAssertFalse(confirm.exists)
    XCTAssertFalse(app.buttons["RecentSyncRow0"].exists)
    attachScreenshot(named: "settings-confirmed-before-import", from: app)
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
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-concentration-setup",
                                                        "--pumpsync-screenshot-initial-sync"])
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
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-unbound-concentration",
                                                        "--pumpsync-screenshot-initial-sync"])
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
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-concentration-setup",
                                                        "--pumpsync-screenshot-initial-sync"])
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
    navigate(to: "Settings", in: app)
    tapNavigationLink("Insulin concentration", in: app)
    let savedChoice = app.buttons["Concentration-U-500"]
    revealFormControl(savedChoice, in: app)
    XCTAssertTrue(savedChoice.wait(for: \.isSelected, toEqual: true, timeout: 5),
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
    let notice = app.descendants(matching: .any)["SetupNotice"].firstMatch
    XCTAssertTrue(notice.waitForExistence(timeout: 5))
    XCTAssertTrue(notice.label.contains("Apple Health is unavailable"))
    XCTAssertFalse(app.buttons["OpenHealthApp"].exists)
    XCTAssertFalse(app.buttons["AllowHealthAccessButton"].exists)
    navigate(to: "Settings", in: app)
    tapNavigationLink("Apple Health", in: app)
    XCTAssertTrue(app.staticTexts["HealthUnavailable"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["OpenHealthApp"].exists)
    XCTAssertFalse(app.staticTexts["Change access in the Health app"].exists)
  }

  func testFailedHealthRequestExplainsRetryAndCanContinue() {
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-health-setup", "--pumpsync-screenshot-initial-sync",
                                                        "--pumpsync-screenshot-health-error"])
    let request = app.buttons["AllowHealthAccessButton"]
    XCTAssertTrue(request.wait(for: \.isHittable, toEqual: true, timeout: 5))
    request.tap()
    let notice = app.descendants(matching: .any)["SetupNotice"].firstMatch
    XCTAssertTrue(notice.waitForExistence(timeout: 5))
    XCTAssertTrue(notice.label.contains("Try again"))
    XCTAssertTrue(request.isEnabled)
    request.tap()
    XCTAssertTrue(app.buttons["ConfirmConcentrationButton"].waitForExistence(timeout: 5))
    XCTAssertFalse(notice.exists)
  }

  func testSetupExplainsHealthAccessThatIsOff() {
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-health-off", "--pumpsync-screenshot-initial-sync"])
    let notice = app.descendants(matching: .any)["SetupNotice"].firstMatch
    XCTAssertTrue(notice.waitForExistence(timeout: 5))
    XCTAssertTrue(notice.label.contains("Apple Health access is off"))
    XCTAssertEqual(app.descendants(matching: .any)["SetupProgress"].firstMatch.label, "Step 2 of 4, Apple Health")
    let openHealth = app.buttons["OpenHealthApp"]
    XCTAssertTrue(openHealth.exists)
    // On compact screens the Health app steps push Check again below the fold.
    let checkAgain = app.buttons["CheckHealthAccessAgain"]
    revealFormControl(checkAgain, in: app, above: openHealth)
    XCTAssertTrue(checkAgain.isHittable)
    XCTAssertFalse(app.buttons["AllowHealthAccessButton"].exists, "iOS asks only once")
    attachScreenshot(named: "setup-health-off", from: app)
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
    revealFormControl(range, in: app)
    XCTAssertTrue(range.isHittable)
    XCTAssertFalse(app.buttons["RecentSyncRow1"].exists)
    range.tap()
    app.buttons["Past 14 days"].tap()
    let older = app.buttons["RecentSyncRow1"]
    revealFormControl(older, in: app)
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
    XCTAssertTrue(connection.waitForExistence(timeout: 5))
    XCTAssertEqual(connection.label, "Connected to Tandem · US",
                   "Expose one connection status without the email or an extra symbol description")
    XCTAssertFalse(app.buttons["Sync now"].exists)
    XCTAssertGreaterThan(health.frame.midY, app.frame.midY)
    XCTAssertFalse(app.navigationBars.buttons["SyncNowButton"].exists)
    attachScreenshot(named: "setup-health", from: app)
    health.tap()
    let continueButton = app.buttons["ConfirmConcentrationButton"]
    XCTAssertTrue(continueButton.waitForExistence(timeout: 5),
                  "Allowing access moves setup to the concentration step")
    let progress = app.descendants(matching: .any)["SetupProgress"].firstMatch
    XCTAssertEqual(progress.label, "Step 3 of 4, Confirm insulin")
    revealFormControl(continueButton, in: app)
    continueButton.tap()
    XCTAssertTrue(app.buttons["Start first import"].waitForExistence(timeout: 5))
    XCTAssertEqual(progress.label, "Step 4 of 4, Choose history")
  }

  func testSetupProgressRevisitsReachedStepsAndKeepsHistoryChoice() {
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync"])
    let progress = app.descendants(matching: .any)["SetupProgress"].firstMatch
    let lastRange = app.buttons["HistoryRange-pastTwoWeeks"]
    revealFormControl(lastRange, in: app, above: app.buttons["SyncNowButton"])
    lastRange.tap()

    func revisit(_ number: Int, _ description: String) {
      if usesCompactSetupMenu {
        let menu = app.buttons["SetupProgress"]
        revealFormControl(menu, in: app, searchingUp: true)
        menu.tap()
        let option = app.descendants(matching: .any)["SetupStep-\(number)"].firstMatch
        XCTAssertTrue(option.wait(for: \.isHittable, toEqual: true, timeout: 5))
        if number == 3 { attachScreenshot(named: "review-setup-menu", from: app) }
        option.tap()
      } else {
        let step = app.buttons["SetupStep-\(number)"]
        revealFormControl(step, in: app, searchingUp: true)
        if number < 4 { XCTAssertEqual(step.value as? String, "Completed") }
        step.tap()
      }
      XCTAssertTrue(progress.wait(for: \.label, toEqual: "Step \(number) of 4, \(description)", timeout: 5))
    }
    revisit(3, "Confirm insulin")
    revisit(2, "Apple Health")
    revisit(1, "Connect Tandem")
    // The saved account action can be below the fold on compact screens.
    let edit = app.buttons["EditSavedTandemAccount"]
    revealFormControl(edit, in: app, above: app.buttons["ContinueFromTandemButton"])
    XCTAssertTrue(edit.isHittable)

    revisit(4, "Choose history")
    revealFormControl(lastRange, in: app, above: app.buttons["SyncNowButton"])
    XCTAssertTrue(lastRange.isSelected)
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
    XCTAssertTrue(app.buttons["EditSavedTandemAccount"].exists)
    remove.tap()
    confirmation.buttons["Disconnect"].tap()
    let username = app.textFields["TandemSourceEmailField"]
    XCTAssertTrue(username.waitForExistence(timeout: 5))
    replaceText(in: username, with: "unsaved@pumpsync.example", app: app)
    app.secureTextFields["Tandem password"].tap()
    app.secureTextFields["Tandem password"].typeText("unsaved-password\n")
    leaveTandemAccountPage(in: app)
    reopenTandemAfterDiscardingPassword(using: app.buttons["TandemAccountLink"], in: app)
    assertEmptyField(username)
    assertEmptyField(app.secureTextFields["Tandem password"])
    XCTAssertFalse(app.buttons["TandemRegionPicker"].exists)
    revealFormControl(app.buttons["Connect"], in: app, dismissingPasswordPrompt: true)
    XCTAssertFalse(app.buttons["Connect"].isEnabled)
  }

  func testLeavingTheAppDismissesConcentrationConfirmationsWithoutChangingTheChoice() {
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
      XCUIDevice.shared.press(.home)
      XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
      app.activate()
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
    for title in ["U-200", "U-500"] {
      let choice = app.buttons["Concentration-\(title)"]
      scrollTo(choice, in: app)
      XCTAssertTrue(meetsMinimumHitTargetDimension(choice.frame.height),
                    "Choice target must be at least 44 points: \(choice.frame)")
      choice.tap()
      let confirm = app.buttons["Use \(title)"].firstMatch
      XCTAssertTrue(confirm.waitForExistence(timeout: 5), "A non-standard concentration asks for confirmation")
      if title == "U-500" { attachScreenshot(named: "concentration-u500-confirmation", from: app) }
      dismissConfirmation(in: app)
      XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
      XCTAssertTrue(standard.wait(for: \.isSelected, toEqual: true, timeout: 5), "Cancel keeps the current setting")
      XCTAssertFalse(choice.isSelected)
    }
    let double = app.buttons["Concentration-U-200"]
    double.tap()
    let useDouble = app.buttons["Use U-200"].firstMatch
    XCTAssertTrue(useDouble.waitForExistence(timeout: 5))
    useDouble.tap()
    XCTAssertTrue(double.wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertFalse(standard.isSelected, "Only one concentration may be selected")
    attachScreenshot(named: "concentration-native-inline-selection", from: app)
    standard.tap()
    XCTAssertTrue(standard.wait(for: \.isSelected, toEqual: true, timeout: 5), "U-100 needs no confirmation")
    tapNavigationLink("How insulin conversion works", in: app)
    XCTAssertTrue(app.navigationBars["Insulin conversion"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["Current Selection"].exists)
    attachScreenshot(named: "review-insulin-conversion-overview", from: app)
    for (concentration, multiplier) in [("U-100", "1"), ("U-200", "2"), ("U-500", "5")] {
      let factor = app.descendants(matching: .any).matching(NSPredicate(
        format: "label == %@ AND value == %@", concentration, "Multiply by \(multiplier)")).firstMatch
      revealFormControl(factor, in: app)
      XCTAssertTrue(factor.isHittable, "Each conversion factor must be readable and accessible")
    }
    attachScreenshot(named: "review-insulin-conversion-factors", from: app)
    let finalGuidance = app.descendants(matching: .any).matching(NSPredicate(
      format: "label CONTAINS %@", "Confirm your concentration against your insulin prescription")).firstMatch
    revealFormControl(finalGuidance, in: app)
    XCTAssertTrue(finalGuidance.isHittable)
    attachScreenshot(named: "review-insulin-conversion-final-guidance", from: app)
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
    reveal(app.buttons["Save changes"])
    XCTAssertFalse(app.buttons["Save changes"].isEnabled)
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
      let evidence = XCTAttachment(string: "Unresolvable native contrast nodes: \(unresolvedNativeContrastNodes). These remain manual contrast checks; no conformance claim is made for inaccessible audit nodes.")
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
          let diagnostic = "CORE_SCREEN_AUDIT screen=\(screen) type=\(issue.auditType) "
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
          guard action.isHittable, app.frame.contains(action.frame) else { return false }
          let textInsideButton = element.elementType == .staticText
            && action.frame.insetBy(dx: -0.5, dy: -0.5).contains(element.frame)
          let identifiedButton = element.elementType == .button && element.identifier == "SyncNowButton"
          print("PRIMARY_ACTION_CONTRAST: type=\(element.elementType) labelFrame=\(element.frame) buttonFrame=\(action.frame)")
          guard textInsideButton || identifiedButton,
                let ratio = self.renderedTextContrast(action, centeredButtonTitle: true), ratio >= 4.5 else { return false }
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
        if !app.frame.contains(element.frame) {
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

  func testDarkModeCoreScreensRenderInScreenshotMode() async throws {
    useDarkAppearance()
    let app = launchScreenshotFixture()

    XCTAssertTrue(app.staticTexts["Sync"].waitForExistence(timeout: 5))
    try await verifyDarkAppearance(named: "appearance-sync")

    navigate(to: "Settings", in: app)
    XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))
    try await verifyDarkAppearance(named: "appearance-settings")

    tapNavigationLink("Apple Health", in: app)
    XCTAssertTrue(app.staticTexts["PumpSync can write"].waitForExistence(timeout: 5))
    try await verifyDarkAppearance(named: "appearance-health")
  }

  /// Register cleanup with XCTest so a stop-on-failure assertion cannot
  /// leave the next test or the simulator in a different appearance.
  private func useDarkAppearance() {
    let previous = XCUIDevice.shared.appearance
    addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = previous }
    print("APPEARANCE_BEFORE rawValue=\(previous.rawValue)")
    XCUIDevice.shared.appearance = .dark
  }

  /// Check the system setting and wait for the actual grouped surfaces to change.
  private func verifyDarkAppearance(named name: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    let side = 24
    let deadline = ContinuousClock.now + .seconds(5)
    var screenshot = XCUIScreen.main.screenshot()
    var darkPixels = try darkPixelCount(in: screenshot, side: side)
    while darkPixels <= side * side / 2 && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(150))
      screenshot = XCUIScreen.main.screenshot()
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
    let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
      bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    let values = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
    return withExtendedLifetime(context) {
      (0..<(side * side)).count { values[$0] < 128 }
    }
  }

  func testIPadAppStoreScreenshots() async throws {
    let orientation: UIDeviceOrientation = capturesListingLandscape ? .landscapeLeft : .portrait
    if capturesOnlyAdditionalListingScreenshots {
      try await captureAdditionalListingScreenshots(prefix: "ipad-pro-13", orientation: orientation)
      return
    }
    let initialApp = launchScreenshotFixture(
      orientation: orientation,
      launchArguments: ["--pumpsync-screenshot-initial-sync"]
    )
    XCTAssertTrue(initialApp.buttons["Start first import"].waitForExistence(timeout: 5))
    let list = initialApp.collectionViews.containing(.button, identifier: "SyncNowButton").firstMatch
    if list.exists, list.frame.width >= 900, UIApplication.shared.preferredContentSizeCategory == .large {
      let action = initialApp.buttons["SyncNowButton"].frame
      XCTAssertLessThan(action.width, list.frame.width * 0.85, "Wide windows should keep a readable form width")
      XCTAssertEqual(action.midX, list.frame.midX, accuracy: 2)
    }
    try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-01-status-overview.png", from: initialApp)
    initialApp.terminate()

    let app = launchScreenshotFixture(orientation: orientation)
    XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
    try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-02-sync-workflow.png", from: app)

    navigate(to: "Settings", in: app)
    XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))
    showImportSettingsBesideListIfSplit(in: app)
    try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-03-settings-pumpsync.png", from: app)

    tapNavigationLink("Tandem account", in: app)
    XCTAssertTrue(savedTandemEmail(in: app).waitForExistence(timeout: 5))
    try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-06-tandem-account.png", from: app)
    tapBack(in: app)

    tapNavigationLink("Apple Health", in: app)
    XCTAssertTrue(app.staticTexts["PumpSync can write"].waitForExistence(timeout: 5))
    try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-07-apple-health.png", from: app)

    tapBack(in: app)
    tapNavigationLink("Data and privacy", in: app)
    XCTAssertTrue(app.staticTexts["Pump data"].waitForExistence(timeout: 5))
    try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-08-data-handling.png", from: app)

    tapBack(in: app)
    tapNavigationLink("Support and diagnostics", in: app)
    revealDeveloperDiagnosticsSection(in: app)
    try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-09-developer.png", from: app)
    app.terminate()
    try await captureAdditionalListingScreenshots(prefix: "ipad-pro-13", orientation: orientation)
  }

  func testIPhoneAppStoreScreenshots() async throws {
    let capturesInnerDisplay = ProcessInfo.processInfo.environment["PUMPSYNC_LISTING_SCREENSHOT_URL"] != nil
    // The open Duo's screen is rotated relative to the device's portrait orientation.
    let orientation: UIDeviceOrientation = capturesInnerDisplay && !capturesListingLandscape ? .landscapeLeft : .portrait
    if capturesOnlyAdditionalListingScreenshots {
      try await captureAdditionalListingScreenshots(
        prefix: "iphone", orientation: orientation, verifyInnerDisplay: capturesInnerDisplay
      )
      return
    }
    let initialApp = launchScreenshotFixture(
      orientation: orientation,
      launchArguments: ["--pumpsync-screenshot-initial-sync"]
    )
    XCTAssertTrue(initialApp.buttons["Start first import"].waitForExistence(timeout: 5))
    if capturesInnerDisplay {
      try assertListingOnInnerDisplay(initialApp)
    }
    try await attachListingScreenshot(named: "iphone-app-store-listing-01-status-overview.png", from: initialApp)
    initialApp.terminate()

    let app = launchScreenshotFixture(orientation: orientation)
    XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
    try await attachListingScreenshot(named: "iphone-app-store-listing-02-sync-workflow.png", from: app)

    navigate(to: "Settings", in: app)
    XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))
    showImportSettingsBesideListIfSplit(in: app)
    try await attachListingScreenshot(named: "iphone-app-store-listing-03-settings-pumpsync.png", from: app)

    tapNavigationLink("Tandem account", in: app)
    XCTAssertTrue(savedTandemEmail(in: app).waitForExistence(timeout: 5))
    try await attachListingScreenshot(named: "iphone-app-store-listing-06-tandem-account.png", from: app)
    tapBack(in: app)

    tapNavigationLink("Apple Health", in: app)
    XCTAssertTrue(app.staticTexts["PumpSync can write"].waitForExistence(timeout: 5))
    try await attachListingScreenshot(named: "iphone-app-store-listing-07-apple-health.png", from: app)
    tapBack(in: app)

    tapNavigationLink("Insulin concentration", in: app)
    XCTAssertTrue(app.buttons["Concentration-U-100"].waitForExistence(timeout: 5))
    attachScreenshot(named: "iphone-insulin-concentration-alignment.png", from: app)
    tapBack(in: app)

    tapNavigationLink("Data and privacy", in: app)
    XCTAssertTrue(app.staticTexts["Pump data"].waitForExistence(timeout: 5))
    try await attachListingScreenshot(named: "iphone-app-store-listing-08-data-handling.png", from: app)
    tapBack(in: app)

    tapNavigationLink("Support and diagnostics", in: app)
    revealDeveloperDiagnosticsSection(in: app)
    try await attachListingScreenshot(named: "iphone-app-store-listing-09-developer.png", from: app)
    app.terminate()
    try await captureAdditionalListingScreenshots(prefix: "iphone", orientation: orientation)
  }

  private func captureAdditionalListingScreenshots(
    prefix: String, orientation: UIDeviceOrientation, verifyInnerDisplay: Bool = false
  ) async throws {
    let screenshotPrefix = "\(prefix)-app-store-listing"
    let setup = launchScreenshotFixture(orientation: orientation, launchArguments: ["--pumpsync-screenshot-new-account"])
    let start = setup.buttons["GetStartedButton"]
    revealFormControl(start, in: setup)
    start.tap()
    let progress = setup.descendants(matching: .any)["SetupProgress"].firstMatch
    XCTAssertTrue(progress.waitForExistence(timeout: 5))
    XCTAssertEqual(progress.label, "Step 1 of 4, Connect Tandem")
    if verifyInnerDisplay {
      try assertListingOnInnerDisplay(setup)
    }
    try await attachListingScreenshot(named: "\(screenshotPrefix)-00-connect-tandem.png", from: setup)
    setup.terminate()

    let sync = launchScreenshotFixture(orientation: orientation, launchArguments: ["--pumpsync-screenshot-sync-success"])
    let summary = sync.buttons["RecentSyncRow0"]
    revealFormControl(summary, in: sync)
    summary.tap()
    XCTAssertTrue(sync.staticTexts["SyncSamplesSaved"].waitForExistence(timeout: 5))
    try await attachListingScreenshot(named: "\(screenshotPrefix)-02a-sync-result-details.png", from: sync)
    sync.terminate()

    let preview = launchScreenshotFixture(
      orientation: orientation, launchArguments: ["--pumpsync-screenshot-preview", "populated"]
    )
    navigate(to: "Settings", in: preview)
    tapNavigationLink("Support and diagnostics", in: preview)
    tapNavigationLink("Inspect source data", in: preview)
    XCTAssertTrue(preview.staticTexts["PreviewSafetyNotice"].waitForExistence(timeout: 8))
    let record = preview.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Carbohydrates")).firstMatch
    revealFormControl(record, in: preview)
    try await attachListingScreenshot(named: "\(screenshotPrefix)-10-source-data.png", from: preview)
  }

  private func assertListingOnInnerDisplay(_ app: XCUIApplication) throws {
    let frame = try XCTUnwrap(app.screenshot().image.cgImage)
    XCTAssertTrue(
      (2006...2007).contains(min(frame.width, frame.height)) && (2852...2853).contains(max(frame.width, frame.height)),
      "Set the iPhone Duo to Open so the app is on its inner display"
    )
  }

  func testInitialImportPickerRemainsReachable() {
    let app = launchScreenshotFixture(launchArguments: ["--pumpsync-screenshot-initial-sync"])
    let action = app.buttons["SyncNowButton"]
    XCTAssertTrue(action.waitForExistence(timeout: 5))
    let last = app.buttons["HistoryRange-pastTwoWeeks"]
    if UIApplication.shared.preferredContentSizeCategory == .large, !UIAccessibility.isBoldTextEnabled,
       app.frame.width >= 375, app.frame.height >= 667, app.frame.width < app.frame.height {
      // Before scrolling, a standard-size portrait window can show all four choices.
      for item in ["startFromNow", "pastTwoDays", "pastWeek", "pastTwoWeeks"] {
        let row = app.buttons["HistoryRange-" + item]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(meetsMinimumHitTargetDimension(row.frame.height), "Small hit area for \(item)")
        XCTAssertLessThanOrEqual(row.frame.maxY, action.frame.minY - 8, "\(item) starts behind the pinned bar")
        XCTAssertTrue(row.isHittable, item)
      }
      attachScreenshot(named: "initial-import-all-choices", from: app)
    }
    revealFormControl(last, in: app, above: action)
    XCTAssertTrue(last.isHittable)
    XCTAssertGreaterThanOrEqual(last.frame.minX, 0)
    XCTAssertLessThanOrEqual(last.frame.maxX, app.windows.firstMatch.frame.maxX)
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
    XCTAssertLessThanOrEqual(last.frame.maxY, action.frame.minY - 8, "The last range must end above the action bar")
    let footer = app.staticTexts["SetupHistoryFooter"]
    revealFormControl(footer, in: app, above: action)
    XCTAssertTrue(footer.exists, "The last line must be reachable")
    XCTAssertTrue(footer.isHittable)
    XCTAssertLessThanOrEqual(footer.frame.maxY, action.frame.minY - 8, "The footer ends above the action bar")
    attachScreenshot(named: "setup-action-bar-scrolled-to-end", from: app)
  }

  /// iPad landscape puts the setup header beside its form and the Sync status beside History when the content beside
  /// the tab sidebar is at least 860 pt wide; portrait, and a narrower landscape such as iPad mini's, keep one centred
  /// column.
  func testIPadArrangesSetupAndSyncByWindowShape() throws {
    continueAfterFailure = true
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Two panes need an iPad-sized window") }
    let landscape = launchScreenshotFixture(orientation: .landscapeLeft,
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
    let status = home.staticTexts["SyncCompletionDetail"].exists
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
    let window = portrait.windows.firstMatch.frame
    XCTAssertLessThanOrEqual(portraitAction.frame.width, 560 * 1.5, "Portrait keeps one capped column")
    XCTAssertEqual(portraitAction.frame.midX, window.midX, accuracy: 2, "The column is centred")
  }

  /// In two panes, History shows its placeholder while the first sync runs, so the right pane is never blank.
  func testIPadTwoPaneFirstSyncShowsHistoryPlaceholder() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Two panes need an iPad-sized window") }
    defer { restorePortraitIfNeeded() }
    let app = launchScreenshotFixture(orientation: .landscapeLeft,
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
  private func assertStatusCardBesideHistory(in app: XCUIApplication, _ moment: String,
                                             file: StaticString = #filePath, line: UInt = #line) {
    let heading = app.staticTexts["RecentSyncsHeading"]
    let card = app.cells.containing(.any, identifier: "SyncInlineStatus").firstMatch
    for _ in 0..<20 {
      if card.exists && heading.exists && card.frame.maxX < heading.frame.minX {
        print("SYNC HOME \(moment): card \(card.frame), heading \(heading.frame)")
        XCTAssertLessThan(card.frame.minY, heading.frame.maxY,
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
    let save = app.buttons["Save changes"]
    XCTAssertTrue(passwordCell.waitForExistence(timeout: 5))
    XCTAssertTrue(save.exists)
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
    if app.windows.firstMatch.frame.width >= 1000 {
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
    let factorRow = app.descendants(matching: .any).matching(NSPredicate(
      format: "label == %@ AND value == %@", "U-100", "Multiply by 1")).firstMatch
    XCTAssertTrue(factorRow.waitForExistence(timeout: 5))
    XCTAssertGreaterThanOrEqual(factorRow.frame.minX, app.buttons["InsulinConcentrationLink"].frame.maxX,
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
    guard app.windows.firstMatch.frame.width < 760 else {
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
    XCTAssertTrue(app.navigationBars["Insulin concentration"].waitForExistence(timeout: 5),
                  "Back returns to the page it was opened from")
  }

  /// The docked keyboard must not make a portrait window look landscape and swap the setup step being typed into.
  func testIPadKeyboardKeepsSetupInOneColumn() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Only a wide iPad can reach two panes") }
    let app = launchScreenshotFixture(orientation: .portrait, launchArguments: ["--pumpsync-screenshot-new-account"])
    let start = app.buttons["GetStartedButton"]
    XCTAssertTrue(start.waitForExistence(timeout: 5))
    waitForWindowShape(landscape: false, in: app)
    guard app.windows.firstMatch.frame.width >= 860 else {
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
    XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: username)], timeout: 5),
                   .completed, "The username field takes keyboard focus")
    // With a hardware keyboard connected, iPad shows only a shortcuts bar. Its keyboard button docks the full one,
    // which is what can make a portrait window shorter than it is wide.
    let keyboard = app.keyboards.firstMatch
    if keyboard.waitForExistence(timeout: 5), keyboard.frame.height < 200 {
      let show = keyboard.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR identifier CONTAINS[c] %@",
                                                       "keyboard", "keyboard")).firstMatch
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
    let window = app.windows.firstMatch.frame
    XCTAssertLessThan(window.width, window.height)
    XCTAssertGreaterThan(window.width, window.height - keyboard.frame.height,
                         "The docked keyboard leaves the visible area wider than it is tall")
    // Check while the keyboard is docked: typing sends hardware key events, which can collapse it to the bar again.
    RunLoop.current.run(until: Date.now.addingTimeInterval(1))
    let title = app.staticTexts["SetupTitle"]
    XCTAssertTrue(title.exists)
    XCTAssertLessThan(title.frame.maxY, username.frame.minY, "The header stays above the fields in one column")
    XCTAssertTrue(username.value(forKey: "hasKeyboardFocus") as? Bool ?? false, "The field keeps keyboard focus")
    attachScreenshot(named: "ipad-portrait-setup-keyboard", from: app)
    username.typeText("pilot")
    XCTAssertEqual(username.value as? String, "pilot", "The field kept what was typed")
  }

  /// The width the app chooses its arrangement from: the window, less the iPad tab sidebar when it is showing. The tab
  /// rows are inset by the same amount on each side of the sidebar.
  private func contentWidth(in app: XCUIApplication) -> CGFloat {
    let window = app.windows.firstMatch.frame
    let tab = app.cells.containing(.staticText, identifier: "Settings").firstMatch
    guard tab.exists, tab.frame.maxX < window.midX else { return window.width }
    return window.width - (tab.frame.maxX + tab.frame.minX)
  }

  private func restorePortraitIfNeeded() {
    if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
  }

  /// Wait for the requested rotation. Reversing it on the first stale
  /// frame can interrupt the animation and make XCTest wait a full minute.
  private func waitForWindowShape(landscape: Bool, in app: XCUIApplication,
                                  file: StaticString = #filePath, line: UInt = #line) {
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

  private func launchScreenshotFixture(
    orientation: UIDeviceOrientation = .portrait,
    launchArguments: [String] = [],
    launchEnvironment: [String: String] = [:]
  ) -> XCUIApplication {
    if #available(iOS 27.0, *) {
      // Restore normal gestures even if an earlier VoiceOver run was interrupted.
      do { try XCUIDevice.shared.voiceOverService.disable() }
      catch { XCTFail("Could not restore normal simulator gestures: \(error)") }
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

  private func reopenTandemAfterDiscardingPassword(using control: XCUIElement, in app: XCUIApplication,
                                                  destination title: String = "Tandem account") {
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

  /// In the Settings split view the Tandem account page opens beside the list, which would make listing shot 03 the
  /// same as shot 06. Show the import settings there instead.
  private func showImportSettingsBesideListIfSplit(in app: XCUIApplication) {
    let concentration = app.buttons["InsulinConcentrationLink"]
    guard savedTandemEmail(in: app).exists, concentration.isHittable else { return }
    concentration.tap()
    XCTAssertTrue(app.buttons["Concentration-U-100"].waitForExistence(timeout: 5))
    XCTAssertFalse(savedTandemEmail(in: app).exists, "Shot 03 must differ from shot 06")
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

  private func dismissSyntheticPasswordPrompt(in app: XCUIApplication) -> Bool {
    // iPhone shows the AutoFill prompt as a sheet; iPad shows it as an alert.
    let sheet = app.sheets["Save Password?"].firstMatch.exists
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

  private func dismissLogActions(in app: XCUIApplication) {
    let copy = app.buttons["CopyDiagnosticsLog"]
    XCTAssertTrue(copy.waitForExistence(timeout: 5))
    // At the largest text sizes the menu can cover most of a compact screen.
    // Choose the side of the menu with the most space, even on a side toolbar.
    let menu = copy.frame.union(app.buttons["ShareDiagnosticsLog"].frame)
      .union(app.buttons["ClearDiagnosticsLog"].firstMatch.frame)
    let bounds = app.frame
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
    app.coordinate(withNormalizedOffset: .zero).withOffset(offset).tap()
    XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
  }

  private func tapBack(in app: XCUIApplication) {
    // The Duo can place Back in a side toolbar. Some runtimes expose it as Other.
    let back = app.descendants(matching: .any).matching(identifier: "BackButton").firstMatch
    if back.exists { back.tap(); return }
    // In the Settings split view the list stays beside the page, so there is nothing to go back to.
    if app.buttons["TandemAccountLink"].exists && app.buttons["TandemAccountLink"].isHittable { return }
    app.navigationBars.buttons.firstMatch.tap()
  }

  private func replaceText(in field: XCUIElement, with text: String, app: XCUIApplication) {
    revealFormControl(field, in: app)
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
    XCTAssertTrue(value.isEmpty || value == field.placeholderValue,
                  "An abandoned edit must reload the empty saved field: \(field.identifier)")
  }

  private func navigate(to title: String, in app: XCUIApplication) {
    let destination = app.tabDestination(title)
    XCTAssertTrue(destination.waitForExistence(timeout: 5), "Could not find navigation item \(title)")
    destination.tap()
  }

  private func tapNavigationLink(_ title: String, in app: XCUIApplication) {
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

  private func assertDeveloperDiagnosticsVisible(in app: XCUIApplication) {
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

  private func revealDeveloperDiagnosticsSection(in app: XCUIApplication) {
    let header = app.staticTexts["Diagnostics"]
    scrollTo(header, in: app)
    XCTAssertTrue(header.waitForExistence(timeout: 5))
    XCTAssertTrue(header.isHittable)
  }

  /// Confirmation dialogs present as popovers on current iOS: a phone may show no Cancel button.
  private func dismissConfirmation(in app: XCUIApplication) {
    let cancel = app.buttons["Cancel"].firstMatch
    let outside = app.otherElements["PopoverDismissRegion"].firstMatch
    if cancel.exists && cancel.isHittable { cancel.tap() }
    else if outside.exists { outside.tap() }
    else { app.navigationBars.firstMatch.staticTexts.firstMatch.tap() }
  }

  /// Editing hides Back. Cancel discards the draft, then Back returns to the summary.
  private func cancelTandemEditing(in app: XCUIApplication) {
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

  private func savedTandemEmail(in app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any)["SavedTandemEmail"].firstMatch
  }

  private func openManageTandemConnection(in app: XCUIApplication) {
    let manage = app.buttons["ManageTandemConnection"]
    revealFormControl(manage, in: app, dismissingPasswordPrompt: true)
    manage.tap()
    XCTAssertTrue(app.navigationBars["Manage connection"].waitForExistence(timeout: 5))
  }

  private func tapEditTandemAccount(in app: XCUIApplication) {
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

  private func revealFormControl(_ element: XCUIElement, in app: XCUIApplication,
                                 dismissingPasswordPrompt: Bool = false, above pinnedAction: XCUIElement? = nil,
                                 searchingUp: Bool = false) {
    for _ in 0..<48 {
      let scroll = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch
        : app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app
      // AutoFill can present its sheet after the reopened form already has focus.
      if dismissingPasswordPrompt && dismissSyntheticPasswordPrompt(in: app) { continue }
      // Rows not loaded yet are searched for downward unless the caller knows they are above.
      var offset = searchingUp ? 0.25 : -0.25
      if element.exists {
        let tabBar = app.tabBars.firstMatch
        let isBehindBottomTabBar = tabBar.exists && tabBar.frame.midY > app.frame.midY
          && element.frame.midY >= tabBar.frame.minY - 8
        // The pinned bar includes an 8-point inset before its button. Being
        // hittable in that inset can still leave the last line under the edge.
        let overlapsPinnedAction = pinnedAction.map { element.frame.maxY > $0.frame.minY - 8 } ?? false
        if element.isHittable && !isBehindBottomTabBar && !overlapsPinnedAction { return }
        let distanceToCenter = element.frame.midY - app.frame.midY
        let distance = min(0.4, max(0.08, abs(distanceToCenter) / max(1, scroll.frame.height)))
        offset = distanceToCenter < 0 && !overlapsPinnedAction ? distance : -distance
      }
      // Native rows may not exist until they approach the viewport. Small,
      // slow drags reveal them without full-swipe momentum skipping the target.
      let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      let finish = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 + offset))
      start.press(forDuration: 0.05, thenDragTo: finish, withVelocity: .slow, thenHoldForDuration: 0.1)
    }
    recordUIState(named: "unreachable-form-control", in: app)
    XCTFail("Form control must be reachable: \(element)")
  }

  private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
    for _ in 0..<24 {
      let tabBar = app.tabBars.firstMatch
      let isBehindBottomTabBar = element.exists && tabBar.exists && tabBar.frame.midY > app.frame.midY
        && element.frame.midY >= tabBar.frame.minY - 8
      if element.isHittable && !isBehindBottomTabBar { return }
      let scroll = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.scrollViews.firstMatch
      guard scroll.exists else { return }
      if element.exists && element.frame.midY < scroll.frame.midY { scroll.swipeDown() }
      else { scroll.swipeUp() }
    }
  }

  private var capturesListingLandscape: Bool {
    ProcessInfo.processInfo.environment["PUMPSYNC_LISTING_ORIENTATION"] == "landscape"
  }

  private var capturesOnlyAdditionalListingScreenshots: Bool {
    ProcessInfo.processInfo.environment["PUMPSYNC_LISTING_SCREENSHOT_SET"] == "additional"
  }

  private func attachListingScreenshot(named name: String, from app: XCUIApplication) async throws {
    guard let captureURL = ProcessInfo.processInfo.environment["PUMPSYNC_LISTING_SCREENSHOT_URL"] else {
      attachScreenshot(named: name, from: app)
      return
    }

    guard let url = URL(string: captureURL), url.scheme == "http", url.host() == "127.0.0.1",
          url.port != nil, url.user() == nil, url.password() == nil, url.query() == nil, url.fragment() == nil,
          url.path().hasPrefix("/screenshot/"), url.lastPathComponent.count >= 32 else {
      return XCTFail("A native display capture requires a local simulator helper")
    }
    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
    let session = URLSession(configuration: .ephemeral)
    defer { session.finishTasksAndInvalidate() }
    // A thrown URL error can include the complete private route in a test log.
    guard let (png, response) = try? await session.data(for: request) else {
      return XCTFail("The local simulator capture helper did not respond")
    }
    guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType == "image/png" else {
      return XCTFail("Could not capture the native simulator display")
    }
    let attachment = XCTAttachment(data: try opaquePNG(png), uniformTypeIdentifier: UTType.png.identifier)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// simctl framebuffer captures carry an alpha channel even though every pixel is opaque.
  /// App Store Connect rejects screenshots with alpha, so redraw into an RGB bitmap and
  /// re-encode. Opaque pixels are copied unchanged.
  private func opaquePNG(_ data: Data) throws -> Data {
    let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
    let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let colorSpace = try XCTUnwrap(image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB))
    let context = try XCTUnwrap(
      CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    )
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let opaque = try XCTUnwrap(context.makeImage())
    let output = NSMutableData()
    let destination = try XCTUnwrap(
      CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, opaque, nil)
    XCTAssertTrue(CGImageDestinationFinalize(destination), "Could not encode the opaque screenshot")
    return output as Data
  }

  private func attachScreenshot(named name: String, from app: XCUIApplication) {
    // XCUITest can crop a landscape window to its old portrait bounds after
    // rotation. The screen capture tracks the actual orientation on iPadOS.
    let capture = XCUIDevice.shared.orientation.isLandscape && app.state == .runningForeground
      ? XCUIScreen.main.screenshot() : app.screenshot()
    let attachment = XCTAttachment(screenshot: capture)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  private func recordUIState(named name: String, in app: XCUIApplication) {
    attachScreenshot(named: name, from: app)
    let attachment = XCTAttachment(string: app.debugDescription)
    attachment.name = name + "-hierarchy"
    attachment.lifetime = .keepAlways
    add(attachment)
    print("UISTATE \(name)\n\(app.debugDescription)")
  }
}
