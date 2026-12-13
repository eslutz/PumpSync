import Foundation

/// Keep device-specific instructions in complete, localizable sentences.
enum DeviceCopy {
  enum Device: Equatable { case iPhone, iPad }

  @MainActor static var current: Device { AppSystemServices.isIPad ? .iPad : .iPhone }

  enum HealthAccessPurpose { case setup, settings }

  static func healthAppInstructions(_ device: Device, for purpose: HealthAccessPurpose) -> [String] {
    let profile = switch device {
    case .iPhone: String(localized: "Open the Health app. Tap Summary, then your picture or initials.")
    case .iPad: String(localized: "Open the Health app. Tap Summary in the sidebar, then Profile.")
    }
    let permissions = switch purpose {
    case .setup: String(localized: "Turn on Insulin Delivery, Carbohydrates, or both.")
    case .settings: String(localized: "Turn each permission on or off.")
    }
    return [profile, String(localized: "Tap Apps under Privacy, then PumpSync."), permissions]
  }

  static func healthConfirmation(_ device: Device) -> String {
    switch device {
    case .iPhone: String(localized: "iPhone will ask you to confirm. You can change this later in the Health app.")
    case .iPad: String(localized: "iPad will ask you to confirm. You can change this later in the Health app.")
    }
  }

  static func accountKeychainNote(_ device: Device) -> String {
    switch device {
    case .iPhone:
      String(localized: "Tandem’s US and EU servers may receive your email and password. This iPhone saves both in Keychain.")
    case .iPad:
      String(localized: "Tandem’s US and EU servers may receive your email and password. This iPad saves both in Keychain.")
    }
  }
}
