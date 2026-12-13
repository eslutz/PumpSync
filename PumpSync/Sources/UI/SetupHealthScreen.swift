import SwiftUI

struct SetupHealthScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    let progress: SetupStepIndicator

    private var health: HealthKitService { services.healthKitService }
    private var isPreRequest: Bool { health.canRequestAccess && !health.hasAnyWritePermission }

    private static let healthAppSteps = [
        String(localized: "Tap your picture, then Apps."),
        String(localized: "Tap PumpSync."),
        String(localized: "Turn on Insulin Delivery and Carbohydrates.")
    ]

    var body: some View {
        SetupStepLayout {
            VStack(alignment: .leading, spacing: 20) {
                if isPreRequest {
                    // The pre-permission view has a single action leading to the system sheet.
                    SetupStepIndicator(
                        current: progress.current, available: progress.available,
                        allowsNavigation: false, onSelect: progress.onSelect)
                } else {
                    progress
                }
                SetupHeader(
                    systemImage: "heart", title: String(localized: "Apple Health access"),
                    subtitle: isPreRequest
                        ? String(localized: "On the next screen, choose which records PumpSync can save to Apple Health.")
                        : String(localized: "PumpSync needs permission to save your pump records in Apple Health."))
            }
        } content: {
            if !health.isAvailable {
                Section {
                    SetupNotice(
                        tone: .warning, title: String(localized: "Apple Health is unavailable"),
                        message: String(localized: "PumpSync needs Apple Health on this device to save your records."))
                }
            } else if health.hasAnyWritePermission {
                Section {
                    ForEach(health.writePermissions) { permission in
                        LabeledContent(permission.title, value: permission.statusDescription)
                    }
                    OpenHealthButton()
                } header: {
                    SectionHeader("Apple Health access")
                }
            } else if health.canRequestAccess {
                authorizationExplanation
            } else {
                deniedInstructions
            }
        } actions: {
            actions
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { health.refreshAuthorizationStatus() }
        }
        .onChange(of: health.errorMessage) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    @ViewBuilder
    private var authorizationExplanation: some View {
        if let message = health.errorMessage {
            Section {
                SetupNotice(tone: .failure, title: String(localized: "Access request failed"), message: message)
            }
        }
        if services.credentialStore.hasValidatedCredentials, let region = services.credentialStore.region {
            Section {
                let status = Text("Connected to Tandem · \(region.shortTitle)")
                Label {
                    status
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(Color.secondaryText)
                } icon: {
                    Image(systemName: "checkmark").foregroundStyle(Color.statusPositive)
                }
                .modifier(AdaptiveRowLabel())
                .setupBareRow()
                // iOS 26 can expose the checkmark separately before the status text.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(status)
                .accessibilityIdentifier("SetupConnectedAccount")
            }
            .listSectionSpacing(.compact)
        }
        Section {
            LabeledContent("Writes") { Text("Insulin Delivery, Carbohydrates").foregroundStyle(.primary) }
            LabeledContent("Reads") { Text("Nothing").foregroundStyle(.primary) }
        } footer: {
            Text(DeviceCopy.healthConfirmation(DeviceCopy.current))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var deniedInstructions: some View {
        Section {
            SetupNotice(
                tone: .warning, title: String(localized: "Apple Health access is off"),
                message: String(localized: "PumpSync can’t save anything until Insulin Delivery or Carbohydrates is turned on."))
        }
        Section {
            HealthInstructionRows(steps: Self.healthAppSteps)
                .listRowSeparator(.hidden)
        } header: {
            SectionHeader("Turn it on in the Health app")
        }
        Section {
            Button("Check again") { health.refreshAuthorizationStatus() }
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity, minHeight: 44)
                .setupBareRow()
                .accessibilityIdentifier("CheckHealthAccessAgain")
        }
        .listSectionSpacing(.compact)
    }

    @ViewBuilder
    private var actions: some View {
        if !health.isAvailable {
            SetupPrimaryButton(title: String(localized: "Check again")) { health.refreshAuthorizationStatus() }
                .accessibilityIdentifier("CheckHealthAccessAgain")
        } else if health.hasAnyWritePermission {
            SetupPrimaryButton(title: String(localized: "Continue")) { progress.onSelect(.concentration) }
                .accessibilityIdentifier("ContinueFromHealthButton")
        } else if health.canRequestAccess {
            SetupPrimaryButton(title: String(localized: "Continue"), isWorking: health.isRequestingAccess) {
                Task { await health.manageWriteAccess() }
            }
            .disabled(health.isRequestingAccess)
            .accessibilityIdentifier("AllowHealthAccessButton")
        } else {
            OpenHealthButton(prominent: true)
        }
    }
}
