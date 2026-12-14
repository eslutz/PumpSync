import SwiftUI

/// Give the text the whole row when the symbol only repeats its meaning.
/// Apply to the label itself. A link or picker can set its own label style.
struct AdaptiveRowLabel: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        if dynamicTypeSize >= .accessibility3 {
            content.labelStyle(.titleOnly)
        } else {
            content
        }
    }
}

struct GuideRow: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let systemImage: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(detail)
                    .font(.body)
                    .foregroundStyle(.primary)
            }
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
        }
        .modifier(AdaptiveRowLabel())
    }
}
