import XCTest
@testable import PumpSync

final class ImportPlanTests: XCTestCase {
    private let context = ImportSessionSnapshot(accountId: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, credentialRevision: 2, dataSourceMode: .tandemSource)
    func testCapturedConcentrationConvertsInsulinExactlyOnceAndLeavesCarbohydratesUnchanged() throws {
        for (concentration, expected): (InsulinConcentration, Decimal) in [(.u100, 1.25), (.u200, 2.5), (.u500, 6.25)] {
            let plan = try ImportPlanner.makePlan(response: response([sample(value: 1.25), sample(id: "carbs", type: "nutrition.carbohydrates", unit: "g", value: 12)]), context: context, concentration: concentration)
            XCTAssertEqual(plan.samples.first { $0.original.externalId == "one" }?.convertedValue, expected)
            XCTAssertEqual(plan.samples.first { $0.original.externalId == "carbs" }?.convertedValue, 12)
        }
    }
    func testZeroValuesAndBasalIntervalsRetainSourceMetadataAndExactConvertedValue() throws {
        let basal = SampleDTO(externalId: "basal", type: "insulin.basal", value: 0.25, unit: "IU", startAt: Date(timeIntervalSince1970: 100), endAt: Date(timeIntervalSince1970: 200), metadata: ["Delivery": "scheduled"], source: SourceDTO(deviceId: "pump", eventIds: ["one", "two"]))
        let plan = try ImportPlanner.makePlan(response: response([basal, sample(value: 0)]), context: context, concentration: .u200)
        XCTAssertEqual(plan.samples.first { $0.original.externalId == "basal" }?.convertedValue, 0.5)
        XCTAssertEqual(plan.samples.first { $0.original.externalId == "basal" }?.original, basal)
        XCTAssertEqual(plan.samples.first { $0.original.externalId == "one" }?.convertedValue, 0)
    }

    func testInvalidRecordRejectsEntirePlan() {
        for invalid in [sample(value: -1), sample(value: Decimal.nan), sample(type: "unknown"), sample(unit: "mg"), sample(end: Date(timeIntervalSince1970: 0))] {
            XCTAssertThrowsError(try ImportPlanner.makePlan(response: response([sample(), invalid]), context: context, concentration: .u100))
        }
    }
    func testPlannerRequiresCompletedRecordsWithinTheEffectiveWindow() throws {
        for outside in [sample(end: Date(timeIntervalSince1970: 201)),
                        sample(type: "insulin.basal", end: Date(timeIntervalSince1970: 201))] {
            XCTAssertThrowsError(try ImportPlanner.makePlan(response: response([outside]), context: context, concentration: .u100))
        }
        let crossing = sample(type: "insulin.basal", end: Date(timeIntervalSince1970: 180))
        let minDate = Date(timeIntervalSince1970: 120)
        let window = TandemSyncResponse(samples: [crossing], effectiveMinDate: minDate,
                                        effectiveMaxDate: Date(timeIntervalSince1970: 200), dataSourceMode: .tandemSource)
        let plan = try ImportPlanner.makePlan(response: window, context: context, concentration: .u100)
        XCTAssertEqual(plan.samples.map(\.original), [crossing])
        let earlier = TandemSyncResponse(samples: [sample()], effectiveMinDate: minDate,
                                         effectiveMaxDate: window.effectiveMaxDate, dataSourceMode: .tandemSource)
        XCTAssertThrowsError(try ImportPlanner.makePlan(response: earlier, context: context, concentration: .u100))
    }

    func testConflictingDuplicateIdentityRejectsPlanButIdenticalDuplicatesCollapse() throws {
        XCTAssertThrowsError(try ImportPlanner.makePlan(response: response([sample(), sample(value: 2)]), context: context, concentration: .u100))
        let deduplicated = try ImportPlanner.makePlan(response: response([sample(), sample()]), context: context, concentration: .u100)
        XCTAssertEqual(deduplicated.samples.count, 1)
        XCTAssertEqual(deduplicated.downloadedRecordCount, 2)
        XCTAssertEqual(deduplicated.selectingSamples([]).downloadedRecordCount, 2)
    }

