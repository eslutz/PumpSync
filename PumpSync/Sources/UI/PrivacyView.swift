import SwiftUI

struct DataHandlingView: View {
  var body: some View {
    Form {
      Section {
        DataHandlingRow(
          title: "Stored on this device",
          detail: "Your sign-in stays in this device’s Keychain until you remove it.",
          systemImage: "key"
        )

        DataHandlingRow(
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
        DataHandlingRow(
          title: "Processed on this device",
          detail: "Pump records are processed on this device. Apple Health keeps the records you import.",
          systemImage: "externaldrive.badge.checkmark"
        )

        DataHandlingRow(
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

private struct DataHandlingRow: View {
  let title: String
  let detail: String
  let systemImage: String

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.headline)
          .foregroundStyle(.primary)

        Text(detail)
          .font(.body)
          .foregroundStyle(.primary)
      }
      .fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: systemImage).foregroundStyle(.tint)
    }
    .padding(.vertical, 6)
  }
}
