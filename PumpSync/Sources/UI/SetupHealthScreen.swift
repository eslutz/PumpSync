import SwiftUI

struct SetupHealthScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    let progress: SetupStepIndicator

    private var health: HealthKitService { services.healthKitService }
    private enum Access: Hashable {
        case unavailable, allowed, request, retry(String), denied

        var needsRequest: Bool {
            switch self {
            case .request, .retry: true
            case .unavailable, .allowed, .denied: false
            }
        }
    }

    private var access: Access {
        if !health.isAvailable { return .unavailable }
        if health.hasAnyWritePermission { return .allowed }
        guard health.canRequestAccess else { return .denied }
        if let message = health.errorMessage { return .retry(message) }
        return .request
    }

    var body: some View {
        let state = access
        SetupStepLayout {
            VStack(alignment: .leading, spacing: 20) {
                if state.needsRequest {
                    // The pre-permission view has a single action leading to the system sheet.
                    SetupStepIndicator(
                        current: progress.current, available: progress.available,
                        allowsNavigation: false, onSelect: progress.onSelect)
                } else {
                    progress
                }
                header(for: state)
            }
        } content: {
            switch state {
            case .unavailable:
                Text("PumpSync needs Apple Health on this device to save your records.")
                    .fixedSize(horizontal: false, vertical: true)
                    .setupBareRow()
            case .allowed:
                Section {
                    ForEach(health.writePermissions) { permission in
                        LabeledContent(permission.title, value: permission.statusDescription)
                    }
                    OpenHealthButton()
                } header: {
                    SectionHeader("Write access")
                }
            case .request, .retry:
                authorizationExplanation
            case .denied:
                deniedInstructions
            }
        } actions: {
            actions(for: state)
        }
        // Start a new result at its heading, even if the person had scrolled
        // to the last line before opening the system sheet.
        .id(state)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { health.refreshAuthorizationStatus() }
        }
        .onChange(of: health.errorMessage) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    private func header(for state: Access) -> SetupHeader {
        switch state {
        case .unavailable:
            SetupHeader(systemImage: "heart", title: String(localized: "Apple Health is unavailable"), subtitle: nil)
        case .allowed:
            SetupHeader(systemImage: "heart", title: String(localized: "Apple Health access"),
                        subtitle: String(localized: "You can change these choices in the Health app."))
        case .request:
            SetupHeader(systemImage: "heart", title: String(localized: "Apple Health access"),
                        subtitle: String(localized: "On the next screen, choose which records PumpSync can save to Apple Health."))
        case .retry(let message):
            SetupHeader(systemImage: "heart", title: String(localized: "Access request failed"), subtitle: message)
        case .denied:
            SetupHeader(systemImage: "heart", title: String(localized: "Apple Health access is off"),
                        subtitle: String(localized: "PumpSync can’t save records until you allow at least one type."))
        }
    }

    @ViewBuilder
    private var authorizationExplanation: some View {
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
            HealthInstructionRows(purpose: .setup)
                .listRowSeparator(.hidden)
        } header: {
            SectionHeader("Turn it on in the Health app")
        }
        Section {
            Button("Check again", action: recheckAccess)
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity, minHeight: 44)
                .setupBareRow()
                .accessibilityIdentifier("CheckHealthAccessAgain")
        }
        .listSectionSpacing(.compact)
    }

    private func recheckAccess() {
        let previous = access
        health.refreshAuthorizationStatus()
        guard previous == access else { return }
        switch previous {
        case .unavailable:
            AccessibilityNotification.Announcement(String(localized: "Apple Health is still unavailable.")).post()
        case .denied:
            AccessibilityNotification.Announcement(String(localized: "Apple Health access is still off.")).post()
        case .allowed, .request, .retry:
            break
        }
    }

    @ViewBuilder
    private func actions(for state: Access) -> some View {
        switch state {
        case .unavailable:
            SetupPrimaryButton(title: String(localized: "Check again"), action: recheckAccess)
                .accessibilityIdentifier("CheckHealthAccessAgain")
        case .allowed:
            SetupPrimaryButton(title: String(localized: "Continue")) { progress.onSelect(.concentration) }
                .accessibilityIdentifier("ContinueFromHealthButton")
        case .request, .retry:
            SetupPrimaryButton(title: String(localized: "Continue"), isWorking: health.isRequestingAccess) {
                Task { await health.manageWriteAccess() }
            }
            .disabled(health.isRequestingAccess)
            .accessibilityIdentifier("AllowHealthAccessButton")
        case .denied:
            OpenHealthButton(prominent: true)
        }
    }
}
