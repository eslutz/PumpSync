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
  private static let defaultsKey = "insulinConcentration"

  private let defaults: UserDefaults

  private var savedValue: String? {
    didSet { defaults.set(savedValue, forKey: Self.defaultsKey) }
  }

  /// Older installations have no saved key and used U-100. An existing value
  /// we cannot decode is different: no dose should be converted until reviewed.
  var concentration: InsulinConcentration? {
    get {
      guard let savedValue else { return .u100 }
      return InsulinConcentration(rawValue: savedValue)
    }
    set { savedValue = newValue?.rawValue }
  }

  /// Setup must explicitly confirm even the default value before the first import.
  var isConfirmed: Bool { savedValue != nil && concentration != nil }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    savedValue = defaults.object(forKey: Self.defaultsKey).map { $0 as? String ?? "" }
  }

  func resetForAccountChange() {
    savedValue = nil
  }

  /// Saves the choice made in setup, the standard U-100 included.
  func confirm(_ concentration: InsulinConcentration) {
    self.concentration = concentration
  }
}
