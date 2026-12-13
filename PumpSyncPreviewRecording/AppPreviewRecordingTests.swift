import XCTest

/// Drives the App Store preview story while `Scripts/ios/record-app-previews.sh` records the
/// simulator. It logs each beat and tap so the compositor can place captions and touch
/// hotspots. Skipped unless the recording script sets `PUMPSYNC_APP_PREVIEW_EVENTS`.
@MainActor
final class AppPreviewRecordingTests: XCTestCase {
  private var events: [[String: Any]] = []
  private lazy var app = XCUIApplication()
  /// The landscape screen, logged in place of the app window when the window is resizable.
  private var landscapeScreen: CGRect?

  override func setUpWithError() throws {
    continueAfterFailure = false
    try XCTSkipUnless(eventsPath?.isEmpty == false, "Runs only from Scripts/ios/record-app-previews.sh")
  }

  nonisolated private var eventsPath: String? {
    ProcessInfo.processInfo.environment["PUMPSYNC_APP_PREVIEW_EVENTS"]
  }

  /// The device orientation that lays the app out in the requested orientation. The open Duo's
  /// inner screen is rotated relative to the device, so its landscape layout needs a portrait device.
  private var orientation: UIDeviceOrientation {
    let environment = ProcessInfo.processInfo.environment
    let wantsLandscape = environment["PUMPSYNC_APP_PREVIEW_ORIENTATION"] == "landscape"
    let screenIsRotated = environment["PUMPSYNC_APP_PREVIEW_ROTATED_SCREEN"] == "1"
    return wantsLandscape != screenIsRotated ? .landscapeLeft : .portrait
  }

