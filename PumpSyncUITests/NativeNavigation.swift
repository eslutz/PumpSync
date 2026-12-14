import CoreGraphics
import XCTest

extension CGRect {
    /// The action bar begins eight points above the button. At 3× scale,
    /// adding the origin and height of a text frame can round one bit above
    /// the exact boundary. Allow only floating-point noise, never a pixel.
    var setupContentMaxY: CGFloat { minY - 8 + 1e-9 }
}

@MainActor
extension XCUIApplication {
  /// The open Duo can report a portrait application frame while its window
  /// and every element inside it are in landscape coordinates.
  var windowFrame: CGRect { windows.firstMatch.frame }

  /// A tab rail near a bottom corner must not obscure the entire width of a row.
  func bottomTabEdge(in window: CGRect) -> CGFloat? {
    let tabs = tabBars.firstMatch
    guard tabs.exists else { return nil }
    let bar = tabs.frame
    guard bar.width > bar.height, bar.midY > window.midY else { return nil }
    return min(window.maxY, bar.minY)
  }

  /// Vertical space left by the system bars and the Sync action. Keep the
  /// requested lower margin only where no bottom tab bar supplies an edge.
  func visibleContentFrame(bottomMargin: CGFloat = 0) -> CGRect {
    let window = windowFrame
    let navigation = navigationBars.firstMatch
    let action = buttons["SyncNowButton"]
    var top = navigation.exists ? max(window.minY, navigation.frame.maxY) : window.minY
    var bottom = bottomTabEdge(in: window) ?? (window.maxY - bottomMargin)
    if action.exists {
      let button = action.frame
      if button.midY < window.midY {
        top = max(top, button.maxY)
      } else {
        bottom = min(bottom, button.minY)
      }
    }
    return CGRect(x: window.minX, y: top, width: window.width, height: max(0, bottom - top))
  }

  var syncHistoryList: XCUIElement {
    form(header: "RecentSyncsHeading", rowPrefix: "RecentSyncRow")
  }

  var sourceRecordList: XCUIElement {
    form(header: "PreviewSafetyNotice", rowPrefix: "InspectionRecord-")
  }

  var settingsList: XCUIElement {
    form(header: "TandemAccountLink", rowPrefix: "DeveloperLink")
  }

  /// Locate the correct pane by its contents. A list can recycle its header
  /// as it scrolls, or create the first row only after the user scrolls.
  private func form(header: String, rowPrefix: String) -> XCUIElement {
    let lists = collectionViews
    guard lists.count > 1 else { return lists.firstMatch }
    let contents = NSPredicate(format: "identifier == %@ OR identifier BEGINSWITH %@", header, rowPrefix)
    return lists.containing(contents).firstMatch
  }

  func tabDestination(_ title: String) -> XCUIElement {
    let tab = tabBars.buttons[title].firstMatch
    let candidates = [
      tab,
      cells.containing(.staticText, identifier: title).firstMatch,
      buttons[title].firstMatch,
      popUpButtons[title].firstMatch
    ]
    if let match = candidates.first(where: { $0.exists }) { return match }

    // A slow launch can expose the tab after the first hierarchy query.
    // Wait for its name, then resolve the actual role in the new snapshot.
    let named = descendants(matching: .any).matching(identifier: title).firstMatch
    _ = named.waitForExistence(timeout: 5)
    return candidates.first(where: { $0.exists }) ?? tab
  }

  var syncNowAction: XCUIElement {
    let identified = buttons["SyncNowButton"].firstMatch
    if identified.exists { return identified }
    // The Duo's toolbar can expose the system's action with its title instead of the SwiftUI identifier.
    return buttons["Sync now"].firstMatch
  }
}

@MainActor
extension XCTestCase {
    func attachScreenshot(named name: String, from app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.visibleScreenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func revealEnd(of element: XCUIElement, in app: XCUIApplication, minimumVisibleHeight: CGFloat,
                   above pinnedAction: XCUIElement? = nil, scrolling list: XCUIElement? = nil) {
        if let pinnedAction { XCTAssertTrue(pinnedAction.waitForExistence(timeout: 5)) }
        // A paragraph can be taller than a compact screen at maximum text size.
        // Verify its final line is reachable rather than requiring the entire
        // paragraph to fit onscreen or treating native wrapping as clipping.
        for _ in 0..<20 {
            // The last line of a Form footer can end exactly at the tab bar.
            let content = app.visibleContentFrame(bottomMargin: 8)
            let top = content.minY
            let bottom = pinnedAction.map { min(content.maxY, $0.frame.setupContentMaxY) } ?? content.maxY
            if element.exists {
                let frame = element.frame
                let finalLineHeight = min(minimumVisibleHeight, frame.height)
                if frame.width > 0, frame.height > 0, frame.maxY <= bottom,
                    frame.maxY - finalLineHeight >= top,
                    frame.minX >= content.minX, frame.maxX <= content.maxX {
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
                // A footer can be absent from the tree until its own list scrolls.
                // A swipe at the window center moves the detail in split Settings.
                (list ?? app).swipeUp()
            }
        }
        attachText(app.debugDescription, named: "unreachable-final-line-hierarchy")
        attachScreenshot(named: "unreachable-final-line", from: app)
        XCTFail("Could not reveal the final line of \(element)")
    }
}
