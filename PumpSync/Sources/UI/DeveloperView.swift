import SwiftUI
import Accessibility

struct DeveloperView: View {
  @Environment(AppServices.self) private var services
  @State private var copiedInstallationID = false
  /// The body text size, for the installation ID's shrunk single line.
  @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17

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
        if let installationID = services.legacyInstallationID {
          // The ID gets its own line under its label. It stays on one line, shrunk to 80% at most when needed, and
          // wraps at larger text sizes rather than being cut off.
          VStack(alignment: .leading, spacing: 4) {
            Text("Installation ID")
            ViewThatFits(in: .horizontal) {
              Text(installationID)
                .font(.body.monospaced())
                .lineLimit(1)
              Text(installationID)
                .font(.system(size: bodySize * 0.8, design: .monospaced))
                .lineLimit(1)
              Text(installationID)
                .font(.body.monospaced())
                .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.primary)
            .textSelection(.enabled)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("InstallationIDRow")
          .contextMenu { Button("Copy installation ID", systemImage: "doc.on.doc", action: copyInstallationID) }
          .accessibilityAction(named: "Copy", copyInstallationID)
          Button(copiedInstallationID ? "Installation ID copied" : "Copy installation ID", systemImage: copiedInstallationID ? "checkmark" : "doc.on.doc", action: copyInstallationID)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
        }
      }
      .headerProminence(.increased)
    }
    .navigationTitle("Support and diagnostics")
    .toolbarTitleDisplayMode(.inline)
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
}
