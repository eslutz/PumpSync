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
  func tabDestination(_ title: String) -> XCUIElement {
    let tabBarButton = tabBars.buttons[title].firstMatch
    if tabBarButton.exists { return tabBarButton }
    let cell = cells.containing(.staticText, identifier: title).firstMatch
    if cell.exists { return cell }
    let button = buttons[title].firstMatch
    if button.exists { return button }
    return popUpButtons[title].firstMatch
  }

  var syncNowAction: XCUIElement {
    let identified = buttons["SyncNowButton"].firstMatch
    if identified.exists { return identified }
    // The Duo's toolbar can expose the system's action with its title instead of the SwiftUI identifier.
    return buttons["Sync now"].firstMatch
  }
}
