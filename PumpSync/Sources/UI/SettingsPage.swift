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

  /// The page's title, the same as its own navigation title.
  var title: LocalizedStringKey {
    switch self {
    case .tandemAccount: "Tandem account"
    case .health: "Apple Health"
    case .concentration: "Insulin concentration"
    case .about: "How PumpSync works"
    case .privacy: "Data and privacy"
    case .support: "Support and diagnostics"
    }
  }

  @MainActor @ViewBuilder
  var destination: some View {
    switch self {
    case .tandemAccount: TandemCredentialForm()
    case .health: HealthAccessView()
    case .concentration: InsulinConcentrationView(conversion: SettingsStackItem.route(.insulinConversion))
    case .about: AboutPumpSyncView()
    case .privacy: DataHandlingView()
    case .support: DeveloperView()
    }
  }
}

/// A page opened from inside a Settings page.
///
/// Keep the entire path when resizing or changing text size replaces the navigation container.
/// Hold only identifiers for diagnostic details so a restored path cannot expose a cleared entry.
enum SettingsRoute: Hashable {
  case sourceData
  case log(DiagnosticsLogDestination)
  case appEvent(DiagnosticEventGroup.ID)
  case performanceReport(NativeDiagnosticEntry.ID)
  case insulinConversion
  case manageTandemConnection

  @MainActor @ViewBuilder
  var destination: some View {
    switch self {
    case .sourceData: SourceDataRoute()
    case .log(let destination): DiagnosticsLogView(destination: destination)
    case .appEvent(let id): DiagnosticEventDetailView(groupID: id)
    case .performanceReport(let id): DiagnosticDetailView(entryID: id)
    case .insulinConversion: InsulinConversionExplanation()
    case .manageTandemConnection: TandemCredentialForm(screen: .manageConnection)
    }
  }
}

/// One screen in a Settings navigation stack: a page from the list, or a page opened from one.
///
/// Both the narrow stack and the split view's detail column use this one value type, so links inside Settings pages
/// work in either container.
enum SettingsStackItem: Hashable {
  case page(SettingsPage)
  case route(SettingsRoute)

  var route: SettingsRoute? {
    if case .route(let route) = self { route } else { nil }
  }

  @MainActor @ViewBuilder
  var destination: some View {
    switch self {
    case .page(let page): page.destination
    case .route(let route): route.destination
    }
  }
}

private struct SourceDataRoute: View {
  @Environment(AppServices.self) private var services

  var body: some View { RealImportPreviewView(services: services) }
}