  func testRecordAppPreviewStory() throws {
    XCUIDevice.shared.orientation = orientation
    // health-setup leaves Apple Health access undetermined, so setup shows its Health step.
    // Allowing it there grants synthetic access; the system sheet never opens.
    app.launchArguments = ["--pumpsync-screenshot-mode", "--pumpsync-app-preview", "--pumpsync-screenshot-new-account",
                           "--pumpsync-screenshot-health-setup"]
    app.launchEnvironment["PUMPSYNC_SCREENSHOT_MODE"] = "1"
    app.launch()
    defer { writeEvents() }

    // Welcome
    let getStarted = app.buttons["GetStartedButton"]
    XCTAssertTrue(getStarted.wait(for: \.isHittable, toEqual: true, timeout: 10))
    mark("welcome")
    hold(1.6)
    tap(getStarted, "getStarted")

    // Connect Tandem
    let username = app.textFields["TandemSourceEmailField"]
    XCTAssertTrue(username.waitForExistence(timeout: 5))
    mark("connect")
    hold(0.6)
    tap(username, "username")
    type("alex@example.com", into: username)
    let password = app.secureTextFields["Tandem password"]
    tap(password, "password")
    type("preview-only", into: password)
    let connect = app.buttons["ConnectTandemButton"]
    XCTAssertTrue(connect.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    dismissKeyboardIfCovering(connect)
    hold(0.4)
    tap(connect, "connectTandem")

    // Health access, then insulin concentration
    let health = app.buttons["AllowHealthAccessButton"]
    let confirm = app.buttons["ConfirmConcentrationButton"]
    XCTAssertTrue(waitForEither(health, confirm, timeout: 10))
    dismissPasswordPrompt()
    if health.exists && health.isHittable {
      mark("health")
      hold(1.0)
      tap(health, "allowHealth")
    }
    XCTAssertTrue(waitUntilHittable(confirm, timeout: 15))
    mark("concentration")
    hold(1.2)
    frame(app.buttons["Concentration-U-100"], "u100")
    tap(confirm, "confirmConcentration")

    // History range and first import
    let range = app.buttons["HistoryRange-pastTwoWeeks"]
    let start = app.buttons["Start first import"]
    XCTAssertTrue(range.waitForExistence(timeout: 5))
    mark("history")
    hold(1.0)
    // XCTest can report the row as hittable while the pinned action covers it.
    if range.frame.maxY > start.frame.minY {
      app.collectionViews.firstMatch.swipeUp(velocity: .slow)
    }
    XCTAssertLessThanOrEqual(range.frame.maxY, start.frame.minY)
    tap(range, "pastTwoWeeks")
    XCTAssertTrue(range.wait(for: \.isSelected, toEqual: true, timeout: 5))
    hold(0.6)
    tap(start, "startImport")

    // First sync: the stage bar walks Prepare, Download, Save to Health
    let stageBar = app.descendants(matching: .any)["SyncStageBar"].firstMatch
    if stageBar.waitForExistence(timeout: 5) { frame(stageBar, "stageBar") }
    mark("syncRunning")
    // Let the demo stages play before querying again: constant accessibility snapshots run on the
    // app's main thread and stretched the iPad's 5.5-second sync to about 28 seconds.
    hold(syncSeconds)
    let firstRow = app.buttons["RecentSyncRow0"]
    XCTAssertTrue(firstRow.waitForExistence(timeout: 20))
    let status = app.descendants(matching: .any)["SyncInlineStatus"].firstMatch
    mark("syncDone")
    if status.exists { frame(status, "statusCard") }
    frame(firstRow, "firstRow")
    hold(2.4)

    // Sync details
    tap(firstRow, "openDetails")
    hold(0.8)
    XCTAssertTrue(app.navigationBars["Sync details"].waitForExistence(timeout: 10))
    mark("details")
    let saved = app.staticTexts["SyncSamplesSaved"]
    if saved.exists { frame(saved, "savedCount") }
    hold(2.0)
    // Drag on the app itself: resolving the details list first took about 27 seconds of static footage.
    mark("detailsScroll")
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
      .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)),
             withVelocity: .slow, thenHoldForDuration: 0.3)
    hold(1.4)
    tapBack("detailsBack")

    // A routine Sync now adds the records logged since
    let syncNow = app.buttons["SyncNowButton"]
    XCTAssertTrue(waitUntilHittable(syncNow, timeout: 10))
    hold(0.8)
    tap(syncNow, "syncNow")
    mark("syncNowRunning")
    hold(syncSeconds)
    XCTAssertTrue(app.buttons["RecentSyncRow1"].waitForExistence(timeout: 20))
    mark("syncNowDone")
    hold(1.8)

    // Settings: Apple Health and background sync
    tap(settingsDestination(), "settingsTab")
    let healthLink = app.buttons["AppleHealthLink"]
    XCTAssertTrue(healthLink.waitForExistence(timeout: 5))
    mark("settings")
    hold(1.6)
    tap(healthLink, "appleHealth")
    mark("appleHealth")
    hold(2.4)
    mark("end")
  }

  /// The iPad multitasking preview, recorded in Windowed Apps on the dedicated preview simulator:
  /// the sidebar hides and returns, the window shrinks twice, floats in Slide Over, fills the
  /// screen again, and the iPad turns to portrait. It starts by filling the screen. Move & Resize >
  /// Left is left out: in a single-window take it sent the window into Slide Over, not the left half.
  func testRecordMultitaskingStory() throws {
    XCUIDevice.shared.orientation = .landscapeLeft
    app.launchArguments = ["--pumpsync-screenshot-mode", "--pumpsync-screenshot-recent-syncs"]
    app.launchEnvironment["PUMPSYNC_SCREENSHOT_MODE"] = "1"
    app.launch()
    // A teardown block also runs after a failed step, so a failed take still logs how far it got.
    addTeardownBlock { @MainActor in self.writeEvents() }
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    landscapeScreen = springboard.windows.firstMatch.frame
    XCTAssertTrue(app.buttons["SyncNowButton"].waitForExistence(timeout: 10))
    if app.windows.firstMatch.frame.width < springboard.windows.firstMatch.frame.width {
      mark("fillAtLaunch")
      try windowMenu(springboard, "Fill")
    }
    let sidebarToggle = app.buttons.matching(NSPredicate(format: "identifier ==[c] %@", "togglesidebar")).firstMatch
    XCTAssertTrue(sidebarToggle.waitForExistence(timeout: 5))
    hold(1.5)

    // The sidebar hides and returns
    mark("sidebar")
    tap(sidebarToggle, "hideSidebar")
    hold(1.6)
    tap(sidebarToggle, "showSidebar")
    hold(1.4)

    // The window shrinks: a wide window keeps two panes, a narrower one a single column.
    // At full size SpringBoard reports the resize grabber in portrait points, so the first
    // drag starts from the screen corner itself.
    mark("resize")
    let screen = springboard.windows.firstMatch.frame
    drag(springboard, from: CGPoint(x: screen.maxX - 6, y: screen.maxY - 6), to: CGPoint(x: 1160, y: 880), "resizeWide")
    hold(1.8)
    mark("resizeWide")
    let grabber = springboard.otherElements["resize-grabber"].firstMatch
    XCTAssertTrue(grabber.waitForExistence(timeout: 5))
    let corner = grabber.frame
    drag(springboard, from: CGPoint(x: corner.midX, y: corner.midY), to: CGPoint(x: 1010, y: 820), "resizeNarrow")
    hold(1.8)
    mark("resizeNarrow")

    // Slide Over: the window floats over the Home Screen, then fills it
    try windowMenu(springboard, "Enter Slide Over")
    mark("slideOver")
    hold(2.4)
    try windowMenu(springboard, "Fill")
    mark("slideOverDone")
    hold(1.6)

    // The iPad turns to portrait, still filling the screen
    mark("rotate")
    XCUIDevice.shared.orientation = .portrait
    hold(2.0)
    mark("portrait")
    hold(3.0)
    mark("end")
  }

  /// Opens the window controls and picks a Move & Resize or Fill & Arrange item from Zoom's menu.
  private func windowMenu(_ springboard: XCUIApplication, _ item: String) throws {
    let controls = springboard.descendants(matching: .any)["window-controls:dev.ericslutz.PumpSync"].firstMatch
    XCTAssertTrue(controls.waitForExistence(timeout: 5), "No window controls")
    controls.tap()
    let zoom = springboard.buttons["Zoom-button"].firstMatch
    XCTAssertTrue(zoom.waitForExistence(timeout: 5), "No Zoom button")
    let f = zoom.frame
    events.append(["t": now(), "type": "tap", "name": "zoom\(item)", "x": f.midX, "y": f.midY,
                   "frame": [f.minX, f.minY, f.width, f.height]])
    zoom.press(forDuration: 1.0)
    let choice = springboard.buttons[item].firstMatch
    XCTAssertTrue(choice.waitForExistence(timeout: 5), "No \(item) in the window menu")
    // The menu springs open; a tap during that lands on another item, such as Enter Slide Over.
    hold(1.0)
    tap(choice, "menu\(item)")
    hold(1.2)
  }

  /// Drags in screen points, logging the press as a tap so the compositor shows a touch.
  private func drag(_ springboard: XCUIApplication, from start: CGPoint, to end: CGPoint, _ name: String) {
    let origin = springboard.coordinate(withNormalizedOffset: .zero)
    events.append(["t": now(), "type": "tap", "name": name, "x": start.x, "y": start.y,
                   "frame": [start.x - 20, start.y - 20, 40, 40]])
    origin.withOffset(CGVector(dx: start.x, dy: start.y))
      .press(forDuration: 0.4, thenDragTo: origin.withOffset(CGVector(dx: end.x, dy: end.y)),
             withVelocity: 500, thenHoldForDuration: 0.3)
  }

  /// AppPreviewDemo's preparing, downloading and saving stages, plus a little settling time.
  private let syncSeconds = 5.8

  // MARK: - Event log

  private func now() -> Double { Date().timeIntervalSince1970 }

  private func mark(_ name: String) {
    events.append(["t": now(), "type": "marker", "name": name])
  }

  private func frame(_ element: XCUIElement, _ name: String) {
    guard element.exists else { return }
    let f = element.frame
    events.append(["t": now(), "type": "frame", "name": name, "label": element.label,
                   "x": f.minX, "y": f.minY, "w": f.width, "h": f.height])
  }

  private func tap(_ element: XCUIElement, _ name: String) {
    XCTAssertTrue(waitUntilHittable(element, timeout: 10), "Not hittable: \(name)")
    let f = element.frame
    events.append(["t": now(), "type": "tap", "name": name, "x": f.midX, "y": f.midY,
                   "frame": [f.minX, f.minY, f.width, f.height]])
    element.tap()
  }

  /// AutoFill can offer to save the sign-in several seconds after Connect, over any later step.
  private func waitUntilHittable(_ element: XCUIElement, timeout: Double) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if dismissPasswordPromptIfShown() { continue }
      if element.exists && element.isHittable { return true }
      Thread.sleep(forTimeInterval: 0.3)
    }
    return element.exists && element.isHittable
  }

  /// A tab on iPhone; on iPad a sidebar item, where the first "Settings" match need not be the hittable one.
  private func settingsDestination() -> XCUIElement {
    let deadline = Date().addingTimeInterval(10)
    repeat {
      let buttons = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "Settings", "Settings"))
      let candidates = [app.tabBars.buttons["Settings"]]
        + (0..<min(buttons.count, 6)).map { buttons.element(boundBy: $0) }
        + [app.cells.containing(.staticText, identifier: "Settings").firstMatch]
      if let hittable = candidates.first(where: { $0.exists && $0.isHittable }) { return hittable }
      Thread.sleep(forTimeInterval: 0.3)
    } while Date() < deadline
    return app.buttons["Settings"].firstMatch
  }

  private func tapBack(_ name: String) {
    let back = app.descendants(matching: .any).matching(identifier: "BackButton").firstMatch
    tap(back.exists ? back : app.navigationBars.buttons.firstMatch, name)
  }

  private func hold(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

  private func waitForEither(_ a: XCUIElement, _ b: XCUIElement, timeout: Double) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if a.exists || b.exists { return true }
      Thread.sleep(forTimeInterval: 0.1)
    }
    return false
  }

  /// Types once the field has focus. A fresh simulator shows a one-time "slide to type" tip
  /// over the keyboard that takes focus from the field, so dismiss it and tap again.
  private func type(_ text: String, into field: XCUIElement) {
    for _ in 0..<3 {
      for surface in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
        let tip = surface.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "sliding your finger across the letters")).firstMatch
        if tip.exists, surface.buttons["Continue"].exists { surface.buttons["Continue"].tap() }
      }
      if hasKeyboardFocus(field) { break }
      Thread.sleep(forTimeInterval: 0.5)
      if !hasKeyboardFocus(field) { field.tap() }
    }
    field.typeText(text)
  }

  private func hasKeyboardFocus(_ field: XCUIElement) -> Bool {
    (field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
  }

  /// Waits a few seconds for AutoFill's save prompt so it is gone before the next beat is filmed.
  /// The wait costs no footage: the compositor cuts from the concentration beat.
  private func dismissPasswordPrompt() {
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
      if dismissPasswordPromptIfShown() { return }
      Thread.sleep(forTimeInterval: 0.3)
    }
  }

  /// On iPhone the prompt is a sheet in the app's tree. On iPad its out-of-process view can leave
  /// only an empty window there, so also look for its Not Now button directly and in SpringBoard.
  @discardableResult
  private func dismissPasswordPromptIfShown() -> Bool {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let candidates = [
      app.sheets["Save Password?"].firstMatch.buttons["Not Now"].firstMatch,
      app.buttons["Not Now"].firstMatch,
      springboard.buttons["Not Now"].firstMatch
    ]
    guard let decline = candidates.first(where: { $0.exists && $0.isHittable }) else { return false }
    decline.tap()
    _ = decline.waitForNonExistence(timeout: 3)
    return true
  }

  private func dismissKeyboardIfCovering(_ element: XCUIElement) {
    let keyboard = app.keyboards.firstMatch
    guard keyboard.exists, element.frame.maxY > keyboard.frame.minY else { return }
    let done = keyboard.buttons["return"].exists ? keyboard.buttons["return"] : keyboard.buttons["Return"]
    if done.exists { done.tap() }
  }

  private func writeEvents() {
    guard let eventsPath else { return }
    let window = landscapeScreen ?? app.windows.firstMatch.frame
    let payload: [String: Any] = [
      "orientation": window.width > window.height ? "landscape" : "portrait",
      "window": [window.width, window.height],
      "events": events
    ]
    do {
      let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
      try data.write(to: URL(fileURLWithPath: eventsPath), options: .atomic)
    } catch {
      XCTFail("Could not save the preview event log. \(error.localizedDescription)")
    }
  }
}
