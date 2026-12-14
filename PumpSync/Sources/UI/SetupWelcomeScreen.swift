import SwiftUI

struct SetupWelcomeScreen: View {
    let getStarted: () -> Void
    @Environment(\.adaptiveLayout) private var layout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        SetupStepLayout {
            VStack(alignment: .leading, spacing: 10) {
                // On short windows the decorative symbol pushes the Keychain note under Get started.
                if !dynamicTypeSize.isAccessibilitySize && (layout.arrangement == .twoPane || layout.height >= 680) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.largeTitle.weight(.semibold))
                        .imageScale(.large)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
                Text("Welcome to PumpSync")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("SetupTitle")
                Text("Sync your Tandem pump records to Apple Health.")
                    .foregroundStyle(Color.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        } content: {
            records
        } actions: {
            SetupPrimaryButton(title: String(localized: "Get started"), action: getStarted)
                .accessibilityIdentifier("GetStartedButton")
        }
    }

    private var records: some View {
        Section {
            record("Insulin", detail: "Basal and bolus doses", systemImage: "syringe")
                .accessibilityIdentifier("WelcomeInsulin")
            record("Carbohydrates", detail: "Logged carb amounts", systemImage: "fork.knife")
                .accessibilityIdentifier("WelcomeCarbohydrates")
        } header: {
            SectionHeader("What syncs")
        } footer: {
            Label {
                Text("PumpSync saves your Tandem login in Keychain and sends it only to Tandem.")
            } icon: {
                Image(systemName: "lock").accessibilityHidden(true)
            }
            .modifier(AdaptiveRowLabel())
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("WelcomePrivacy")
        }
    }

    private func record(_ title: LocalizedStringKey, detail: LocalizedStringKey, systemImage: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Color.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
        }
        .modifier(AdaptiveRowLabel())
        .accessibilityElement(children: .combine)
    }
}

struct SetupReconnectScreen: View {
    let progress: SetupStepIndicator
    let message: String?
    let reconnect: () -> Void

    var body: some View {
        SetupStepLayout {
            VStack(alignment: .leading, spacing: 20) {
                progress
                SetupHeader(
                    systemImage: "person", title: String(localized: "Reconnect your Tandem account"),
                    subtitle: message ?? String(localized: "Sign in with the account you use for Tandem Source."))
            }
        } content: {
        } actions: {
            SetupPrimaryButton(title: String(localized: "Reconnect to Tandem"), action: reconnect)
                .accessibilityIdentifier("ReconnectTandemButton")
        }
    }
}