    func testPlanUsesTheSameIdentityAsTheImportLedger() {
        for collision in [sample(type: "nutrition.carbohydrates", unit: "g"), sample(device: "other")] {
            XCTAssertThrowsError(try ImportPlanner.makePlan(response: response([sample(), collision]),
                                                            context: context, concentration: .u100)) { error in
                guard case HealthImportError.conflictingDuplicate = error else { return XCTFail("Unexpected error") }
            }
        }
    }

    func testTandemRecordsMustHaveUsableProvenance() {
        for invalid in [sample(id: " \n"), sample(device: "  "), sample(events: []), sample(events: ["one", "\t"])] {
            XCTAssertThrowsError(try ImportPlanner.makePlan(response: response([invalid]), context: context, concentration: .u100))
        }
    }

    func testSelectionPreservesPlanOrderAndRejectsMismatchedContents() throws {
        let first = sample(id: "a")
        let second = sample(id: "b")
        let third = sample(id: "c")
        let plan = try ImportPlanner.makePlan(response: response([third, second, first]),
                                              context: context, concentration: .u200)
        let filtered = plan.selectingSamples([third, sample(id: "b", value: 2), first, first])
        XCTAssertEqual(filtered.samples.map(\.original), [first, third])
        XCTAssertEqual(filtered.samples.map(\.convertedValue), [2, 2])
        XCTAssertEqual(filtered.downloadedRecordCount, 3)
    }

    func testSyntheticPlanRemainsDisplayableButCannotAuthorizeHealth() throws {
        let synthetic = ImportSessionSnapshot(accountId: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, credentialRevision: 2, dataSourceMode: .syntheticDemo)
        let plan = try ImportPlanner.makePlan(response: response([sample()], source: .syntheticDemo), context: synthetic, concentration: .u100)
        XCTAssertEqual(plan.samples.count, 1)
        XCTAssertThrowsError(try HealthImportPolicy.authorize(plan: plan, current: synthetic))
    }
    func testMissingUnknownAndMismatchedProvenanceCannotAuthorize() throws {
        for source in [DataSourceMode.unknown, .syntheticDemo] {
            XCTAssertThrowsError(try ImportPlanner.makePlan(response: response([sample()], source: source), context: context, concentration: .u100))
        }
        let missing = try JSONCodec.decoder.decode(TandemSyncResponse.self, from: Data("{\"samples\":[],\"effectiveMinDate\":\"2026-10-01T00:00:00Z\",\"effectiveMaxDate\":\"2026-10-01T01:00:00Z\"}".utf8))
        XCTAssertThrowsError(try ImportPlanner.makePlan(response: missing, context: context, concentration: .u100))
    }
    func testEveryContextChangeInvalidatesEligibleBatch() throws {
        let plan = try ImportPlanner.makePlan(response: response([sample()]), context: context, concentration: .u100)
        let batch = try HealthImportPolicy.authorize(plan: plan, current: context)
        for changed in [
            ImportSessionSnapshot(accountId: UUID(), credentialRevision: 2),
            ImportSessionSnapshot(accountId: context.accountId, credentialRevision: 3),
            ImportSessionSnapshot(accountId: context.accountId, credentialRevision: 2, dataSourceMode: .syntheticDemo)
        ] { XCTAssertThrowsError(try HealthImportPolicy.validate(batch: batch, current: changed)) }
        XCTAssertThrowsError(try HealthImportPolicy.validate(batch: batch, current: nil))
    }
    private func response(_ samples: [SampleDTO], source: DataSourceMode = .tandemSource) -> TandemSyncResponse {
        TandemSyncResponse(samples: samples, effectiveMinDate: Date(timeIntervalSince1970: 0), effectiveMaxDate: Date(timeIntervalSince1970: 200), dataSourceMode: source)
    }
    private func sample(id: String = "one", type: String = "insulin.bolus", unit: String = "IU", value: Decimal = 1,
                        end: Date = Date(timeIntervalSince1970: 100), device: String = "pump", events: [String]? = nil) -> SampleDTO {
        SampleDTO(externalId: id, type: type, value: value, unit: unit, startAt: Date(timeIntervalSince1970: 100), endAt: end, metadata: [:], source: SourceDTO(deviceId: device, eventIds: events ?? [id]))
    }
}
