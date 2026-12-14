import Foundation
import Observation

enum InsulinConcentration: String, CaseIterable, Identifiable {
    case u100
    case u200
    case u500

    var id: String { rawValue }

    var title: String {
        switch self {
        case .u100:
            return "U-100"
        case .u200:
            return "U-200"
        case .u500:
            return "U-500"
        }
    }

    var healthMultiplierFactor: Int {
        switch self {
        case .u100:
            return 1
        case .u200:
            return 2
        case .u500:
            return 5
        }
    }

    var healthMultiplier: Decimal {
        Decimal(healthMultiplierFactor)
    }

    func appleHealthValue(forPumpReportedValue value: Decimal) -> Decimal {
        value * healthMultiplier
    }
}

@MainActor
@Observable
final class InsulinConcentrationStore {
    private let defaults: any AppRecordStorage
    private(set) var needsAccountReview: Bool

    private var savedValue: String? {
        didSet { defaults.set(savedValue, forKey: .concentration) }
    }

    /// Only fresh setup may suggest the standard option. This suggestion
    /// is never a stored selection or permission to import.
    var setupSelection: InsulinConcentration? {
        guard defaults.isAvailable, !needsAccountReview else { return nil }
        return savedValue == nil ? .u100 : concentration
    }

    /// Settings, previews and imports share the same explicit choice.
    var concentration: InsulinConcentration? {
        get {
            guard defaults.isAvailable, !needsAccountReview, let savedValue else { return nil }
            return InsulinConcentration(rawValue: savedValue)
        }
        set {
            savedValue = newValue?.rawValue
            if needsAccountReview {
                needsAccountReview = false
                defaults.removeObject(forKey: .accountReview)
            }
        }
    }

    /// Setup must explicitly confirm even the default value before the first import.
    var isConfirmed: Bool { concentration != nil }

    init(defaults: any AppRecordStorage, hasPreviousSync: Bool = false) {
        self.defaults = defaults
        let stored = defaults.object(forKey: .concentration)
        savedValue = stored.map { $0 as? String ?? "" }
        needsAccountReview = defaults.object(forKey: .accountReview) != nil || (hasPreviousSync && stored == nil)
    }

    /// Keep the old choice on disk, but don't apply it to an unknown account.
    /// Persist this before sync history binds to the new owner.
    func requireReviewIfSaved() {
        guard isConfirmed else { return }
        defaults.set(true, forKey: .accountReview)
        needsAccountReview = true
    }

    func resetForAccountChange() {
        concentration = nil
    }

    /// Saves the choice made in setup, the standard U-100 included.
    func confirm(_ concentration: InsulinConcentration) {
        self.concentration = concentration
    }
}
