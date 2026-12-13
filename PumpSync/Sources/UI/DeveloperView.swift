import SwiftUI

struct DeveloperView: View {
  @Environment(AppServices.self) private var services

  var body: some View {
    Form {
      Section {
        NavigationLink(value: SettingsStackItem.route(.sourceData)) {
          Label("Inspect source data", systemImage: "doc.text.magnifyingglass")
        }
        .disabled(inspectUnavailableReason != nil)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
        if let reason = inspectUnavailableReason {
          Text(reason).font(.body).foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("InspectSourceDataUnavailableReason")
        }
        logLink(.appEvents)
        logLink(.devicePerformance)
        ShareLink(item: SupportBundleExport(services: services), preview: SharePreview("PumpSync support bundle")) {
          Label("Share support bundle", systemImage: "square.and.arrow.up")
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
      } header: {
        Text("Diagnostics")
      } footer: {
        Text("Share app and sync diagnostics for troubleshooting. Pump records and sign-in details are excluded.")
          .foregroundStyle(Color.primary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .headerProminence(.increased)

      Section("Build") {
        LabeledContent("Version") {
          Text(appVersion).foregroundStyle(.primary)
        }
      }
      .headerProminence(.increased)
    }
    .navigationTitle("Support and diagnostics")
    .toolbarTitleDisplayMode(.inline)
  }

  private var inspectUnavailableReason: String? {
    if services.syncCoordinator.hasActiveSyncExecution {
      return String(localized: "Wait for the current sync to finish before inspecting source data.")
    }
    if !services.credentialStore.hasValidatedCredentials {
      return String(localized: "Save and validate your Tandem account before inspecting source data.")
    }
    if services.insulinConcentrationStore.concentration == nil {
      return String(localized: "Choose your insulin concentration in Settings before inspecting source data.")
    }
    return nil
  }

  private var appVersion: String {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown"
    return "\(version) (\(build))"
  }

  private func logLink(_ destination: DiagnosticsLogDestination) -> some View {
    NavigationLink(value: SettingsStackItem.route(.log(destination))) {
      Label(destination.title, systemImage: destination.systemImage)
    }
    .accessibilityIdentifier(destination.rawValue + "LogLink")
    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
  }
}
