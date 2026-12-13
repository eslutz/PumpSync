import SwiftUI

struct DataHandlingView: View {
  var body: some View {
    Form {
      Section {
        GuideRow(
          title: "Stored on this device",
          detail: "Keychain stores your email and password until you remove your sign-in.",
          systemImage: "key"
        )

        GuideRow(
          title: "Shared with Tandem",
          detail: "PumpSync signs in to get your records. When you connect, both US and EU servers may receive your email and password.",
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
