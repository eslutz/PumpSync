import SwiftUI

/// A page opened from the Settings list.
///
/// The selected page lives in `AppView`, so it stays open when Settings switches between a pushed stack and a split
/// view on rotation or resize.
enum SettingsPage: String, Hashable, CaseIterable, Identifiable {
  case tandemAccount, health, concentration, about, privacy, support

  var id: String { rawValue }

  /// The page shown in the split view's detail column before anything is chosen.
  static let splitDefault = SettingsPage.tandemAccount

  @MainActor @ViewBuilder
  var destination: some View {
    switch self {
    case .tandemAccount: TandemCredentialForm()
    case .health: HealthAccessView()
    case .concentration: InsulinConcentrationView()
    case .about: AboutPumpSyncView()
    case .privacy: DataHandlingView()
    case .support: DeveloperView()
    }
  }
}
