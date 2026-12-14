import SwiftUI

struct DeveloperView: View {
  @Environment(AppServices.self) private var services

  var body: some View {
    Form {
      Section {
        NavigationLink(value: SettingsStackItem.route(.sourceData)) {
          Label("Inspect source data", systemImage: "doc.text.magnifyingglass")
            .modifier(AdaptiveRowLabel())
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
      } header: {
        SectionHeader("Diagnostics")
      }
      .headerProminence(.increased)

      Section {
        ShareLink(item: SupportBundleExport(services: services), preview: SharePreview("PumpSync support bundle")) {
          Label("Share support bundle", systemImage: "square.and.arrow.up")
            .modifier(AdaptiveRowLabel())
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
      } header: {
        SectionHeader("Support bundle")
      } footer: {
        Text("This text file helps support troubleshoot sync issues. It includes device details, app events, sync counts and performance reports. It excludes pump records and sign-in details.")
          .foregroundStyle(Color.primary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .headerProminence(.increased)

      Section("Build") {
        LabeledContent("Version") {
          Text(AppBundleInfo.current.versionAndBuild).foregroundStyle(.primary)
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
    do {
      _ = try RealImportPreviewSession.inspectionConcentration(
        for: services.credentialStore, metadata: services.syncMetadataStore.metadata, store: services.insulinConcentrationStore
      )
      return nil
    } catch {
      return error.message
    }
  }

  private func logLink(_ destination: DiagnosticsLogDestination) -> some View {
    NavigationLink(value: SettingsStackItem.route(.log(destination))) {
      Label(destination.title, systemImage: destination.systemImage)
        .modifier(AdaptiveRowLabel())
    }
    .accessibilityIdentifier(destination.rawValue + "LogLink")
    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
  }
}
