import Foundation

/// Sentences that name the device the sign-in is saved on, so iPad says "this iPad" and iPhone keeps "this iPhone".
///
/// Each variant is a whole localized sentence, not a device name dropped into one, so translations stay natural.
enum DeviceCopy {
  enum Device: Equatable { case iPhone, iPad }

  @MainActor static var current: Device { AppSystemServices.isIPad ? .iPad : .iPhone }

  static func healthConfirmation(_ device: Device) -> String {
    switch device {
    case .iPhone: String(localized: "iPhone will ask you to confirm. You can change this later in the Health app.")
    case .iPad: String(localized: "iPad will ask you to confirm. You can change this later in the Health app.")
    }
  }

  static func accountKeychainNote(_ device: Device) -> String {
    switch device {
    case .iPhone:
      String(localized: "PumpSync may use Tandem’s US and EU servers to check your email and password. It saves them in this iPhone’s Keychain after you connect.")
    case .iPad:
      String(localized: "PumpSync may use Tandem’s US and EU servers to check your email and password. It saves them in this iPad’s Keychain after you connect.")
    }
  }
}
