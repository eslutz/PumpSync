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
      return "Off"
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
  static let healthAppInstructionSteps = [
    String(localized: "Open the Health app and tap your picture."),
    String(localized: "Tap Apps under Privacy, then PumpSync."),
    String(localized: "Turn each permission on or off.")
  ]

  /// Says what Off means for each type that is off.
  static func footer(for permissions: [HealthWritePermission]) -> String {
    let off = permissions.filter { $0.status == .sharingDenied }.map(\.kind)
    let skipped: String? = switch off {
    case [.dietaryCarbohydrates]: String(localized: "Carbohydrate records are skipped while this is off.")
    case [.insulinDelivery]: String(localized: "Insulin records are skipped while this is off.")
    case []: nil
    default: String(localized: "Records are skipped while these are off.")
    }
    return [skipped, String(localized: "PumpSync never reads Health data.")].compactMap { $0 }.joined(separator: " ")
  }
}
