import SwiftUI

struct DataHandlingView: View {
  var body: some View {
    Form {
      Section {
        GuideRow(
          title: "Stored on this device",
          detail: "Your sign-in stays in this device’s Keychain until you remove it.",
          systemImage: "key"
        )

        GuideRow(
          title: "Shared with Tandem",
          detail: "Your sign-in goes directly to Tandem to sync or inspect records. When you connect, PumpSync may try both US and EU servers.",
          systemImage: "lock.shield"
        )
      } header: {
        Text("Credentials")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color.primary)
      }
      .headerProminence(.increased)

      Section {
        GuideRow(
          title: "Processed on this device",
          detail: "Pump records are processed on this device. Apple Health keeps the records you import.",
          systemImage: "externaldrive.badge.checkmark"
        )

        GuideRow(
          title: "Duplicate prevention",
          detail: "A local record of past imports helps prevent duplicates. It stays on this device after you disconnect Tandem.",
          systemImage: "checkmark.seal"
        )
      } header: {
        Text("Pump data")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color.primary)
      }
      .headerProminence(.increased)

      Section {
        Link("Privacy policy", destination: AppConstants.privacyPolicyURL)
          .accessibilityIdentifier("DataHandlingPrivacyPolicy")
      }
    }
    .textCase(nil)
    .navigationTitle("Data and privacy")
    .navigationBarTitleDisplayMode(.inline)
  }
}
