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

  private var selection: InsulinConcentration? {
    didSet { defaults.set(selection?.rawValue, forKey: Self.defaultsKey) }
  }

  var concentration: InsulinConcentration {
    get { selection ?? .u100 }
    set { selection = newValue }
  }

  /// Setup must explicitly confirm even the default value before the first import.
  var isConfirmed: Bool { selection != nil }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    selection = defaults.string(forKey: Self.defaultsKey).flatMap(InsulinConcentration.init(rawValue:))
  }

  func resetForAccountChange() {
    selection = nil
  }

  /// Saves the choice made in setup, the standard U-100 included.
  func confirm(_ concentration: InsulinConcentration) {
    self.concentration = concentration
  }
}
