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
  @State private var pendingConcentration: InsulinConcentration?
  @AccessibilityFocusState(for: .voiceOver) private var focusedChoice: InsulinConcentration?

  var body: some View {
    Form {
      if concentration == nil {
        Section {
          Text("PumpSync couldn’t read your saved choice. Select the concentration in your pump to resume syncing.")
            .fixedSize(horizontal: false, vertical: true)
        }
      }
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
        SectionHeader("Concentration in your pump")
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
        }
      }
    }
    .onChange(of: pendingConcentration) { previous, pending in
      // The regular-width confirmation popover can leave VoiceOver on its dismissed button.
      if pending == nil { focusedChoice = previous }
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
    Button(action: select) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(concentration.title)
            .fontWeight(isSelected ? .semibold : .regular)
            .foregroundStyle(Color.primary)
          Text(InsulinConcentrationPresentation.optionDetail(for: concentration))
            .font(.subheadline)
            .foregroundStyle(Color.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        if isSelected {
          Image(systemName: "checkmark")
            .fontWeight(.semibold)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
        }
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .listRowInsets(.vertical, 6)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier("Concentration-\(concentration.title)")
  }
}

struct InsulinConversionExplanation: View {
  var body: some View {
    List {
      Section("How conversion works") {
        explanation("Source insulin", systemImage: "drop.fill",
          detail: "All source insulin amounts use a U-100 baseline.")
        explanation("Apply the concentration", systemImage: "multiply.circle",
          detail: "PumpSync multiplies source insulin amounts by the factor for your selected concentration.")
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
          detail: "Confirm your concentration against your insulin prescription, pump configuration, or care team before changing it.")
      }
    }
    .headerProminence(.increased)
    .navigationTitle("Insulin conversion")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func explanation(_ title: LocalizedStringKey, systemImage: String, detail: LocalizedStringKey) -> some View {
    Label {
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline)
        Text(detail).fixedSize(horizontal: false, vertical: true)
      }
    } icon: {
      Image(systemName: systemImage)
        .foregroundStyle(Color.accentColor)
        .accessibilityHidden(true)
    }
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
    String(localized: "Insulin saved to Apple Health will be \(concentration.healthMultiplierFactor) times what your pump reports. Check this against your prescription or care team first.")
  }
}

#if DEBUG
#Preview("Concentration U-200") {
  NavigationStack {
    InsulinConcentrationForm(conversion: SettingsStackItem.route(.insulinConversion), concentration: .constant(.u200))
  }
}
#endif
