import SwiftUI

struct InsulinConcentrationView<Route: Hashable>: View {
  @Environment(AppServices.self) private var services
  let conversion: Route

  var body: some View {
    InsulinConcentrationForm(conversion: conversion, concentration: Binding(
      get: { services.insulinConcentrationStore.concentration },
      set: { services.insulinConcentrationStore.concentration = $0 }
    ))
  }
}

private struct InsulinConcentrationForm<Route: Hashable>: View {
  let conversion: Route
  @Binding var concentration: InsulinConcentration?
  @Environment(\.scenePhase) private var scenePhase
  @State private var pendingConcentration: InsulinConcentration?
  @AccessibilityFocusState(for: .voiceOver) private var focusedChoice: InsulinConcentration?

  var body: some View {
    Form {
      Section {
        ForEach(InsulinConcentration.allCases) { choice in
          InsulinConcentrationRow(concentration: choice, isSelected: choice == concentration) { choose(choice) }
            .accessibilityFocused($focusedChoice, equals: choice)
            // Anchored to the row, so in regular width the popover points at the choice being confirmed.
            .confirmationDialog(
              InsulinConcentrationPresentation.confirmationTitle(for: choice),
              isPresented: Binding(get: { pendingConcentration == choice },
                                   set: { if !$0 { pendingConcentration = nil } }),
              titleVisibility: .visible
            ) {
              Button("Use \(choice.title)") { concentration = choice }
              Button("Cancel", role: .cancel) {}
            } message: {
              Text(InsulinConcentrationPresentation.confirmationMessage(for: choice))
            }
        }
      } header: {
        // Keep the same heading when the first choice is saved. Removing a
        // section above a large row scrolls the selection out of view.
        SectionHeader("Concentration for Apple Health imports")
      } footer: {
        Text("Applies to future imports only. Your pump settings don’t change.")
          .foregroundStyle(Color.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }

      Section {
        NavigationLink(value: conversion) {
          Label {
            Text("How insulin conversion works")
              .fixedSize(horizontal: false, vertical: true)
          } icon: {
            Image(systemName: "info.circle")
          }
          .modifier(AdaptiveRowLabel())
        }
      }
    }
    .onChange(of: scenePhase) { _, phase in
      // System presentations sit above the app switcher cover.
      guard phase != .active, pendingConcentration != nil else { return }
      withTransaction(\.disablesAnimations, true) { pendingConcentration = nil }
    }
    .onChange(of: pendingConcentration) { previous, pending in
      // The regular-width confirmation popover can leave VoiceOver on its dismissed button.
      if pending == nil, scenePhase == .active { focusedChoice = previous }
    }
    .navigationTitle("Insulin concentration")
    .navigationBarTitleDisplayMode(.inline)
  }

  /// A non-standard value multiplies every dose saved to Apple Health, so it needs a second look.
  private func choose(_ choice: InsulinConcentration) {
    guard choice != concentration else { return }
    if choice == .u100 { concentration = choice } else {
      focusedChoice = nil
      pendingConcentration = choice
    }
  }
}

/// One concentration choice, with its multiplier; used in Settings and in setup.
struct InsulinConcentrationRow: View {
  let concentration: InsulinConcentration
  let isSelected: Bool
  let select: () -> Void

  var body: some View {
    ImportChoiceRow(title: concentration.title, detail: InsulinConcentrationPresentation.optionDetail(for: concentration),
                    isSelected: isSelected, select: select)
      .accessibilityIdentifier("Concentration-\(concentration.title)")
  }
}

struct InsulinConversionExplanation: View {
  var body: some View {
    List {
      Section("How conversion works") {
        explanation("Source insulin", systemImage: "drop.fill",
          detail: "PumpSync treats the insulin amounts in Tandem reports as U-100 values.")
        explanation("Apply the concentration", systemImage: "multiply.circle",
          detail: "One factor applies to every insulin record in an import, including past days.")
        explanation("Save to Apple Health", systemImage: "heart.fill",
          detail: "The converted insulin amount is saved to Apple Health. Carbohydrates remain in grams.")
      }
      Section("Conversion factors") {
        ForEach(InsulinConcentration.allCases) { concentration in
          LabeledContent(concentration.title) {
            Text("×\(concentration.healthMultiplierFactor)")
              .monospacedDigit()
              .foregroundStyle(Color.primary)
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(concentration.title)
          .accessibilityValue("Multiply by \(concentration.healthMultiplierFactor)")
        }
      }
      Section("When changes apply") {
        explanation("Next sync", systemImage: "clock.arrow.circlepath",
          detail: "A sync already running keeps its starting setting. Previously imported Apple Health data is unchanged.")
        explanation("Pump settings stay the same", systemImage: "checkmark.shield",
          detail: "PumpSync converts data for Apple Health. It does not change your pump settings.")
      }
      Section {
        explanation("Not sure?", systemImage: "questionmark.circle",
          detail: "Confirm your concentration against your insulin prescription or with your care team. Check your pump’s instructions for compatible insulin.")
      }
    }
    .headerProminence(.increased)
    .navigationTitle("Insulin conversion")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func explanation(_ title: LocalizedStringKey, systemImage: String, detail: LocalizedStringKey) -> some View {
    GuideRow(title: title, detail: detail, systemImage: systemImage)
      .accessibilityElement(children: .combine)
  }
}

enum InsulinConcentrationPresentation {
  static func optionDetail(for concentration: InsulinConcentration) -> String {
    if concentration == .u100 { return String(localized: "Standard. Saved as reported (×1).") }
    return String(localized: "Saved as \(concentration.healthMultiplierFactor)× the reported amount.")
  }

  /// In setup nothing has been imported yet, so the question leaves out "future imports".
  static func setupConfirmationTitle(for concentration: InsulinConcentration) -> String {
    String(localized: "Use \(concentration.title)?")
  }

  static func confirmationTitle(for concentration: InsulinConcentration) -> String {
    String(localized: "Use \(concentration.title) for future imports?")
  }

  static func confirmationMessage(for concentration: InsulinConcentration) -> String {
    String(localized: "PumpSync saves \(concentration.healthMultiplierFactor) times the reported insulin to Apple Health. Check with your care team first.")
  }
}

#if DEBUG
#Preview("Concentration U-200") {
  NavigationStack {
    InsulinConcentrationForm(conversion: SettingsStackItem.route(.insulinConversion), concentration: .constant(.u200))
  }
}
#endif
