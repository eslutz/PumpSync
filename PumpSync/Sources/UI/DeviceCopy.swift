import Foundation

/// Sentences that name the device the sign-in is saved on, so iPad says "this iPad" and iPhone keeps "this iPhone".
///
/// Each variant is a whole localized sentence, not a device name dropped into one, so translations stay natural.
enum DeviceCopy {
  enum Device: Equatable { case iPhone, iPad }

  @MainActor static var current: Device { AppSystemServices.isIPad ? .iPad : .iPhone }

  static func signInStaysOnDevice(_ device: Device) -> String {
    switch device {
    case .iPhone: String(localized: "Your Tandem sign-in stays on this iPhone and is sent only to Tandem.")
    case .iPad: String(localized: "Your Tandem sign-in stays on this iPad and is sent only to Tandem.")
    }
  }

  static func healthConfirmation(_ device: Device) -> String {
    switch device {
    case .iPhone: String(localized: "iPhone will ask you to confirm. You can change this later in the Health app.")
    case .iPad: String(localized: "iPad will ask you to confirm. You can change this later in the Health app.")
    }
  }

  static func removalConfirmation(_ device: Device) -> String {
    switch device {
    case .iPhone:
      String(localized: "PumpSync stops syncing and deletes the saved sign-in from this iPhone. Records already in Apple Health stay there.")
    case .iPad:
      String(localized: "PumpSync stops syncing and deletes the saved sign-in from this iPad. Records already in Apple Health stay there.")
    }
  }

  static func reconnectSavedSignIn(_ device: Device) -> String {
    switch device {
    case .iPhone: String(localized: "Use the sign-in saved on this iPhone to connect directly to Tandem.")
    case .iPad: String(localized: "Use the sign-in saved on this iPad to connect directly to Tandem.")
    }
  }

  static func removalExplanation(_ device: Device) -> String {
    switch device {
    case .iPhone:
      String(localized: "Removes the sign-in from this iPhone and stops syncing. Records already in Apple Health stay there.")
    case .iPad:
      String(localized: "Removes the sign-in from this iPad and stops syncing. Records already in Apple Health stay there.")
    }
  }

  static func setupKeychainNote(_ device: Device) -> String {
    switch device {
    case .iPhone:
      String(localized: "PumpSync checks this sign-in with Tandem, finds your region, then saves it in this iPhone’s Keychain. It is never sent anywhere else.")
    case .iPad:
      String(localized: "PumpSync checks this sign-in with Tandem, finds your region, then saves it in this iPad’s Keychain. It is never sent anywhere else.")
    }
  }

  static func accountKeychainNote(_ device: Device) -> String {
    switch device {
    case .iPhone:
      String(localized: "PumpSync checks this sign-in with Tandem, finds your Tandem Source region, then saves the sign-in in this iPhone’s Keychain. It is never sent anywhere else.")
    case .iPad:
      String(localized: "PumpSync checks this sign-in with Tandem, finds your Tandem Source region, then saves the sign-in in this iPad’s Keychain. It is never sent anywhere else.")
    }
  }
}
