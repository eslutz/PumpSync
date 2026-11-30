import Foundation

enum HealthWriteSampleKind: String, CaseIterable, Identifiable {
  case insulinDelivery
  case dietaryCarbohydrates

  var id: String { rawValue }

  var title: String {
    switch self {
    case .insulinDelivery:
      return "Insulin delivery"
    case .dietaryCarbohydrates:
      return "Carbohydrates"
    }
  }
}

enum HealthWriteAccessStatus: Equatable {
  case notDetermined
  case sharingDenied
  case sharingAuthorized
  case unavailable

  var description: String {
    switch self {
    case .notDetermined:
      return "Not set"
    case .sharingDenied:
      return "Not allowed"
    case .sharingAuthorized:
      return "Allowed"
    case .unavailable:
      return "Unavailable"
    }
  }
}

struct HealthWritePermission: Identifiable, Equatable {
  let kind: HealthWriteSampleKind
  let status: HealthWriteAccessStatus

  var id: HealthWriteSampleKind { kind }
  var title: String { kind.title }
  var statusDescription: String { status.description }

  static func defaultWritePermissions(
    statuses: [HealthWriteSampleKind: HealthWriteAccessStatus] = [:]
  ) -> [HealthWritePermission] {
    HealthWriteSampleKind.allCases.map { kind in
      HealthWritePermission(kind: kind, status: statuses[kind] ?? .notDetermined)
    }
  }
}

enum HealthAccessCopy {
  struct Step {
    let title: String
    let detail: String
  }

  static let healthAppInstructionSteps = [
    Step(title: String(localized: "Open your Health profile"),
         detail: String(localized: "In Health, tap your profile picture or initials on iPhone, or tap Profile on iPad.")),
    Step(title: String(localized: "Find PumpSync"),
         detail: String(localized: "Under Privacy, tap Apps, then PumpSync.")),
    Step(title: String(localized: "Choose what PumpSync can write"),
         detail: String(localized: "Turn Insulin Delivery and Carbohydrates on or off."))
  ]
}
