import SwiftUI

/// Layout tokens for the compact, column and two-pane arrangements. Values are in points.
///
/// Breakpoints compare against the app's own content width and do not scale. Width caps scale with
/// Dynamic Type where they are applied, through `@ScaledMetric(relativeTo: .body)`.
enum LayoutMetrics {
  /// Below this width the app uses one full-width column.
  static let compactMax: CGFloat = 600
  /// From this width Settings shows a split view, below accessibility text sizes.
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
  /// The gutter on each side of a compact column.
  static let gutter: CGFloat = 16

  /// The gap between panes: 32 pt below a 1000 pt window, 48 pt otherwise.
  static func paneGap(forWidth width: CGFloat) -> CGFloat { width < 1000 ? 32 : 48 }
}

/// Local space on either side of an active vertical fold. SwiftUI mirrors the region for right-to-left
/// layouts. A scroll view or action bar already supplies a gutter, so only add the balance of each margin.
struct VerticalDivision: Equatable, Sendable {
  let leadingWidth: CGFloat
  let trailingWidth: CGFloat

  init?(size: CGSize, frame: CGRect, margins: EdgeInsets, gutter: CGFloat = LayoutMetrics.gutter) {
    guard frame.width > 0, frame.height > frame.width, frame.minY <= 0, frame.maxY >= size.height else { return nil }
    leadingWidth = frame.minX - max(0, margins.leading - gutter)
    trailingWidth = size.width - frame.maxX - max(0, margins.trailing - gutter)
    guard leadingWidth > 0, trailingWidth > 0 else { return nil }
  }
}

extension GeometryProxy {
  func verticalDivision(gutter: CGFloat = LayoutMetrics.gutter) -> VerticalDivision? {
    if #available(iOS 27.1, *) {
      for region in reservedRegions(kind: .division) {
        if let division = VerticalDivision(size: size, frame: region.frame, margins: region.margins, gutter: gutter) {
          return division
        }
      }
    }
    return nil
  }
}

/// The arrangement for the app's current content size, worked out once in `AppView` and read from the environment.
///
/// The choice comes from the width and height left for the app's content, after the iPhone Duo system rail and the
/// iPad sidebar take their space, never from the device model or size class alone.
struct AdaptiveLayout: Equatable {
  enum Arrangement: Equatable { case compact, column, twoPane }

  /// One full-width column, as on iPhone. Used until the first measurement arrives.
  static let compact = AdaptiveLayout(arrangement: .compact, showsSettingsSplit: false, width: 390, height: 0,
                                      columnWidth: 390, paneWidth: 390, paneGap: 32)

  let arrangement: Arrangement
  /// Settings shows its list and the selected page side by side. At accessibility text sizes Settings keeps the
  /// stack, as two panes fall back to one column, because the fixed list column would break row titles mid-word.
  let showsSettingsSplit: Bool
  /// The app's content width, W.
  let width: CGFloat
  let height: CGFloat
  /// The width of the single column: the full width in Compact, centred and capped in Column and Two-pane.
  let columnWidth: CGFloat
  /// The width of each pane in Two-pane.
  let paneWidth: CGFloat
  /// The gap between panes in Two-pane.
  let paneGap: CGFloat

  /// The horizontal margin that centres the single column, or nil to keep the system margin in Compact.
  var columnMargin: CGFloat? {
    arrangement == .compact ? nil : max(0, (width - columnWidth) / 2)
  }

  /// Preserve the outer edges and widen the gap only where a pane would cross the fold or its margins.
  func panes(avoiding division: VerticalDivision?) -> (leading: CGFloat, gap: CGFloat, trailing: CGFloat) {
    let original = (paneWidth, paneGap, paneWidth)
    guard let division else { return original }
    let outer = (width - 2 * paneWidth - paneGap) / 2
    let leading = min(paneWidth, division.leadingWidth - outer)
    let trailing = min(paneWidth, division.trailingWidth - outer)
    guard min(leading, trailing) > 2 * LayoutMetrics.gutter else { return original }
    return (leading, paneGap + (paneWidth - leading) + (paneWidth - trailing), trailing)
  }

  /// Works out the arrangement.
  /// - Parameters:
  ///   - width: The app's content width, W.
  ///   - height: The app's content height, H.
  ///   - isAccessibilitySize: Text is at an accessibility size (AX1 and up). Two panes then fall back to one column,
  ///     and Settings to its stack.
  ///   - columnMax: The column width cap, scaled for Dynamic Type.
  ///   - paneMax: The pane width cap, scaled for Dynamic Type.
  static func make(width: CGFloat, height: CGFloat, isAccessibilitySize: Bool = false,
                   columnMax: CGFloat = LayoutMetrics.columnMax,
                   paneMax: CGFloat = LayoutMetrics.paneMax) -> AdaptiveLayout {
    let gap = LayoutMetrics.paneGap(forWidth: width)
    let arrangement: Arrangement
    if width < LayoutMetrics.compactMax {
      arrangement = .compact
    } else if width >= LayoutMetrics.twoPaneMin && width >= height && !isAccessibilitySize {
      arrangement = .twoPane
    } else {
      arrangement = .column
    }
    let columnWidth = arrangement == .compact ? width : min(columnMax, max(0, width - 2 * LayoutMetrics.gutter))
    let paneWidth = min(paneMax, max(0, (width - 2 * LayoutMetrics.outerMin - gap) / 2))
    return AdaptiveLayout(arrangement: arrangement, showsSettingsSplit: width >= LayoutMetrics.splitMin && !isAccessibilitySize,
                          width: width, height: height, columnWidth: columnWidth, paneWidth: paneWidth, paneGap: gap)
  }
}

private struct AdaptiveLayoutKey: EnvironmentKey {
  static let defaultValue = AdaptiveLayout.compact
}

extension EnvironmentValues {
  var adaptiveLayout: AdaptiveLayout {
    get { self[AdaptiveLayoutKey.self] }
    set { self[AdaptiveLayoutKey.self] = newValue }
  }
}
