import SwiftUI

struct SetupConcentrationScreen: View {
    @Environment(AppServices.self) private var services
    @State private var initialSelection: InsulinConcentration?
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingConcentration: InsulinConcentration?
    let progress: SetupStepIndicator
    let showConversion: () -> Void
    let finish: () -> Void

    private var store: InsulinConcentrationStore { services.insulinConcentrationStore }
    private var current: InsulinConcentration? { store.concentration ?? initialSelection ?? store.setupSelection }

    var body: some View {
        SetupStepLayout {
            VStack(alignment: .leading, spacing: 20) {
                progress
                SetupHeader(
                    systemImage: "drop", title: String(localized: "Insulin concentration"),
                    subtitle: store.needsAccountReview
                        ? String(localized: "The previous choice wasn’t linked to this account. Choose the concentration in your pump to continue.")
                        : String(localized: "Choose the concentration that matches the records you’re importing into Apple Health."))
            }
        } content: {
            Section {
                ForEach(InsulinConcentration.allCases) { choice in
                    InsulinConcentrationRow(concentration: choice, isSelected: choice == current) { choose(choice) }
                }
            } header: {
                SectionHeader("Concentration in your pump")
            } footer: {
                Text("Not sure? Check with your care team. Follow your pump’s instructions for compatible insulin.")
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Button(action: showConversion) {
                    Label {
                        Text("How insulin conversion works")
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                    .modifier(AdaptiveRowLabel())
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .setupBareRow()
                .accessibilityIdentifier("InsulinConversionLink")
            }
            .listSectionSpacing(.compact)
        } actions: {
            SetupPrimaryButton(title: String(localized: "Continue")) {
                guard let current else { return }
                if !store.isConfirmed { store.confirm(current) }
                finish()
            }
            .disabled(current == nil)
            .accessibilityIdentifier("ConfirmConcentrationButton")
        }
        .onChange(of: scenePhase) { _, phase in
            // System presentations sit above the app switcher cover.
            guard phase != .active, pendingConcentration != nil else { return }
            withTransaction(\.disablesAnimations, true) { pendingConcentration = nil }
        }
        .alert(
            pendingConcentration.map(InsulinConcentrationPresentation.setupConfirmationTitle(for:)) ?? "",
            isPresented: Binding(
                get: { pendingConcentration != nil },
                set: { if !$0 { pendingConcentration = nil } }),
            presenting: pendingConcentration
        ) { choice in
            Button("Use \(choice.title)") { accept(choice) }
            Button("Cancel", role: .cancel) {}
        } message: { choice in
            Text(InsulinConcentrationPresentation.confirmationMessage(for: choice))
        }
    }

    /// As in Settings, a non-standard value multiplies every dose, so it needs a second look.
    private func choose(_ choice: InsulinConcentration) {
        guard choice != current else { return }
        if choice == .u100 { accept(choice) } else { pendingConcentration = choice }
    }

    /// The first choice still needs Continue. On review the person can jump straight to history,
    /// so save an accepted change immediately, just as Settings does.
    private func accept(_ choice: InsulinConcentration) {
        if store.isConfirmed {
            store.confirm(choice)
        } else {
            initialSelection = choice
        }
    }
}
