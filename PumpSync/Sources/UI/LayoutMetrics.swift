import SwiftUI

/// Layout tokens for the compact, column and two-pane arrangements. Values are in points.
///
/// Breakpoints compare against the app's own content width and do not scale. Width caps scale with
/// Dynamic Type where they are applied, through `@ScaledMetric(relativeTo: .body)`.
enum LayoutMetrics {
  /// Below this width the app uses one full-width column.
  static let compactMax: CGFloat = 600
  /// From this width Settings shows a split view.
  static let splitMin: CGFloat = 760
  /// From this width, in a window at least as wide as it is tall, setup and Sync home use two panes.
  static let twoPaneMin: CGFloat = 860
  /// Maximum width of the single centred column.
  static let columnMax: CGFloat = 560
  /// Maximum width of each pane.
  static let paneMax: CGFloat = 440
  /// Minimum margin outside a pair of panes.
  static let outerMin: CGFloat = 32
  /// Settings list column widths in the split view.
  static let splitListMin: CGFloat = 320
  static let splitListIdeal: CGFloat = 360
  static let splitListMax: CGFloat = 380
  /// Content width cap inside the split view's detail column.
  static let detailMax: CGFloat = 520
  /// Height of the fade above the pinned setup action bar.
  static let actionBarFade: CGFloat = 24
  /// The gutter on each side of a compact column.
  static let gutter: CGFloat = 16

  /// The gap between panes: 32 pt below a 1000 pt window, 48 pt otherwise.
  static func paneGap(forWidth width: CGFloat) -> CGFloat { width < 1000 ? 32 : 48 }
}
