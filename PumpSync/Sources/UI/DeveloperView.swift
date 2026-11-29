import SwiftUI
import Accessibility

struct DeveloperView: View {
  @Environment(AppServices.self) private var services
  @State private var copiedInstallationID = false
  @State private var copiedSupportBundle = false

  var body: some View {
    Form {
      Section {
        NavigationLink { RealImportPreviewView(services: services) } label: {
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
        ShareLink(item: SupportBundleExport(services: services), preview: SharePreview("PumpSync Support Bundle")) {
          Label("Share Support Bundle", systemImage: "square.and.arrow.up")
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
        Button(copiedSupportBundle ? "Support Bundle Copied" : "Copy Support Bundle",
               systemImage: copiedSupportBundle ? "checkmark" : "doc.on.doc", action: copySupportBundle)
          .accessibilityIdentifier("CopySupportBundle")
          .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
          .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
      } header: {
        Text("Diagnostics")
      } footer: {
        Text("Share or copy app and sync diagnostics for troubleshooting. Pump records and sign-in details are excluded.")
          .foregroundStyle(Color.primary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .headerProminence(.increased)

      Section("Build") {
        LabeledContent("Version") {
          Text(appVersion).foregroundStyle(.primary)
        }
        if let installationID = services.legacyInstallationID {
          LabeledContent("Installation ID") {
            Text(installationID)
              .foregroundStyle(.primary)
              .fixedSize(horizontal: false, vertical: true)
          }
          .accessibilityIdentifier("InstallationIDRow")
          .contextMenu { Button("Copy Installation ID", systemImage: "doc.on.doc", action: copyInstallationID) }
          .accessibilityAction(named: "Copy", copyInstallationID)
          Button(copiedInstallationID ? "Installation ID Copied" : "Copy Installation ID", systemImage: copiedInstallationID ? "checkmark" : "doc.on.doc", action: copyInstallationID)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
        }
      }
      .headerProminence(.increased)
    }
    .navigationTitle("Support & Diagnostics")
  }

  private var inspectUnavailableReason: String? {
    if services.syncCoordinator.hasActiveSyncExecution { return "Wait for the current sync to finish before inspecting source data." }
    if !services.credentialStore.hasValidatedCredentials { return "Save and validate your Tandem account before inspecting source data." }
    return nil
  }

  private var appVersion: String {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown"
    return "\(version) (\(build))"
  }

  private func logLink(_ destination: DiagnosticsLogDestination) -> some View {
    NavigationLink { DiagnosticsLogView(destination: destination) } label: {
      Label(destination.title, systemImage: destination.systemImage)
    }
    .accessibilityIdentifier(destination.rawValue + "LogLink")
    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
  }

  private func copyInstallationID() {
    guard let installationID = services.legacyInstallationID else { return }
    DiagnosticsClipboard.copy(installationID)
    copiedInstallationID = true
    AccessibilityNotification.Announcement(String(localized: "Installation ID copied")).post()
  }

  private func copySupportBundle() {
    let context = SupportBundleBuilder.snapshot(services: services)
    DiagnosticsClipboard.copy(SupportBundleBuilder.build(context: context))
    copiedSupportBundle = true
    AccessibilityNotification.Announcement(String(localized: "Support bundle copied")).post()
  }
}
