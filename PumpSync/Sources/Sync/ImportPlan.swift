import Foundation

enum DataSourceMode: String, Codable, Equatable, Sendable {
    case tandemSource
    case syntheticDemo
    case unknown

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try? container.decode(String.self)
        self = value.flatMap(Self.init(rawValue:)) ?? .unknown
    }
}

struct ImportSessionSnapshot: Equatable {
    let accountId: UUID
    let credentialRevision: Int
    var dataSourceMode: DataSourceMode = .tandemSource
}

extension TandemCredentialStore {
    var currentImportSnapshot: ImportSessionSnapshot? {
        guard !isUpdating, ownershipAvailable, hasValidatedCredentials, let accountId else { return nil }
        return ImportSessionSnapshot(accountId: accountId, credentialRevision: revision)
    }
}

struct PlannedImportSample: Equatable, Identifiable {
    let original: SampleDTO
    let convertedValue: Decimal
    var id: String { "\(original.source.deviceId)|\(original.type)|\(original.externalId)" }
}

struct ImportPlan: Equatable {
    let context: ImportSessionSnapshot
    let concentration: InsulinConcentration
    let effectiveMinDate: Date
    let effectiveMaxDate: Date
    let samples: [PlannedImportSample]
    let downloadedRecordCount: Int

    fileprivate init(context: ImportSessionSnapshot, concentration: InsulinConcentration, effectiveMinDate: Date, effectiveMaxDate: Date, samples: [PlannedImportSample], downloadedRecordCount: Int) {
        self.context = context
        self.concentration = concentration
        self.effectiveMinDate = effectiveMinDate
        self.effectiveMaxDate = effectiveMaxDate
        self.samples = samples
        self.downloadedRecordCount = downloadedRecordCount
    }

    func selectingSamples(_ originals: [SampleDTO]) -> ImportPlan {
        // Preserve plan order and full sample equality without rescanning the
        // ledger result for every record in a multi-day import.
        let allowed = Set(originals)
        let selected = samples.filter { allowed.contains($0.original) }
        return ImportPlan(context: context, concentration: concentration, effectiveMinDate: effectiveMinDate, effectiveMaxDate: effectiveMaxDate, samples: selected, downloadedRecordCount: downloadedRecordCount)
    }
}

enum ImportPlanner {
    /// Both the read-only inspector and the importer can process 14 days of records.
    /// Keep validation, conversion and sorting off the main actor.
    @concurrent
    static func prepare(response: TandemSyncResponse, context: ImportSessionSnapshot,
                        concentration: InsulinConcentration) async throws -> ImportPlan {
        try Task.checkCancellation()
        return try NativePerformance.measure("Import conversion") {
            try makePlan(response: response, context: context, concentration: concentration)
        }
    }

    private static func hasProvenance(_ sample: SampleDTO, mode: DataSourceMode) -> Bool {
        func present(_ value: String) -> Bool { value.contains { !$0.isWhitespace } }
        guard present(sample.externalId), present(sample.source.deviceId) else { return false }
        if mode == .syntheticDemo { return true }
        return !sample.source.eventIds.isEmpty && sample.source.eventIds.allSatisfy(present)
    }

    static func makePlan(response: TandemSyncResponse, context: ImportSessionSnapshot, concentration: InsulinConcentration) throws -> ImportPlan {
        guard response.dataSourceMode != .unknown, context.dataSourceMode != .unknown else { throw HealthImportError.unverifiedSource }
        guard response.dataSourceMode == context.dataSourceMode else { throw HealthImportError.sourceMismatch }
        guard response.effectiveMinDate.timeIntervalSince1970.isFinite, response.effectiveMaxDate.timeIntervalSince1970.isFinite, response.effectiveMinDate <= response.effectiveMaxDate else { throw HealthImportError.invalidWindow }
        var samples: [PlannedImportSample] = []
        var identities: [String: SampleDTO] = [:]
        samples.reserveCapacity(response.samples.count)
        for sample in response.samples {
            try Task.checkCancellation()
            let insulin = sample.type == "insulin.bolus" || sample.type == "insulin.basal"
            guard insulin || sample.type == "nutrition.carbohydrates" else { throw HealthImportError.invalidSample }
            guard sample.unit == (insulin ? "IU" : "g"), hasProvenance(sample, mode: response.dataSourceMode),
                  !sample.value.isNaN, sample.value >= 0,
                  sample.startAt.timeIntervalSince1970.isFinite, sample.endAt.timeIntervalSince1970.isFinite,
                  sample.startAt <= sample.endAt,
                  sample.endAt <= response.effectiveMaxDate,
                  // Pump timestamps are truncated to milliseconds after filtering
                  // by their original 100 ns ticks. Closed basal intervals can
                  // begin before the lower bound, but must still overlap it.
                  sample.endAt.timeIntervalSince(response.effectiveMinDate) > -0.001,
                  sample.type == "insulin.basal" || sample.startAt.timeIntervalSince(response.effectiveMinDate) > -0.001
            else { throw HealthImportError.invalidSample }
            let converted = insulin ? concentration.appleHealthValue(forPumpReportedValue: sample.value) : sample.value
            guard !converted.isNaN, NSDecimalNumber(decimal: converted).doubleValue.isFinite else { throw HealthImportError.invalidSample }
            // The persisted HMAC ledger uses externalId alone. A different
            // device or sample type cannot disambiguate a collision there.
            if let previous = identities[sample.externalId] {
                guard previous == sample else { throw HealthImportError.conflictingDuplicate }
                continue
            }
            identities[sample.externalId] = sample
            samples.append(PlannedImportSample(original: sample, convertedValue: converted))
        }
        samples.sort {
            if $0.original.startAt != $1.original.startAt { return $0.original.startAt < $1.original.startAt }
            return $0.id < $1.id
        }
        return ImportPlan(context: context, concentration: concentration, effectiveMinDate: response.effectiveMinDate, effectiveMaxDate: response.effectiveMaxDate, samples: samples, downloadedRecordCount: response.samples.count)
    }
}
