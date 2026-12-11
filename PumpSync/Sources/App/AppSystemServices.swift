import UIKit
import UniformTypeIdentifiers

/// System services used by the SwiftUI app.
@MainActor
enum AppSystemServices {
  static var isIPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
  /// The shorter outer phone display uses a system rail with a scroll-away toolbar.
  static var usesOuterPhoneDisplay: Bool {
    guard !isIPad, let scene = UIApplication.shared.connectedScenes
      .compactMap({ $0 as? UIWindowScene })
      .first(where: { $0.keyWindow != nil }) else { return false }
    let size = scene.screen.bounds.size
    let shortSide = min(size.width, size.height)
    let longSide = max(size.width, size.height)
    return shortSide <= 500 && shortSide >= 0.65 * longSide
  }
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
  @MainActor static func copy(_ string: String) {
    UIPasteboard.general.setItems([[UTType.plainText.identifier: DiagnosticsRedactor.redacted(string)]],
      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(2 * 60)])
  }
}
