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
