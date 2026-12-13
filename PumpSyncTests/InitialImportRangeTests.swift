import XCTest
@testable import PumpSync

final class InitialImportRangeTests: XCTestCase {
  func testMinimumDateUsesSelectedRangeForInitialSync() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = ISO8601DateFormatter().date(from: "2026-06-22T12:34:56Z")!

    XCTAssertEqual(InitialImportRange.startFromNow.minimumDate(relativeTo: now, calendar: calendar), now)
    XCTAssertEqual(InitialImportRange.pastTwoDays.minimumDate(relativeTo: now, calendar: calendar), ISO8601DateFormatter().date(from: "2026-06-20T00:00:00Z"))
    XCTAssertEqual(InitialImportRange.pastWeek.minimumDate(relativeTo: now, calendar: calendar), ISO8601DateFormatter().date(from: "2026-06-15T00:00:00Z"))
    XCTAssertEqual(InitialImportRange.pastTwoWeeks.minimumDate(relativeTo: now, calendar: calendar), ISO8601DateFormatter().date(from: "2026-06-08T12:34:56Z"))
  }

  func testMaximumInitialRangeHonorsCalendarAndElapsedTimeLimitsAcrossClockChanges() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
    // In spring the local day boundary can be later than the elapsed-time limit.
    let spring = try XCTUnwrap(JSONCodec.parseDate("2026-03-09T04:30:00Z"))
    let fall = try XCTUnwrap(JSONCodec.parseDate("2026-11-02T05:30:00Z"))
    XCTAssertEqual(InitialImportRange.pastTwoWeeks.minimumDate(relativeTo: spring, calendar: calendar),
                   JSONCodec.parseDate("2026-02-23T05:00:00Z"))
    XCTAssertEqual(InitialImportRange.pastTwoWeeks.minimumDate(relativeTo: fall, calendar: calendar),
                   JSONCodec.parseDate("2026-10-19T05:30:00Z"))
  }

  func testDefaultInitialImportRangeStartsFromNow() {
    XCTAssertEqual(InitialImportRange.default, .startFromNow)
  }

  func testOnlyTheEndpointsCarryDetail() {
    XCTAssertEqual(InitialImportRange.startFromNow.detail, "Records ending now or later")
    XCTAssertNil(InitialImportRange.pastTwoDays.detail)
    XCTAssertNil(InitialImportRange.pastWeek.detail)
    XCTAssertEqual(InitialImportRange.pastTwoWeeks.detail, "The most Tandem history PumpSync imports")
  }
}
