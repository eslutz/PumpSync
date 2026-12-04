import SwiftUI

struct InsulinConcentrationView: View {
  @Environment(AppServices.self) private var services

  var body: some View {
    InsulinConcentrationForm(concentration: Binding(
      get: { services.insulinConcentrationStore.concentration },
      set: { services.insulinConcentrationStore.concentration = $0 }
    ))
  }
}

private struct InsulinConcentrationForm: View {
  @Binding var concentration: InsulinConcentration
  @State private var pendingConcentration: InsulinConcentration?

  var body: some View {
    Form {
      Section {
        ForEach(InsulinConcentration.allCases) { choice in
          Button { choose(choice) } label: {
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 2) {
                Text(choice.title)
                  .fontWeight(choice == concentration ? .semibold : .regular)
                  .foregroundStyle(Color.primary)
                Text(InsulinConcentrationPresentation.optionDetail(for: choice))
                  .font(.subheadline)
                  .foregroundStyle(Color.secondaryText)
              }
              .fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 8)
              if choice == concentration {
                Image(systemName: "checkmark")
                  .fontWeight(.semibold)
                  .foregroundStyle(.tint)
                  .accessibilityHidden(true)
              }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .accessibilityAddTraits(choice == concentration ? .isSelected : [])
          .accessibilityIdentifier("Concentration-\(choice.title)")
        }
      } header: {
        Text("Concentration in your pump")
          .foregroundStyle(Color.secondaryText)
      } footer: {
        Text("Applies to future imports only. Your pump settings don’t change.")
          .foregroundStyle(Color.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }

      Section {
        NavigationLink {
          InsulinConversionExplanation()
        } label: {
          Label {
            Text("How insulin conversion works")
              .fixedSize(horizontal: false, vertical: true)
          } icon: {
            Image(systemName: "info.circle")
          }
        }
      }
    }
    .navigationTitle("Insulin concentration")
    .navigationBarTitleDisplayMode(.inline)
    .confirmationDialog(
      pendingConcentration.map { InsulinConcentrationPresentation.confirmationTitle(for: $0) } ?? "",
      isPresented: Binding(get: { pendingConcentration != nil }, set: { if !$0 { pendingConcentration = nil } }),
      titleVisibility: .visible,
      presenting: pendingConcentration
    ) { choice in
      Button("Use \(choice.title)") { concentration = choice }
      Button("Cancel", role: .cancel) {}
    } message: { choice in
      Text(InsulinConcentrationPresentation.confirmationMessage(for: choice))
    }
  }

  /// A non-standard value multiplies every dose saved to Apple Health, so it needs a second look.
  private func choose(_ choice: InsulinConcentration) {
    guard choice != concentration else { return }
    if choice == .u100 { concentration = choice } else { pendingConcentration = choice }
  }
}

private struct InsulinConversionExplanation: View {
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

  static func confirmationTitle(for concentration: InsulinConcentration) -> String {
    String(localized: "Use \(concentration.title) for future imports?")
  }

  static func confirmationMessage(for concentration: InsulinConcentration) -> String {
    String(localized: "Insulin saved to Apple Health will be \(concentration.healthMultiplierFactor) times what your pump reports. Check this against your prescription or care team first.")
  }
}

#if DEBUG
#Preview("Concentration U-200") {
  NavigationStack { InsulinConcentrationForm(concentration: .constant(.u200)) }
}
#endif
