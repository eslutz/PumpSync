import Foundation

/// Standard string interpolation, debug printing and dump should identify
/// the value without walking its sign-in or health fields. Explicit encoders
/// for the Keychain and the sign-in request remain separate.
protocol RedactedValue: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {}

extension RedactedValue {
  var description: String { "\(Self.self)([redacted])" }
  var debugDescription: String { description }
  var customMirror: Mirror { Mirror(self, children: [:]) }
}

struct TandemCredentials: Decodable, Equatable, Sendable, RedactedValue {
  var username: String
  var password: String
  var region: String
}

enum TandemRegion: String, CaseIterable, Identifiable {
  case us = "us"
  case eu = "eu"

  var id: String { rawValue }

  var shortTitle: String { rawValue.uppercased() }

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
