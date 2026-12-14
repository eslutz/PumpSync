import SwiftUI

struct HealthAccessView: View {
  @Environment(AppServices.self) private var services

  var body: some View {
    HealthAccessContent(
      permissions: services.healthKitService.writePermissions,
      isRequestingAccess: services.healthKitService.isRequestingAccess,
      errorMessage: services.healthKitService.errorMessage,
      requestAccess: {
        Task { await services.healthKitService.manageWriteAccess() }
      },
      refreshAccess: {
        services.healthKitService.refreshAuthorizationStatus()
        if !services.healthKitService.isAvailable {
          AccessibilityNotification.Announcement(String(localized: "Apple Health is still unavailable.")).post()
        }
      }
    )
    .task { services.healthKitService.refreshAuthorizationStatus() }
    .onChange(of: services.healthKitService.errorMessage) { _, message in
      if let message { AccessibilityNotification.Announcement(message).post() }
    }
  }
}

private struct HealthAccessContent: View {
  let permissions: [HealthWritePermission]
  let isRequestingAccess: Bool
  let errorMessage: String?
  let requestAccess: () -> Void
  let refreshAccess: () -> Void

  private var unavailable: Bool { permissions.allSatisfy { $0.status == .unavailable } }

  var body: some View {
    Form {
      Section {
        if unavailable {
          Text("Apple Health is unavailable on this device.")
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("HealthUnavailable")
          Button("Check again", action: refreshAccess)
            .accessibilityIdentifier("CheckHealthAccessAgain")
        } else {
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
              .modifier(AdaptiveRowLabel())
            }
          }
        }
      } header: {
        if !unavailable {
          Text("PumpSync can write")
            .foregroundStyle(Color.secondaryText)
        }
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
              Text("Review access")
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          .disabled(isRequestingAccess)
        }
      }

      if let message = errorMessage {
        Section {
          Label(message, systemImage: "exclamationmark.circle")
            .foregroundStyle(Color.statusNegative)
            .accessibilityIdentifier("HealthRequestError")
        }
      }

      if permissions.contains(where: { $0.status == .sharingDenied || $0.status == .sharingAuthorized }) {
        Section {
          HealthInstructionRows(purpose: .settings)
          OpenHealthButton()
        } header: {
          SectionHeader("Change access in Apple Health")
        }
      }
    }
    .navigationTitle("Apple Health")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct HealthInstructionRows: View {
  let purpose: DeviceCopy.HealthAccessPurpose

  var body: some View {
    let steps = DeviceCopy.healthAppInstructions(DeviceCopy.current, for: purpose)
    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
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
  }
}

struct OpenHealthButton: View {
  @Environment(\.openURL) private var openURL
  @State private var failedToOpen = false
  var prominent = false

  var body: some View {
    Group {
      if prominent {
        SetupPrimaryButton(title: String(localized: "Open Apple Health"), action: open)
      } else {
        Button("Open Apple Health", action: open)
      }
    }
    .accessibilityIdentifier("OpenHealthApp")
    .alert("Couldn’t open Apple Health", isPresented: $failedToOpen) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Open Apple Health from your Home Screen or App Library to change access.")
    }
  }

  private func open() {
    openURL(AppConstants.healthAppURL) { accepted in failedToOpen = !accepted }
  }
}

#if DEBUG
#Preview("Partial Apple Health access") {
  NavigationStack {
    HealthAccessContent(
      permissions: HealthWritePermission.defaultWritePermissions(statuses: [
        .insulinDelivery: .sharingAuthorized, .dietaryCarbohydrates: .sharingDenied
      ]),
      isRequestingAccess: false, errorMessage: nil, requestAccess: {}, refreshAccess: {}
    )
  }
}
#endif
