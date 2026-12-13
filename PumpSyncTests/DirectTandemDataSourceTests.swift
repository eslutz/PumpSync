import Foundation
import os
import XCTest
@testable import PumpSync

@MainActor
final class DirectTandemDataSourceTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_793_505_600) // 2026-11-01T04:00:00Z
    private let end = Date(timeIntervalSince1970: 1_793_523_600)   // 2026-11-01T09:00:00Z

    private func fixture(_ name: String) throws -> Data {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "json")
                                ?? bundle.url(forResource: name, withExtension: "json", subdirectory: "DirectImportFixtures"))
        return try Data(contentsOf: url)
    }

    private func dataSource(now: Date) -> DirectTandemDataSource {
        DirectTandemDataSource(configuration: {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [URLProtocolStub.self]
            return config
        }, now: { now })
    }

    private func request(region: String = "us") -> TandemSyncRequest {
        .init(tandem: .init(username: "synthetic-fixture", password: "synthetic-fixture", region: region),
              minDate: start, maxDate: end, timeZoneIdentifier: "America/New_York")
    }

    // Golden values for the normalizer, generated from synthetic input only.
    func testFallBackGoldenMatchesEveryNormalizedField() throws {
        let expected = try JSONCodec.decoder.decode([SampleDTO].self, from: fixture("tandem-expected-samples"))
        XCTAssertEqual(expected.count, 6)
        let actual = try TandemPumpReports.samples(fixture("tandem-pump-events"), pump: "fixture-pump",
                                                   zone: XCTUnwrap(TimeZone(identifier: "America/New_York")), window: start...end)
        XCTAssertEqual(actual, expected)
        let narrower = try TandemPumpReports.samples(fixture("tandem-pump-events"), pump: "fixture-pump",
                                                     zone: XCTUnwrap(TimeZone(identifier: "America/New_York")),
                                                     window: start.addingTimeInterval(3600)...end)
        XCTAssertEqual(narrower.first, actual.first, "Overlapping windows must return the full closed basal interval")
    }

    func testExplicitOffsetOnReportEventIsAppliedOnlyOnce() throws {
        let data = Data(#"""
        {"events":[
          {"eventCode":20,"sequenceNumber":1,"pumpDateTime":"2026-11-01T01:30:00.1234567-04:00","eventProperties":{"bolusId":9,"insulinDelivered":1}},
          {"eventCode":20,"sequenceNumber":2,"pumpDateTime":"2026-11-01T01:30:00-0500","eventProperties":{"bolusId":10,"insulinDelivered":1}}
        ]}
        """#.utf8)
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let samples = try TandemPumpReports.samples(data, pump: "fixture", zone: zone, window: start...end)
        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(samples.first?.startAt, JSONCodec.parseDate("2026-11-01T05:30:00.123Z"))
        XCTAssertEqual(samples.last?.startAt, JSONCodec.parseDate("2026-11-01T06:30:00Z"))
    }

    func testImpossibleReportDatesCannotBecomeAnEventOnADifferentDay() throws {
        func samples(at timestamp: String) throws -> [SampleDTO] {
            let data = Data(#"""
            {"events":[{"eventCode":20,"sequenceNumber":1,"pumpDateTime":"\#(timestamp)",
              "eventProperties":{"bolusId":9,"insulinDelivered":1}}]}
            """#.utf8)
            return try TandemPumpReports.samples(data, pump: "fixture", zone: .gmt,
                                                   window: Date.distantPast...Date.distantFuture)
        }
        for invalid in ["2026-02-29T08:10:00", "2026-09-31T08:10:00Z", "2026-02-30T08:10:00-05:00",
                        "2026-11-01T25:00:00", "2026-11-01T08:60:00Z", "2026-11-01T08:10:70Z"] {
            XCTAssertThrowsError(try samples(at: invalid), invalid)
        }
        XCTAssertEqual(try samples(at: "2024-02-29T08:10:00").first?.startAt, JSONCodec.parseDate("2024-02-29T08:10:00Z"))
        XCTAssertEqual(try samples(at: "2024-02-29 23:59:59-05:00").first?.startAt, JSONCodec.parseDate("2024-03-01T04:59:59Z"))
    }

    func testPendingBasalEndsOnlyWhenTheNextEventIsInsideTheWindow() throws {
        let data = Data(#"""
        {"events":[
          {"eventCode":3,"sequenceNumber":1,"pumpDateTime":"2026-11-01T08:30:00","eventProperties":{"commandedBasalRate":1}},
          {"eventCode":279,"sequenceNumber":2,"pumpDateTime":"2026-11-01T09:15:00","eventProperties":{"commandedRate":10}}
        ]}
        """#.utf8)
        let pending = try TandemPumpReports.samples(data, pump: "fixture", zone: .gmt, window: start...end)
        XCTAssertTrue(pending.isEmpty)
        let later = end.addingTimeInterval(900)
        let closed = try TandemPumpReports.samples(data, pump: "fixture", zone: .gmt, window: start...later)
        XCTAssertEqual(closed.count, 1)
        XCTAssertEqual(closed.first?.endAt, later)
        XCTAssertEqual(closed.first?.value, 0.75)
    }

    func testEarlierCompletionCannotClaimCarbsFromAFutureRequestWithAReusedID() throws {
        let data = Data(#"""
        {"events":[
          {"eventCode":64,"sequenceNumber":2,"pumpDateTime":"2026-11-01T08:40:00","eventProperties":{"bolusId":9,"carbAmount":42}},
          {"eventCode":20,"sequenceNumber":1,"pumpDateTime":"2026-11-01T08:15:00","eventProperties":{"bolusId":9,"insulinDelivered":1}}
        ]}
        """#.utf8)
        let samples = try TandemPumpReports.samples(data, pump: "fixture", zone: .gmt, window: start...end)
        XCTAssertEqual(samples.map(\.type), ["insulin.bolus"])
    }

    func testEquivalentTiedRequestsUseFirstSourceOrderAndLinkOnlyOnce() throws {
        let data = Data(#"""
        {"events":[
          {"eventCode":64,"sequenceNumber":2,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"bolusId":9,"carbAmount":12.0}},
          {"eventCode":64,"sequenceNumber":1,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"bolusId":9,"carbAmount":12}},
          {"eventCode":20,"sequenceNumber":3,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"bolusId":9,"insulinDelivered":1}},
          {"eventCode":21,"sequenceNumber":4,"pumpDateTime":"2026-11-01T08:20:00","eventProperties":{"bolusId":9,"insulinDelivered":1}}
        ]}
        """#.utf8)
        let samples = try TandemPumpReports.samples(data, pump: "fixture", zone: .gmt, window: start...end)
        let carbs = samples.filter { $0.type == "nutrition.carbohydrates" }
        XCTAssertEqual(carbs.map(\.value), [12])
        XCTAssertEqual(carbs.first?.externalId, "tandem-carb-9-64-0-1")
        XCTAssertEqual(samples.filter { $0.type == "insulin.bolus" }.count, 2)
    }

    func testConflictingCarbRequestsCannotChooseAnAmountBySourceOrder() throws {
        let request = #"{"eventCode":64,"sequenceNumber":1,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"bolusId":9,"carbAmount":12}}"#
        let delivery = #"{"eventCode":20,"sequenceNumber":4,"pumpDateTime":"2026-11-01T08:20:00","eventProperties":{"bolusId":9,"insulinDelivered":1}}"#
        let newer = #"{"eventCode":64,"sequenceNumber":3,"pumpDateTime":"2026-11-01T08:10:00","eventProperties":{"bolusId":9,"carbAmount":25}}"#
        func samples(_ rows: [String]) throws -> [SampleDTO] {
            let data = Data(#"{"events":[\#(rows.joined(separator: ","))]}"#.utf8)
            return try TandemPumpReports.samples(data, pump: "fixture", zone: .gmt, window: start...end)
        }
        for otherAmount in ["31", "0", "null"] {
            let other = #"{"eventCode":64,"sequenceNumber":2,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"bolusId":9,"carbAmount":\#(otherAmount)}}"#
            for rows in [[request, other, delivery], [delivery, other, request]] {
                XCTAssertThrowsError(try samples(rows)) { XCTAssertEqual($0 as? DirectTandemError, .invalidResponse) }
            }
            // Unlinked requests never create a sample. A later request for a reused ID can resolve a prior tie.
            XCTAssertTrue(try samples([request, other]).isEmpty)
            XCTAssertEqual(try samples([delivery, other, newer, request]).map(\.value), [25, 1])
        }
    }

    func testDamagedDeliveryCannotDisappearInsideAnOtherwiseReadableWindow() throws {
        let valid = #"{"eventCode":20,"sequenceNumber":10,"pumpDateTime":"2026-11-01T04:30:00","eventProperties":{"bolusId":1,"insulinDelivered":1}}"#
        let delivery = #"{"eventCode":21,"sequenceNumber":11,"pumpDateTime":"2026-11-01T08:15:00","eventProperties":{"bolusId":2,"insulinDelivered":2}}"#
        func samples(_ row: String, in window: ClosedRange<Date>) throws -> [SampleDTO] {
            let data = Data(#"{"events":[\#(row),\#(valid)]}"#.utf8)
            return try TandemPumpReports.samples(data, pump: "fixture", zone: .gmt, window: window)
        }
        for row in [
            delivery.replacingOccurrences(of: ":21,", with: #":"20","#),
            delivery.replacingOccurrences(of: ":11,", with: ":null,"),
            delivery.replacingOccurrences(of: #""bolusId":2"#, with: #""bolusId":"bad""#),
            delivery.replacingOccurrences(of: ":2}", with: ":-1}"),
            delivery.replacingOccurrences(of: ":2}", with: #":"bad"}"#),
            delivery.replacingOccurrences(of: ":2}", with: ":null}"),
            delivery.replacingOccurrences(of: #","insulinDelivered":2"#, with: "")
        ] {
            XCTAssertThrowsError(try samples(row, in: start...end), row) {
                XCTAssertEqual($0 as? DirectTandemError, .invalidResponse)
            }
            XCTAssertEqual(try samples(row, in: start...end.addingTimeInterval(-3600)).map(\.value), [1])
        }
        let unplaced = delivery.replacingOccurrences(of: "08:15", with: "99:15")
        XCTAssertThrowsError(try samples(unplaced, in: start...end))
        XCTAssertEqual(try samples(delivery, in: start...end).map(\.value), [1, 2])
        let zero = delivery.replacingOccurrences(of: ":2}", with: ":0}")
        XCTAssertEqual(try samples(zero, in: start...end).map(\.value), [1])
    }

    func testDamagedRequestCannotRelinkACompletionToOlderCarbohydrates() throws {
        let older = #"{"eventCode":64,"sequenceNumber":1,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"bolusId":9,"carbAmount":12}}"#
        let changed = #"{"eventCode":64,"sequenceNumber":2,"pumpDateTime":"2026-11-01T08:10:00","eventProperties":{"bolusId":9,"carbAmount":19}}"#
        let delivery = #"{"eventCode":20,"sequenceNumber":3,"pumpDateTime":"2026-11-01T08:20:00","eventProperties":{"bolusId":9,"insulinDelivered":1}}"#
        func amounts(_ rows: String...) throws -> [Decimal] {
            let data = Data(#"{"events":[\#(rows.joined(separator: ","))]}"#.utf8)
            return try TandemPumpReports.samples(data, pump: "fixture", zone: .gmt, window: start...end).map(\.value)
        }
        for row in [
            changed.replacingOccurrences(of: ":64,", with: #":"64","#),
            changed.replacingOccurrences(of: ":2,", with: ":null,"),
            changed.replacingOccurrences(of: ":19}", with: ":-1}"),
            changed.replacingOccurrences(of: ":19}", with: #":"bad"}"#),
            changed.replacingOccurrences(of: ":9,", with: #":"bad","#)
        ] {
            XCTAssertThrowsError(try amounts(delivery, row, older)) { XCTAssertEqual($0 as? DirectTandemError, .invalidResponse) }
            XCTAssertThrowsError(try amounts(row, delivery))
            XCTAssertTrue(try amounts(older, row).isEmpty)
            XCTAssertEqual(try amounts(row.replacingOccurrences(of: "08:10", with: "08:30"), delivery, older), [12, 1])
            XCTAssertEqual(try amounts(row.replacingOccurrences(of: "08:10", with: "07:50"), delivery, older), [12, 1])
        }
        let unplaced = changed.replacingOccurrences(of: "08:10", with: "99:10")
        XCTAssertThrowsError(try amounts(older, unplaced, delivery))
        XCTAssertEqual(try amounts(older, unplaced.replacingOccurrences(of: ":9,", with: ":8,"), delivery), [12, 1])
        XCTAssertEqual(try amounts(older, changed, delivery), [19, 1])
        XCTAssertEqual(try amounts(older, changed.replacingOccurrences(of: ":19}", with: ":null}"), delivery), [1])
    }

    func testAnUnreadableReportCannotAdvanceTheImportAsAnEmptySuccess() throws {
        let empty = Data(#"{"events":[]}"#.utf8)
        XCTAssertTrue(try TandemPumpReports.samples(empty, pump: "fixture", zone: .gmt, window: start...end).isEmpty)
        let garbage = Data(#"{"events":[{"sequenceNumber":"bad"},null,{}]}"#.utf8)
        XCTAssertThrowsError(try TandemPumpReports.samples(garbage, pump: "fixture", zone: .gmt, window: start...end))
        let badDate = Data(#"""
        {"events":[{"eventCode":20,"sequenceNumber":1,"pumpDateTime":"2026-11-01T08:10:00+00:00garbage",
          "eventProperties":{"bolusId":9,"insulinDelivered":1}}]}
        """#.utf8)
        XCTAssertThrowsError(try TandemPumpReports.samples(badDate, pump: "fixture", zone: .gmt, window: start...end))
    }

    func testConflictingPumpSequencesCannotArbitrarilyChooseOneDose() {
        let data = Data(#"""
        {"events":[
          {"eventCode":20,"sequenceNumber":1,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"bolusId":9,"insulinDelivered":1}},
          {"eventCode":20,"sequenceNumber":1,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"bolusId":9,"insulinDelivered":2}}
        ]}
        """#.utf8)
        XCTAssertThrowsError(try TandemPumpReports.samples(data, pump: "fixture", zone: .gmt, window: start...end))
    }

    func testUnknownBasalBoundaryCannotExtendAPreviousRate() throws {
        // A new rate was logged at 06:00. If it is unreadable, there is no
        // basis for treating the 05:00 rate as continuous through 08:00.
        for unreadable in [
            #""eventCode":3,"sequenceNumber":2,"eventProperties":{"commandedBasalRate":null}"#,
            #""eventCode":"3","sequenceNumber":2,"eventProperties":{"commandedBasalRate":0}"#,
            #""eventCode":"279","sequenceNumber":2,"eventProperties":{"commandedRate":0}"#,
            #""eventCode":279,"sequenceNumber":2,"eventProperties":{"commandedRate":"bad"}"#,
            #""eventCode":3,"sequenceNumber":2,"eventProperties":{"commandedBasalRate":-1}"#,
            #""eventCode":279,"sequenceNumber":2"#,
            #""eventCode":3,"sequenceGroup":"bad","sequenceNumber":2,"eventProperties":{"commandedBasalRate":0}"#,
            #""eventCode":3,"eventProperties":{"commandedBasalRate":0}"#
        ] {
            let report = Data(#"""
            {"events":[
                {"eventCode":3,"sequenceNumber":3,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"commandedBasalRate":0}},
                {"pumpDateTime":"2026-11-01T06:00:00",\#(unreadable)},
                {"eventCode":3,"sequenceNumber":1,"pumpDateTime":"2026-11-01T05:00:00","eventProperties":{"commandedBasalRate":1}}
            ]}
            """#.utf8)
            let earlier = start...end.addingTimeInterval(-7200)
            XCTAssertTrue(try TandemPumpReports.samples(report, pump: "fixture", zone: .gmt, window: earlier).isEmpty)
            for lowerBound in [start, end.addingTimeInterval(-7200)] {
                XCTAssertThrowsError(try TandemPumpReports.samples(report, pump: "fixture", zone: .gmt, window: lowerBound...end)) {
                    XCTAssertEqual($0 as? DirectTandemError, .invalidResponse)
                }
            }
        }
    }

    func testAnUnplaceableBasalChangeCannotBeBridgedByACompletedInterval() throws {
        let first = #"{"eventCode":3,"sequenceNumber":1,"pumpDateTime":"2026-11-01T05:00:00","eventProperties":{"commandedBasalRate":1}}"#
        let last = #"{"eventCode":3,"sequenceNumber":3,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"commandedBasalRate":0}}"#
        let bolus = #"{"eventCode":20,"sequenceNumber":4,"pumpDateTime":"2026-11-01T05:10:00","eventProperties":{"bolusId":1,"insulinDelivered":1}}"#
        for misplaced in [
            #"{"eventCode":3,"sequenceNumber":2,"pumpDateTime":"2026-11-31T06:00:00","eventProperties":{"commandedBasalRate":0}}"#,
            #"{"eventCode":279,"sequenceNumber":2,"eventProperties":{"commandedRate":0}}"#,
            #"{"eventCode":3,"sequenceNumber":1,"sequenceGroup":2,"eventProperties":{},"pumpDateTime":"2026-11-01T00:00:0099999999999"}"#,
            #"{"eventCode":3,"sequenceNumber":"unknown","eventProperties":{}}"#
        ] {
            let report = Data(#"{"events":[\#(first),\#(misplaced),\#(last),\#(bolus)]}"#.utf8)
            XCTAssertThrowsError(try TandemPumpReports.samples(report, pump: "fixture", zone: .gmt, window: start...end)) {
                XCTAssertEqual($0 as? DirectTandemError, .invalidResponse)
            }
            // With no closed interval inside this window, no rate is inferred.
            let earlier = start...end.addingTimeInterval(-7200)
            let safe = try TandemPumpReports.samples(report, pump: "fixture", zone: .gmt, window: earlier)
            XCTAssertEqual(safe.map(\.type), ["insulin.bolus"])
        }
    }

    func testConflictingRatesAtOneInstantCannotChooseAValueBySourceID() throws {
        let first = #"{"eventCode":3,"sequenceNumber":9,"pumpDateTime":"2026-11-01T05:00:00","eventProperties":{"commandedBasalRate":1}}"#
        let different = #"{"eventCode":3,"sequenceNumber":10,"pumpDateTime":"2026-11-01T05:00:00","eventProperties":{"commandedBasalRate":0}}"#
        let matching = #"{"eventCode":279,"sequenceNumber":10,"pumpDateTime":"2026-11-01T05:00:00","eventProperties":{"commandedRate":1000}}"#
        let last = #"{"eventCode":3,"sequenceNumber":11,"pumpDateTime":"2026-11-01T06:00:00","eventProperties":{"commandedBasalRate":0}}"#
        let another = #"{"eventCode":3,"sequenceNumber":12,"pumpDateTime":"2026-11-01T05:00:00","eventProperties":{"commandedBasalRate":1}}"#
        for rows in [[first, different, last], [last, different, first], [first, different, another, last]] {
            let report = Data(#"{"events":[\#(rows.joined(separator: ","))]}"#.utf8)
            XCTAssertThrowsError(try TandemPumpReports.samples(report, pump: "fixture", zone: .gmt, window: start...end)) {
                XCTAssertEqual($0 as? DirectTandemError, .invalidResponse)
            }
        }
        let aligned = Data(#"{"events":[\#(first),\#(matching),\#(last)]}"#.utf8)
        let result = try TandemPumpReports.samples(aligned, pump: "fixture", zone: .gmt, window: start...end)
        XCTAssertEqual(result.map(\.value), [1])
        XCTAssertEqual(result.first?.source.eventIds, ["3-0-9"])
    }

    func testAConflictAtTheEndDoesNotChangeThePrecedingKnownInterval() throws {
        let report = Data(#"""
        {"events":[
          {"eventCode":3,"sequenceNumber":1,"pumpDateTime":"2026-11-01T05:00:00","eventProperties":{"commandedBasalRate":1}},
          {"eventCode":3,"sequenceNumber":2,"pumpDateTime":"2026-11-01T06:00:00","eventProperties":{"commandedBasalRate":0}},
          {"eventCode":279,"sequenceNumber":3,"pumpDateTime":"2026-11-01T06:00:00","eventProperties":{"commandedRate":1000}},
          {"eventCode":3,"sequenceNumber":4,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"commandedBasalRate":0}}
        ]}
        """#.utf8)
        let firstWindow = start...end.addingTimeInterval(-7200)
        let result = try TandemPumpReports.samples(report, pump: "fixture", zone: .gmt, window: firstWindow)
        XCTAssertEqual(result.map(\.value), [1])
        XCTAssertEqual(result.first?.source.eventIds, ["3-0-1"])
        XCTAssertThrowsError(try TandemPumpReports.samples(report, pump: "fixture", zone: .gmt, window: start...end))
    }

    func testMalformedOrIrrelevantRowsDoNotDropOtherSamples() throws {
        let input = String(decoding: try fixture("tandem-pump-events"), as: UTF8.self)
        let malformed: [[String: Any]] = [
            ["eventCode": 65, "sequenceNumber": 1, "sequenceGroup": 2, "eventProperties": [:], "pumpDateTime": "2026-11-01T00:00:0099999999999"],
            ["eventCode": 279, "sequenceNumber": 1, "sequenceGroup": 2, "pumpDateTime": "2026-11-01T00:00:00"],
            ["sequenceNumber": 1],
            ["eventCode": 66, "sequenceNumber": "unknown", "eventProperties": [:]],
            ["eventCode": 999, "sequenceNumber": 30, "eventProperties": [:], "pumpDateTime": "2026-11-01T01:30:00"]
        ]
        // Insert the extra rows directly to preserve the fixture’s decimal precision.
        func report(adding rows: [[String: Any]]) throws -> Data {
            var body = input
            let extra = String(decoding: try JSONSerialization.data(withJSONObject: rows), as: UTF8.self)
            let opening = try XCTUnwrap(body.firstIndex(of: "["))
            body.insert(contentsOf: extra.dropFirst().dropLast() + ",", at: body.index(after: opening))
            return Data(body.utf8)
        }

        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // Unlike the irrelevant rows above, this change falls inside a
        // delivered interval. The earlier rate cannot be extended past it.
        let ambiguous: [String: Any] = ["eventCode": 279, "sequenceNumber": 20, "eventProperties": ["commandedRate": "unexpected"],
                                        "pumpDateTime": "2026-11-01T01:30:00"]
        let conflict = try report(adding: malformed + [ambiguous])
        XCTAssertThrowsError(try TandemPumpReports.samples(conflict, pump: "fixture-pump", zone: zone, window: start...end))
        let actual = try TandemPumpReports.samples(report(adding: malformed), pump: "fixture-pump", zone: zone, window: start...end)
        XCTAssertEqual(actual, try JSONCodec.decoder.decode([SampleDTO].self, from: fixture("tandem-expected-samples")))
        XCTAssertThrowsError(try TandemPumpReports.samples(Data(#"{"events":{}}"#.utf8), pump: "fixture-pump", zone: .gmt, window: start...end))
    }

    func testSubmillisecondOrderingAndWindowBoundsPrecedeLegacyTimestampTruncation() throws {
        let data = Data(#"""
        {"events":[
          {"eventCode":20,"sequenceNumber":2,"pumpDateTime":"2026-11-01T04:00:00.0001000","eventProperties":{"bolusId":9,"insulinDelivered":1}},
          {"eventCode":20,"sequenceNumber":1,"pumpDateTime":"2026-11-01T04:00:00.0005000","eventProperties":{"bolusId":8,"insulinDelivered":1}}
        ]}
        """#.utf8)
        let all = try TandemPumpReports.samples(data, pump: "fixture-pump", zone: .gmt, window: start...end)
        XCTAssertEqual(all.map(\.externalId), ["tandem-bolus-9-20-0-2", "tandem-bolus-8-20-0-1"])
        XCTAssertEqual(all.first?.startAt, all.last?.startAt)
        let filtered = try TandemPumpReports.samples(data, pump: "fixture-pump", zone: .gmt, window: start.addingTimeInterval(0.0003)...end)
        XCTAssertEqual(filtered, Array(all.suffix(1)))
    }

    func testNonexistentLocalTimeUsesStandardOffsetAndWithholdsTrailingBasal() throws {
        let json = Data(#"""
        {"events":[
          {"eventCode":3,"sequenceNumber":2,"pumpDateTime":"2026-03-08T02:30:00","eventProperties":{"commandedBasalRate":1.5}},
          {"eventCode":3,"sequenceNumber":3,"pumpDateTime":"2026-03-08T04:30:00","eventProperties":{"commandedBasalRate":3}}
        ]}
        """#.utf8)
        let samples = try TandemPumpReports.samples(json, pump: "fixture", zone: XCTUnwrap(TimeZone(identifier: "America/New_York")),
                                                    window: Date.distantPast...Date.distantFuture)
        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples.first?.startAt, JSONCodec.parseDate("2026-03-08T07:30:00Z"))
        XCTAssertEqual(samples.first?.value, 1.5)
    }

    func testAmbiguousPumpAssignmentsCannotDependOnArrayOrder() throws {
        let one = ["assignmentId": "first", "maxDateOfEvents": "2026-11-01T02:00:00Z"]
        let two = ["assignmentId": "second", "maxDateOfEvents": "2026-11-01T03:00:00+01:00"]
        let latest = ["assignmentId": "active", "lastUploadDate": "2026-11-01T04:00:00Z"]
        for candidates in [[one, two], [two, one], [["assignmentId": "first"], ["assignmentId": "second"]]] {
            XCTAssertThrowsError(try selectPump(candidates)) { error in
                XCTAssertEqual(error as? DirectTandemError, .ambiguousPump)
            }
            XCTAssertEqual(try selectPump(candidates + [latest]), "active")
            XCTAssertEqual(try selectPump([latest] + candidates), "active")
        }
        XCTAssertEqual(try selectPump([one, one]), "first")
        XCTAssertEqual(try selectPump([["assignmentId": "only"]]), "only")
    }

    func testLatestActivityWithNoAssignmentCannotSelectAnOlderPump() throws {
        let known = ["assignmentId": "known", "maxDateOfEvents": "2026-11-01T04:00:00Z"]
        let identifiable = ["assignmentId": "active", "lastUploadDate": "2026-11-01T06:00:00Z"]
        let missing = [
            ["lastUploadDate": "2026-11-01T05:00:00Z"],
            ["assignmentId": "", "maxDateOfEvents": "2026-11-01T04:00:00Z"],
            ["assignmentId": "  ", "maxDateOfEvents": "2026-11-01T05:00:00+01:00"]
        ]
        for unknown in missing {
            for pumps in [[known, unknown], [unknown, known]] {
                XCTAssertThrowsError(try selectPump(pumps)) { error in
                    XCTAssertEqual(error as? DirectTandemError, .ambiguousPump)
                }
                XCTAssertEqual(try selectPump(pumps + [identifiable]), "active")
                XCTAssertEqual(try selectPump([identifiable] + pumps), "active")
            }
        }
        XCTAssertEqual(try selectPump([[:], known]), "known")
        XCTAssertThrowsError(try selectPump([[:]])) { error in
            XCTAssertEqual(error as? DirectTandemError, .noPump)
        }
    }

    func testUnreadableActivityIsNotEvidenceForAnOlderAssignment() throws {
        let known = ["assignmentId": "known", "maxDateOfEvents": "2026-11-01T04:00:00Z"]
        let malformed = ["assignmentId": "other", "maxDateOfEvents": "2026-11-31T04:00:00Z"]
        let unidentified = ["lastUploadDate": "unreadable"]
        for uncertain in [malformed, unidentified] {
            for pumps in [[known, uncertain], [uncertain, known]] {
                XCTAssertThrowsError(try selectPump(pumps)) { error in
                    XCTAssertEqual(error as? DirectTandemError, .ambiguousPump)
                }
            }
        }
        // One identifiable pump needs no ordering. A valid upload timestamp
        // can still establish the order if the event timestamp is damaged.
        XCTAssertEqual(try selectPump([malformed]), "other")
        let repeated = ["assignmentId": "known", "lastUploadDate": "unreadable"]
        XCTAssertEqual(try selectPump([known, repeated]), "known")
        var fallback = malformed
        fallback["lastUploadDate"] = "2026-11-01T05:00:00Z"
        XCTAssertEqual(try selectPump([known, fallback]), "other")
        XCTAssertEqual(try selectPump([known, ["assignmentId": "unused", "lastUploadDate": "  "]]), "known")
    }

    func testUnidentifiedLatestActivityStopsBeforeAnyLogDownload() async {
        let pumps = Data(#"""
        {"pumps":[{"assignmentId":"fixture-pump","lastUploadDate":"2026-11-01T04:00:00Z"},
                  {"assignmentId":null,"maxDateOfEvents":"2026-11-01T05:00:00Z"}]}
        """#.utf8)
        let error = await identityExchange(expectedReport: "42", pumpList: pumps)
        XCTAssertEqual(error, .ambiguousPump)
    }

    private func selectPump(_ pumps: [[String: String]]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: ["pumps": pumps])
        return try TandemPumpReports.selectedPump(data, zone: .gmt)
    }

    func testBothRegionsDownloadOnlyFromTheirOwnTandemEndpoints() async throws {
        let logs = try fixture("tandem-pump-events")
        let expected = try JSONCodec.decoder.decode([SampleDTO].self, from: fixture("tandem-expected-samples"))
        for region in ["us", "eu"] {
            let suffix = region == "us" ? "tandemdiabetes.com" : "eu.tandemdiabetes.com"
            let callback = region == "us" ? "https://sso.tandemdiabetes.com/auth/callback" : "https://source.eu.tandemdiabetes.com/authorize/callback"
            let client = region == "us" ? "0oa4wnbvtladeyVZX4h7" : "1519e414-eeec-492e-8c5e-97bea4815a10"
            let identity = try JSONSerialization.data(withJSONObject: ["pumperId": "fixture-identity", "aud": client]).base64EncodedString()
            let loginCount = OSAllocatedUnfairLock(initialState: 0)
            let metadataCount = OSAllocatedUnfairLock(initialState: 0)
            URLProtocolStub.requestHandler = { request in
                let url = try XCTUnwrap(request.url)
                let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
                let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                let status: Int
                let body: Data
                var headers: [String: String] = [:]
                switch url.path {
                case "/accounts/api/login":
                    loginCount.withLock { $0 += 1 }
                    XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                    XCTAssertEqual(url.host, "tdcservices." + suffix)
                    XCTAssertEqual(request.httpMethod, "POST")
                    headers["Set-Cookie"] = "fixture_session=isolated; Path=/; Secure; HttpOnly"
                    status = 200
                    body = Data()
                case "/accounts/api/connect/authorize":
                    XCTAssertEqual(url.host, "tdcservices." + suffix)
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "fixture_session=isolated")
                    XCTAssertEqual(query["client_id"], client)
                    XCTAssertEqual(query["code_challenge_method"], "S256")
                    XCTAssertEqual(query["code_challenge"]?.count, 43)
                    XCTAssertEqual(query["redirect_uri"], callback)
                    status = 302
                    headers["Location"] = callback + "?code=synthetic"
                    body = Data()
                case "/accounts/api/connect/token":
                    XCTAssertEqual(url.host, "tdcservices." + suffix)
                    XCTAssertEqual(request.httpMethod, "POST")
                    status = 200
                    body = try JSONSerialization.data(withJSONObject: ["access_token": "fixture", "id_token": "fixture." + identity + ".fixture"])
                case "/api/reports/bff/pumper/fixture-identity":
                    XCTAssertEqual(url.host, "source." + suffix)
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
                    XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                    let count = metadataCount.withLock { count in count += 1; return count }
                    // Only a report 401 triggers one fresh login.
                    status = region == "eu" && count == 1 ? 401 : 200
                    body = Data(#"{"pumps":[{"assignmentId":199,"lastUploadDate":"2026-05-01T14:00:00"},{"assignmentId":"fixture-pump","maxDateOfEvents":"2026-11-01T04:00:00"}]}"#.utf8)
                case "/api/reports/bff/pump-logs/fixture-pump":
                    XCTAssertEqual(url.host, "source." + suffix)
                    XCTAssertEqual(query["pumperId"], "fixture-identity")
                    XCTAssertEqual(query["eventCodes"], "3,20,21,64,65,66,279")
                    XCTAssertEqual(query["startDate"], "2026-11-01T00:00:00Z")
                    XCTAssertEqual(query["endDate"], "2026-11-01T23:59:59Z")
                    status = 200
                    body = logs
                default:
                    XCTFail("Unexpected endpoint in direct import")
                    throw URLError(.unsupportedURL)
                }
                return (try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)), body)
            }
            defer { URLProtocolStub.requestHandler = nil }
            let response = try await dataSource(now: end).load(request(region: region))
            XCTAssertEqual(response.samples, expected)
            XCTAssertEqual(response.dataSourceMode, .tandemSource)
            XCTAssertEqual(response.effectiveMinDate, start)
            XCTAssertEqual(response.effectiveMaxDate, end)
            XCTAssertEqual(loginCount.withLock { $0 }, region == "us" ? 1 : 2)
        }
    }

    func testReportQueryUsesPumpCalendarDayAndFiltersByInstant() async throws {
        let cases = [
            ("Europe/Berlin", "2026-11-21T23", "2026-11-22", "00"),
            ("America/New_York", "2026-11-22T03", "2026-11-21", "22")
        ]
        for (zone, utcHour, pumpDay, pumpHour) in cases {
            let start = try XCTUnwrap(JSONCodec.parseDate(utcHour + ":15:00Z"))
            let end = try XCTUnwrap(JSONCodec.parseDate(utcHour + ":45:00Z"))
            let identity = Data(#"{"pumperId":"fixture-identity"}"#.utf8).base64EncodedString()
            URLProtocolStub.requestHandler = { request in
                let url = try XCTUnwrap(request.url)
                var status = 200
                var headers: [String: String] = [:]
                let body: Data
                switch url.path {
                case "/accounts/api/login":
                    body = Data()
                case "/accounts/api/connect/authorize":
                    status = 302
                    headers["Location"] = "https://sso.tandemdiabetes.com/auth/callback?code=synthetic"
                    body = Data()
                case "/accounts/api/connect/token":
                    body = Data(#"{"access_token":"fixture","id_token":"fixture.\#(identity).fixture"}"#.utf8)
                case "/api/reports/bff/pumper/fixture-identity":
                    body = Data(#"{"pumps":[{"assignmentId":"fixture-pump"}]}"#.utf8)
                case "/api/reports/bff/pump-logs/fixture-pump":
                    let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)).queryItems
                    XCTAssertEqual(query?.first(where: { $0.name == "startDate" })?.value, pumpDay + "T00:00:00Z", zone)
                    XCTAssertEqual(query?.first(where: { $0.name == "endDate" })?.value, pumpDay + "T23:59:59Z", zone)
                    body = Data(#"""
                    {"events":[
                      {"eventCode":20,"sequenceNumber":1,"pumpDateTime":"\#(pumpDay)T\#(pumpHour):10:00","eventProperties":{"bolusId":1,"insulinDelivered":1}},
                      {"eventCode":20,"sequenceNumber":2,"pumpDateTime":"\#(pumpDay)T\#(pumpHour):30:00","eventProperties":{"bolusId":2,"insulinDelivered":1}},
                      {"eventCode":20,"sequenceNumber":3,"pumpDateTime":"\#(pumpDay)T\#(pumpHour):50:00","eventProperties":{"bolusId":3,"insulinDelivered":1}}
                    ]}
                    """#.utf8)
                default:
                    XCTFail("Unexpected endpoint in direct import")
                    throw URLError(.unsupportedURL)
                }
                return (try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)), body)
            }
            defer { URLProtocolStub.requestHandler = nil }
            let response = try await dataSource(now: end).load(
                .init(tandem: request().tandem, minDate: start, maxDate: end, timeZoneIdentifier: zone)
            )
            XCTAssertEqual(response.samples.map(\.externalId), ["tandem-bolus-2-20-0-2"], zone)
            XCTAssertEqual(response.samples.first?.startAt, JSONCodec.parseDate(utcHour + ":30:00Z"), zone)
            XCTAssertEqual(response.effectiveMinDate, start)
            XCTAssertEqual(response.effectiveMaxDate, end)
        }
    }

    func testRejectsForeignAuthorizationRedirectWithoutFollowingIt() async {
        URLProtocolStub.requestHandler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "tdcservices.tandemdiabetes.com")
            let status = url.path.hasSuffix("/login") ? 200 : 302
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                                         headerFields: ["Location": "https://unexpected.invalid/auth/callback?code=fixture"]))
            return (response, Data())
        }
        defer { URLProtocolStub.requestHandler = nil }
        do {
            _ = try await dataSource(now: end).load(request())
            XCTFail("Accepted a foreign callback")
        } catch {
            XCTAssertEqual(error as? DirectTandemError, .invalidResponse)
        }
    }

    func testCallbackMustContainOneCodeAndNoError() async {
        for query in ["code=fixture&error=access_denied", "code=first&code=second", "code=%20",
                      "error=access_denied", "code=fixture#fragment"] {
            let error = await identityExchange(callback: query, expectsToken: false)
            XCTAssertEqual(error, .accessDenied, query)
        }
    }

    func testMalformedIdentityCannotSelectAReport() async {
        for payload in [#"{"pumperId":true}"#, #"{"pumperId":42.5}"#,
                        #"{"pumperId":"first","pumper_id":"other"}"#, #"{"pumperId":"   "}"#,
                        #"{"pumperId":"entry/other"}"#, #"{"pumperId":"%2F"}"#, #"{}"#] {
            let error = await identityExchange(payload: payload)
            XCTAssertEqual(error, .invalidResponse, payload)
        }
        let malformedBearer = await identityExchange(token: "invalid bearer")
        XCTAssertEqual(malformedBearer, .invalidResponse)
        let unsupportedType = await identityExchange(tokenType: "unsupported")
        XCTAssertEqual(unsupportedType, .invalidResponse)
    }

    func testContradictoryClientOrTimeClaimsStopBeforeTheFirstReport() async {
        for attributes in [
            #""aud":"another-client""#,
            #""aud":["0oa4wnbvtladeyVZX4h7","other"]"#,
            #""aud":null"#,
            #""azp":"another-client""#,
            #""exp":1793523600"#,
            #""exp":"invalid""#,
            #""nbf":1793523601"#,
            #""nbf":true"#
        ] {
            let error = await identityExchange(payload: #"{"pumperId":"42",\#(attributes)}"#)
            XCTAssertEqual(error, .invalidResponse)
        }
    }

    func testRegionalAudienceAndValidLifetimeAllowTheExpectedReport() async {
        for audience in [#""0oa4wnbvtladeyVZX4h7""#, #"["0oa4wnbvtladeyVZX4h7"]"#] {
            let payload = #"{"pumperId":42,"aud":\#(audience),"azp":"0oa4wnbvtladeyVZX4h7","exp":1793523601,"nbf":1793523600}"#
            let error = await identityExchange(payload: payload, tokenType: "bEaReR", expectedReport: "42")
            XCTAssertEqual(error, .noPump)
        }
    }

    func testIntegerAndStringIdentityAliasesStillReachOnlyTheSelectedReport() async {
        for payload in [#"{"pumper_id":42}"#, #"{"PumperId":"42"}"#] {
            let error = await identityExchange(payload: payload, tokenType: "bEaReR", expectedReport: "42")
            XCTAssertEqual(error, .noPump)
        }
    }

    /// Exercise the sign-in and pump response, optionally followed by synthetic logs.
    private func identityExchange(callback: String = "code=fixture", expectsToken: Bool = true,
                                  payload: String = #"{"pumperId":"42"}"#, token: String = "fixture",
                                  tokenType: String? = nil, expectedReport: String? = nil, testLogs: Bool = false,
                                  pumpList: Data? = nil, source: DirectTandemDataSource? = nil,
                                  reportResponse: @Sendable @escaping () -> (Int, [String: String]) = { (200, [:]) }) async -> DirectTandemError? {
        URLProtocolStub.requestHandler = { request in
            let url = try XCTUnwrap(request.url)
            var status = 200
            var headers: [String: String] = [:]
            var body = Data()
            switch url.path {
            case "/accounts/api/login":
                break
            case "/accounts/api/connect/authorize":
                status = 302
                headers["Location"] = "https://sso.tandemdiabetes.com/auth/callback?" + callback
            case "/accounts/api/connect/token":
                XCTAssertTrue(expectsToken, "Unexpected token exchange")
                let identity = Data(payload.utf8).base64EncodedString()
                var response = ["access_token": token, "id_token": "fixture.\(identity).fixture"]
                response["token_type"] = tokenType
                body = try JSONSerialization.data(withJSONObject: response)
            case "/api/reports/bff/pump-logs/fixture-pump" where testLogs:
                (status, headers) = reportResponse()
                body = Data(#"{"events":[]}"#.utf8)
            default:
                XCTAssertEqual(url.host, "source.tandemdiabetes.com")
                XCTAssertEqual(url.path, expectedReport.map { "/api/reports/bff/pumper/" + $0 })
                if let pumpList {
                    body = pumpList
                } else if testLogs {
                    body = Data(#"{"pumps":[{"assignmentId":"fixture-pump"}]}"#.utf8)
                } else {
                    (status, headers) = reportResponse()
                    body = Data(#"{"pumps":[]}"#.utf8)
                }
            }
            return (try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)), body)
        }
        defer { URLProtocolStub.requestHandler = nil }
        do {
            let response = try await (source ?? dataSource(now: end)).load(request())
            XCTAssertTrue(testLogs, "Expected to stop before downloading a report")
            XCTAssertTrue(response.samples.isEmpty)
            return nil
        } catch {
            return error as? DirectTandemError
        }
    }

    func testPendingOrPartialReportsAreNotAnEmptyPumpOrCompletedImport() async {
        let complete = await identityExchange(expectedReport: "42", testLogs: true)
        XCTAssertNil(complete)
        for testLogs in [false, true] {
            for status in [202, 206] {
                let error = await identityExchange(expectedReport: "42", testLogs: testLogs) {
                    (status, [:])
                }
                XCTAssertEqual(error, .invalidResponse, "HTTP \(status), testing event report \(testLogs)")
            }
        }
    }

    func testReportHonorsLongRetryAfterInsteadOfImmediatelyRetrying() async throws {
        for status in [429, 503] {
            let requests = OSAllocatedUnfairLock(initialState: 0)
            let client = dataSource(now: end)
            let error = await identityExchange(expectedReport: "42", source: client) {
                requests.withLock { $0 += 1 }
                return (status, ["Retry-After": "120"])
            }
            XCTAssertEqual(requests.withLock { $0 }, 1, "Unexpected retry for \(status)")
            guard case .rateLimited(let deadline?) = error else {
                XCTFail("Expected a retry deadline for \(status)")
                continue
            }
            XCTAssertEqual(deadline, end.addingTimeInterval(120))
            let next = await identityExchange(expectedReport: "42", source: client) {
                XCTFail("Starting another flow must not repeat the report during the waiting period")
                return (200, [:])
            }
            XCTAssertEqual(next, error)
        }
    }

    func testAbsoluteRetryDateUsesTheExchangeClock() async {
        let requests = OSAllocatedUnfairLock(initialState: 0)
        let error = await identityExchange(expectedReport: "42") {
            requests.withLock { $0 += 1 }
            // This is two minutes after the clock injected into the connection.
            return (503, ["Retry-After": "Sun, 01 Nov 2026 09:02:00 GMT"])
        }
        XCTAssertEqual(requests.withLock { $0 }, 1)
        XCTAssertEqual(error, .rateLimited(retryAfter: end.addingTimeInterval(120)))
    }

    func testShortReportRetryIsBoundedAndCanRecover() async {
        for status in [429, 503] {
            let requests = OSAllocatedUnfairLock(initialState: 0)
            let error = await identityExchange(expectedReport: "42") {
                let count = requests.withLock { count in count += 1; return count }
                return (count == 3 ? 200 : status, ["Retry-After": "0"])
            }
            XCTAssertEqual(requests.withLock { $0 }, 3)
            XCTAssertEqual(error, .noPump)
        }
    }

    func testReportStopsAfterTwoRetriesAndKeepsTheFinalWait() async {
        let requests = OSAllocatedUnfairLock(initialState: 0)
        let error = await identityExchange(expectedReport: "42") {
            requests.withLock { $0 += 1 }
            return (503, ["Retry-After": "0"])
        }
        XCTAssertEqual(requests.withLock { $0 }, 3)
        guard case .rateLimited(.some) = error else { return XCTFail("Missing final retry deadline") }
    }

    func testWaitAppliesAcrossValidationAndDownloadsOnlyForTheSameAccountAndRegion() async {
        let clock = OSAllocatedUnfairLock(initialState: end)
        let requests = OSAllocatedUnfairLock(initialState: 0)
        let client = DirectTandemDataSource(configuration: {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [URLProtocolStub.self]
            return config
        }, now: { clock.withLock { $0 } })
        URLProtocolStub.requestHandler = { request in
            let first = requests.withLock { count in count += 1; return count == 1 }
            let headers = first ? ["Retry-After": "120"] : [:]
            return (try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: first ? 429 : 401,
                                                 httpVersion: nil, headerFields: headers)), Data())
        }
        defer { URLProtocolStub.requestHandler = nil }
        let deadline = end.addingTimeInterval(120)
        let wait = DirectTandemError.rateLimited(retryAfter: deadline)
        do {
            try await client.validate(request().tandem)
            XCTFail("Validation must return the service deadline")
        } catch { XCTAssertEqual(error as? DirectTandemError, wait) }

        func expect(_ errorType: DirectTandemError, for input: TandemSyncRequest) async {
            do {
                _ = try await client.load(input)
                XCTFail("Unexpected successful load")
            } catch { XCTAssertEqual(error as? DirectTandemError, errorType) }
        }
        await expect(wait, for: request())
        XCTAssertEqual(requests.withLock { $0 }, 1, "A new download must not retry a sign-in during the wait")
        await expect(.credentialsRejected, for: request(region: "eu"))
        let other = TandemCredentials(username: "other-fixture", password: "fixture", region: "us")
        await expect(.credentialsRejected, for: .init(tandem: other, minDate: nil, maxDate: nil, timeZoneIdentifier: "UTC"))
        clock.withLock { $0 = deadline.addingTimeInterval(-1) }
        await expect(wait, for: request())
        XCTAssertEqual(requests.withLock { $0 }, 3)
        clock.withLock { $0 = deadline }
        await expect(.credentialsRejected, for: request())
        XCTAssertEqual(requests.withLock { $0 }, 4)
    }

    func testRateLimitPreservesHTTPDateOnLoginFailure() async throws {
        for status in [429, 503] {
            URLProtocolStub.requestHandler = { request in
                (try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: status, httpVersion: nil,
                    headerFields: ["Retry-After": "Wed, 21 Oct 2037 07:28:00 GMT"])), Data())
            }
            defer { URLProtocolStub.requestHandler = nil }
            do {
                _ = try await dataSource(now: end).load(request())
                XCTFail("Expected a retry deadline")
            } catch let error as DirectTandemError {
                XCTAssertEqual(error, .rateLimited(retryAfter: ISO8601DateFormatter().date(from: "2037-10-21T07:28:00Z")))
            }
        }
    }

    func testLoginFailureCategoriesContainOnlySafeInformation() async {
        for (status, expected): (Int, DirectTandemError) in [(401, .credentialsRejected), (429, .rateLimited(retryAfter: nil)), (503, .serviceUnavailable)] {
            URLProtocolStub.requestHandler = { request in
                let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: status, httpVersion: nil, headerFields: nil))
                return (response, Data("synthetic-sensitive-body".utf8))
            }
            defer { URLProtocolStub.requestHandler = nil }
            do {
                try await dataSource(now: end).validate(request().tandem)
                XCTFail("Validation must require a successful data read")
            } catch {
                XCTAssertEqual(error as? DirectTandemError, expected)
                XCTAssertFalse(error.localizedDescription.contains("synthetic"))
            }
        }
    }

    func testRegionDetectionTriesTheDeviceRegionFirst() {
        XCTAssertEqual(TandemRegion.detectionOrder(deviceRegion: "NO"), [.eu, .us])
        XCTAssertEqual(TandemRegion.detectionOrder(deviceRegion: "gb"), [.eu, .us])
        XCTAssertEqual(TandemRegion.detectionOrder(deviceRegion: "US"), [.us, .eu])
        XCTAssertEqual(TandemRegion.detectionOrder(deviceRegion: "CA"), [.us, .eu])
        XCTAssertEqual(TandemRegion.detectionOrder(deviceRegion: nil), [.us, .eu])
    }

    func testConnectSavesTheRegionThatAcceptsTheSignIn() async throws {
        let source = RegionTestSource(accepting: "eu", failure: .credentialsRejected)
        let found = try await source.connect(request().tandem, regions: [.us, .eu])
        XCTAssertEqual(found.region, "eu")
        XCTAssertEqual(found.username, request().tandem.username)
        XCTAssertEqual(source.calls.withLock { $0 }, ["us", "eu"])
    }

    func testConnectStopsWhenTandemFailsForAnotherReason() async {
        for failure: DirectTandemError in [.unavailable, .serviceUnavailable, .rateLimited(retryAfter: nil), .accessDenied, .noPump, .ambiguousPump] {
            let source = RegionTestSource(accepting: "eu", failure: failure)
            do {
                _ = try await source.connect(request().tandem, regions: [.us, .eu])
                XCTFail("Only a rejected sign-in may move on to another region")
            } catch {
                XCTAssertEqual(error as? DirectTandemError, failure)
            }
            XCTAssertEqual(source.calls.withLock { $0 }, ["us"])
        }
    }

    func testConnectRejectsWhenNoRegionAcceptsTheSignIn() async {
        let source = RegionTestSource(accepting: nil, failure: .credentialsRejected)
        do {
            _ = try await source.connect(request().tandem, regions: [.eu, .us])
            XCTFail("Expected a rejected sign-in")
        } catch {
            XCTAssertEqual(error as? DirectTandemError, .credentialsRejected)
        }
        XCTAssertEqual(source.calls.withLock { $0 }, ["eu", "us"])
    }
}

private struct RegionTestSource: TandemDataSource {
    let accepting: String?
    let failure: DirectTandemError
    let calls = OSAllocatedUnfairLock<[String]>(initialState: [])

    func load(_ request: TandemSyncRequest) async throws -> TandemSyncResponse {
        calls.withLock { $0.append(request.tandem.region) }
        guard request.tandem.region == accepting else { throw failure }
        return .init(samples: [], effectiveMinDate: Date(), effectiveMaxDate: Date(), dataSourceMode: .tandemSource)
    }
}
