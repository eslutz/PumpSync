import SwiftUI

/// Keep title, explanation and actions in one reading order. The system
/// unavailable view caps Dynamic Type for these controls on compact devices.
struct RecoveryView<Actions: View>: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey?
    @ViewBuilder let actions: () -> Actions
    @ScaledMetric(relativeTo: .body) private var maxWidth = LayoutMetrics.paneMax

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                UnavailableMessage(title: title, systemImage: "lock.fill", message: message.map { Text($0) })
                VStack(spacing: 12) { actions() }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, LayoutMetrics.gutter)
            .padding(.vertical, 24)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// Use the full row width for wrapping. Let the surrounding list or screen
/// handle scrolling. VoiceOver reads the heading before the explanation.
struct UnavailableMessage: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let title: LocalizedStringKey
    let systemImage: String
    var message: Text?

    var body: some View {
        VStack(spacing: 12) {
            if textSize < .accessibility3 {
                Image(systemName: systemImage)
                    .font(.largeTitle)
                    .foregroundStyle(Color.secondaryText)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            if let message {
                message.font(.body).foregroundStyle(Color.secondaryText)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }
}
