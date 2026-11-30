import SwiftUI

struct HealthAccessView: View {
  @Environment(AppServices.self) private var services
  @State private var isRequestingAccess = false

  var body: some View {
    HealthAccessContent(
      permissions: services.healthKitService.writePermissions,
      hasAnyWritePermission: services.healthKitService.hasAnyWritePermission,
      isAuthorized: services.healthKitService.isAuthorized,
      isRequestingAccess: isRequestingAccess,
      errorMessage: services.healthKitService.errorMessage,
      requestAccess: {
        Task {
          isRequestingAccess = true
          await services.healthKitService.manageWriteAccess()
          isRequestingAccess = false
        }
      }
    )
    .task { services.healthKitService.refreshAuthorizationStatus() }
  }
}

private struct HealthAccessContent: View {
  let permissions: [HealthWritePermission]
  let hasAnyWritePermission: Bool
  let isAuthorized: Bool
  let isRequestingAccess: Bool
  let errorMessage: String?
  let requestAccess: () -> Void

  var body: some View {
    Form {
      Section {
        ForEach(permissions) { permission in
          LabeledContent {
            Text(permission.statusDescription)
              .foregroundStyle(.primary)
              .fixedSize(horizontal: false, vertical: true)
          } label: {
            Label {
              Text(permission.title)
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
              Image(systemName: permission.kind == .insulinDelivery ? "syringe" : "fork.knife")
                .foregroundStyle(.tint)
            }
          }
        }
      } header: {
        Text("Write permissions")
          .foregroundStyle(Color.primary)
      } footer: {
        Text("PumpSync requests write access only.")
          .foregroundStyle(Color.primary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .headerProminence(.increased)

      if hasAnyWritePermission && !isAuthorized {
        Section {
          Text("Enable the missing permission to import both types while their records are available from Tandem.")
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("PartialHealthAccessNotice")
        }
      }

      if permissions.contains(where: { $0.status == .notDetermined }) {
        Section {
          Button(action: requestAccess) {
            if isRequestingAccess {
              HStack { ProgressView(); Text("Requesting access") }
            } else {
              Text("Allow access to health")
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          .disabled(isRequestingAccess)
        }
      }

      if let message = errorMessage {
        Section { Text(message) }
      }

      if !permissions.isEmpty && permissions.allSatisfy({ $0.status == .unavailable }) {
        Section { Text("Apple Health is unavailable on this device.") }
      }

      Section {
        instructions
      } header: {
        Text("Change access in health")
          .foregroundStyle(Color.primary)
      }
      .headerProminence(.increased)
    }
    .navigationTitle("Apple Health")
    .navigationBarTitleDisplayMode(.inline)
  }
  private var instructions: some View {
    VStack(alignment: .leading, spacing: 16) {
      ForEach(Array(HealthAccessCopy.healthAppInstructionSteps.enumerated()), id: \.offset) { index, step in
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Image(systemName: "\(index + 1).circle.fill")
            .font(.title3)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 4) {
            Text(step.title)
              .font(.headline)
            Text(step.detail)
              .font(.body)
              .foregroundStyle(Color.primary.opacity(0.85))
          }
          .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Step \(index + 1), \(step.title). \(step.detail)"))
        .accessibilityIdentifier("HealthAccessStep\(index + 1)")
      }
    }
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

#if DEBUG
#Preview("Partial Health access") {
  NavigationStack {
    HealthAccessContent(
      permissions: HealthWritePermission.defaultWritePermissions(statuses: [
        .insulinDelivery: .sharingAuthorized, .dietaryCarbohydrates: .sharingDenied
      ]),
      hasAnyWritePermission: true, isAuthorized: false, isRequestingAccess: false,
      errorMessage: nil, requestAccess: {}
    )
  }
}
#endif
