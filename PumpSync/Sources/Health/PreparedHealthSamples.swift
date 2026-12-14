import Foundation
import HealthKit

/// Construct an immutable batch off the main actor. The original records
/// travel alongside the Health objects for ledgering only after confirmation.
struct PreparedHealthSamples: Sendable {
    let objects: [HKQuantitySample]
    let originals: [SampleDTO]
    let kinds: Set<HealthWriteSampleKind>

    @concurrent
    static func make(from plan: ImportPlan, allowed: Set<HealthWriteSampleKind>) async throws -> Self {
        var objects: [HKQuantitySample] = []
        var originals: [SampleDTO] = []
        var kinds: Set<HealthWriteSampleKind> = []
        objects.reserveCapacity(plan.samples.count)
        originals.reserveCapacity(plan.samples.count)
        for sample in plan.samples {
            try Task.checkCancellation()
            let original = sample.original
            let kind: HealthWriteSampleKind
            let reason: HKInsulinDeliveryReason?
            switch original.type {
            case "insulin.bolus":
                kind = .insulinDelivery
                reason = .bolus
            case "insulin.basal":
                kind = .insulinDelivery
                reason = .basal
            case "nutrition.carbohydrates":
                kind = .dietaryCarbohydrates
                reason = nil
            default:
                throw HealthImportError.invalidSample
            }
            guard allowed.contains(kind) else { continue }
            var metadata = HealthSampleMetadata.values(for: original)
            if let reason { metadata[HKMetadataKeyInsulinDeliveryReason] = reason.rawValue }
            let value = NSDecimalNumber(decimal: sample.convertedValue).doubleValue
            let quantity = HKQuantity(unit: kind == .insulinDelivery ? .internationalUnit() : .gram(), doubleValue: value)
            objects.append(
                HKQuantitySample(
                    type: kind.quantityType, quantity: quantity,
                    start: original.startAt, end: original.endAt, metadata: metadata))
            originals.append(original)
            kinds.insert(kind)
        }
        return Self(objects: objects, originals: originals, kinds: kinds)
    }
}

enum HealthSampleMetadata {
    static func values(for sample: SampleDTO) -> [String: Any] {
        // Preserve the existing external and sync identities. The assignment,
        // event list and unconverted report fields stay local. The insulin
        // delivery reason is derived separately from the validated sample type.
        [
            HKMetadataKeyExternalUUID: sample.externalId,
            HKMetadataKeySyncIdentifier: "pumpsync.\(sample.type).\(sample.externalId)",
            HKMetadataKeySyncVersion: 1
        ]
    }
}
