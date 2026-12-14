import XCTest
@testable import PumpSync

final class AdaptiveLayoutTests: XCTestCase {
  func testDrawnSizesChooseTheirLayouts() {
    let cases: [(String, CGFloat, CGFloat, AdaptiveLayout.Arrangement, Bool)] = [
      ("iPhone", 390, 844, .compact, false),
      ("Duo closed after the rail", 364, 678, .compact, false),
      ("iPad Slide Over", 320, 1000, .compact, false),
      ("iPad narrow Split View", 375, 1000, .compact, false),
      ("iPad half Split View in landscape", 590, 820, .compact, false),
      ("Duo open portrait", 669, 951, .column, false),
      ("iPad 11-inch portrait", 820, 1180, .column, true),
      ("iPad 13-inch portrait", 1032, 1376, .column, true),
      ("Duo open landscape after the rail", 880, 669, .twoPane, true),
      ("iPad 11-inch landscape", 1180, 820, .twoPane, true),
      ("iPad 13-inch landscape", 1376, 1032, .twoPane, true)
    ]
    for (name, width, height, arrangement, split) in cases {
      let layout = AdaptiveLayout.make(width: width, height: height)
      XCTAssertEqual(layout.height, height, name)
      XCTAssertEqual(layout.arrangement, arrangement, name)
      XCTAssertEqual(layout.showsSettingsSplit, split, name)
    }
  }

  func testBreakpointsAreInclusiveAtTheirMinimum() {
    XCTAssertEqual(AdaptiveLayout.make(width: 599, height: 900).arrangement, .compact)
    XCTAssertEqual(AdaptiveLayout.make(width: 600, height: 900).arrangement, .column)
    XCTAssertFalse(AdaptiveLayout.make(width: 759, height: 900).showsSettingsSplit)
    XCTAssertTrue(AdaptiveLayout.make(width: 760, height: 900).showsSettingsSplit)
    XCTAssertEqual(AdaptiveLayout.make(width: 859, height: 600).arrangement, .column)
    XCTAssertEqual(AdaptiveLayout.make(width: 860, height: 600).arrangement, .twoPane)
  }

  func testTwoPanesNeedALandscapeShape() {
    XCTAssertEqual(AdaptiveLayout.make(width: 900, height: 900).arrangement, .twoPane)
    XCTAssertEqual(AdaptiveLayout.make(width: 900, height: 901).arrangement, .column)
  }

  func testAccessibilityTextFallsBackFromTwoPanesToOneColumn() {
    let layout = AdaptiveLayout.make(width: 1180, height: 820, isAccessibilitySize: true)
    XCTAssertEqual(layout.arrangement, .column)
    XCTAssertFalse(layout.showsSettingsSplit, "The fixed Settings list column would break row titles mid-word")
    XCTAssertFalse(AdaptiveLayout.make(width: 1032, height: 1376, isAccessibilitySize: true).showsSettingsSplit)
    XCTAssertTrue(AdaptiveLayout.make(width: 1032, height: 1376).showsSettingsSplit)
  }

  func testPaneGeometryMatchesTheDrawnBoards() {
    let duo = AdaptiveLayout.make(width: 880, height: 669)
    XCTAssertEqual(duo.paneGap, 32)
    XCTAssertEqual(duo.paneWidth, 392)
    let iPad = AdaptiveLayout.make(width: 1180, height: 820)
    XCTAssertEqual(iPad.paneGap, 48)
    XCTAssertEqual(iPad.paneWidth, 440)
  }

  func testPaneEdgesAvoidAnOffCenterDivisionWithoutMovingTheOuterEdges() throws {
    let layout = AdaptiveLayout.make(width: 867, height: 611)
    let size = CGSize(width: layout.width, height: 611)
    let flat = layout.panes(avoiding: nil)
    XCTAssertEqual(flat.leading, 385.5)
    XCTAssertEqual(flat.gap, 32)
    XCTAssertEqual(flat.trailing, 385.5)
    for mirrored in [false, true] {
      let x: CGFloat = mirrored ? 371.5 : 455.5
      let frame = CGRect(x: x, y: -24, width: 40, height: 669)
      let division = try XCTUnwrap(VerticalDivision(size: size, frame: frame,
        margins: .init(top: 0, leading: 20, bottom: 0, trailing: 20)))
      let panes = layout.panes(avoiding: division)
      XCTAssertEqual(panes.leading, mirrored ? 335.5 : 385.5)
      XCTAssertEqual(panes.trailing, mirrored ? 385.5 : 335.5)
      XCTAssertEqual(panes.gap, 82)
      let outer = (layout.width - panes.leading - panes.gap - panes.trailing) / 2
      XCTAssertEqual(outer, 32)
      XCTAssertLessThanOrEqual(outer + panes.leading - LayoutMetrics.gutter, frame.minX - 20)
      XCTAssertGreaterThanOrEqual(layout.width - outer - panes.trailing + LayoutMetrics.gutter, frame.maxX + 20)
    }
  }

  func testActionBarAllowsForEachFoldMarginAndItsOwnGutter() throws {
    let size = CGSize(width: 867, height: 76)
    let frame = CGRect(x: 455.5, y: -540, width: 40, height: 669)
    let division = try XCTUnwrap(VerticalDivision(size: size, frame: frame,
      margins: .init(top: 0, leading: 10, bottom: 0, trailing: 20)))
    XCTAssertEqual(division.leadingWidth, frame.minX)
    XCTAssertEqual(size.width - division.trailingWidth + LayoutMetrics.gutter, frame.maxX + 20)
    let unpadded = try XCTUnwrap(VerticalDivision(size: size, frame: frame,
      margins: .init(top: 0, leading: 10, bottom: 0, trailing: 20), gutter: 0))
    XCTAssertEqual(unpadded.leadingWidth, frame.minX - 10)
    XCTAssertEqual(size.width - unpadded.trailingWidth, frame.maxX + 20)
  }

  func testInactiveHorizontalAndOutOfBoundsRegionsLeaveTheLayoutAlone() {
    let size = CGSize(width: 867, height: 600)
    for frame in [CGRect(x: 455, y: 0, width: 0, height: 669),
                  CGRect(x: 0, y: 310, width: 951, height: 40),
                  CGRect(x: -50, y: 0, width: 40, height: 669),
                  CGRect(x: 900, y: 0, width: 40, height: 669),
                  CGRect(x: 455, y: 50, width: 40, height: 500)] {
      XCTAssertNil(VerticalDivision(size: size, frame: frame, margins: .init()))
    }
  }

  func testColumnIsCentredAndCapped() {
    let portrait = AdaptiveLayout.make(width: 820, height: 1180)
    XCTAssertEqual(portrait.columnWidth, 560)
    XCTAssertEqual(portrait.columnMargin, 130)
    XCTAssertNil(AdaptiveLayout.make(width: 390, height: 844).columnMargin)
  }

  func testScaledColumnCapNeverExceedsTheWidthLessGutters() {
    let layout = AdaptiveLayout.make(width: 669, height: 951, columnMax: 900)
    XCTAssertEqual(layout.columnWidth, 669 - 32)
  }
}
