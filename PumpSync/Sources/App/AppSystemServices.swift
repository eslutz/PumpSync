import UIKit
import UniformTypeIdentifiers

/// System services used by the SwiftUI app.
@MainActor
enum AppSystemServices {
  static var isIPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
  static var systemVersion: String { UIDevice.current.systemVersion }
  static var deviceModel: String { UIDevice.current.model }
  static var isProtectedDataAvailable: Bool { UIApplication.shared.isProtectedDataAvailable }
  static let backgroundRefreshStatusDidChange = UIApplication.backgroundRefreshStatusDidChangeNotification

  static var backgroundRefreshAvailability: BackgroundRefreshAvailability {
    switch UIApplication.shared.backgroundRefreshStatus {
    case .available: .available
    case .denied: .denied
    case .restricted: .restricted
    @unknown default: .unknown
    }
  }
}

enum DiagnosticsClipboard {
  @MainActor static func copy(_ text: DiagnosticLogSnapshot.PreparedText) {
    UIPasteboard.general.setItems([[UTType.plainText.identifier: text.value]],
      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(2 * 60)])
  }
}
