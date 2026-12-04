import Foundation

struct TandemCredentials: Codable, Equatable {
  var username: String
  var password: String
  var region: String

  var redactedUsername: String {
    guard let atIndex = username.firstIndex(of: "@") else {
      return username.isEmpty ? "" : "\(username.prefix(2))..."
    }

    return "\(username[..<atIndex])@..."
  }
}

enum TandemRegion: String, CaseIterable, Identifiable {
  case us = "us"
  case eu = "eu"

  var id: String { rawValue }

  var title: String {
    switch self {
    case .us:
      return "United States"
    case .eu:
      return "Europe"
    }
  }

  /// Tandem Source's sign-in page, where people can also reset their password.
  var sourceURL: URL {
    switch self {
    case .us: URL(string: "https://source.tandemdiabetes.com/")!
    case .eu: URL(string: "https://source.eu.tandemdiabetes.com/")!
    }
  }

  /// Order in which account setup tries Tandem's regional services. The
  /// device's region only picks which service is tried first; any account
  /// can still be found in the other.
  static func detectionOrder(deviceRegion: String?) -> [TandemRegion] {
    guard let code = deviceRegion?.uppercased(), europeanRegionCodes.contains(code) else { return [.us, .eu] }
    return [.eu, .us]
  }

  private static let europeanRegionCodes: Set<String> = [
    "AT", "BE", "BG", "CH", "CY", "CZ", "DE", "DK", "EE", "ES", "FI", "FR", "GB", "GR", "HR", "HU", "IE", "IS",
    "IT", "LI", "LT", "LU", "LV", "MT", "NL", "NO", "PL", "PT", "RO", "SE", "SI", "SK"
  ]
}
