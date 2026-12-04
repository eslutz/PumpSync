import SwiftUI

struct HealthAccessView: View {
  @Environment(AppServices.self) private var services
  @State private var isRequestingAccess = false

  var body: some View {
    HealthAccessContent(
      permissions: services.healthKitService.writePermissions,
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
  @Environment(\.openURL) private var openURL
  let permissions: [HealthWritePermission]
  let isRequestingAccess: Bool
  let errorMessage: String?
  let requestAccess: () -> Void

  var body: some View {
    Form {
      Section {
        ForEach(permissions) { permission in
          LabeledContent {
            Text(permission.statusDescription)
              .foregroundStyle(permission.status == .sharingAuthorized ? Color.statusPositive : Color.primary)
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
        Text("PumpSync can write")
          .foregroundStyle(Color.secondaryText)
      } footer: {
        Text(HealthAccessCopy.footer(for: permissions))
          .foregroundStyle(Color.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("HealthAccessFooter")
      }

      if permissions.contains(where: { $0.status == .notDetermined }) {
        Section {
          Button(action: requestAccess) {
            if isRequestingAccess {
              HStack { ProgressView(); Text("Requesting access") }
            } else {
              Text("Allow Apple Health access")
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
        ForEach(Array(HealthAccessCopy.healthAppInstructionSteps.enumerated()), id: \.offset) { index, step in
          HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "\(index + 1).circle.fill")
              .font(.title3)
              .foregroundStyle(.tint)
              .accessibilityHidden(true)
            Text(step)
              .fixedSize(horizontal: false, vertical: true)
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text("Step \(index + 1). \(step)"))
          .accessibilityIdentifier("HealthAccessStep\(index + 1)")
        }
      } header: {
        SectionHeader("Change access in the Health app")
      }

      Section {
        Button("Open Health app") { openURL(AppConstants.healthAppURL) }
          .accessibilityIdentifier("OpenHealthApp")
      }
    }
    .navigationTitle("Apple Health")
    .navigationBarTitleDisplayMode(.inline)
  }
}

#if DEBUG
#Preview("Partial Health access") {
  NavigationStack {
    HealthAccessContent(
      permissions: HealthWritePermission.defaultWritePermissions(statuses: [
        .insulinDelivery: .sharingAuthorized, .dietaryCarbohydrates: .sharingDenied
      ]),
      isRequestingAccess: false, errorMessage: nil, requestAccess: {}
    )
  }
}
#endif
