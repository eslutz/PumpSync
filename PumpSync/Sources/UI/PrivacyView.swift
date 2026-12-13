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
          detail: "PumpSync signs in to Tandem to sync or inspect records. Setup may try US and EU servers.",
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
          detail: "A device-only key encrypts your sync history and concentration. Imports go to Apple Health.",
          systemImage: "externaldrive.badge.checkmark"
        )

        GuideRow(
          title: "Duplicate prevention",
          detail: "PumpSync remembers past imports on this device even after you disconnect Tandem.",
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
