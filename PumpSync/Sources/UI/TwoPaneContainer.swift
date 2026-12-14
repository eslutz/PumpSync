import SwiftUI

/// Two top-aligned panes side by side, each scrolling on its own, centred with at least the outer margin.
///
/// Used only in the Two-pane arrangement; screens fall back to one column otherwise.
struct TwoPaneContainer<Leading: View, Trailing: View>: View {
  @Environment(\.adaptiveLayout) private var layout
  @ViewBuilder let leading: Leading
  @ViewBuilder let trailing: Trailing

  var body: some View {
    GeometryReader { proxy in
      let panes = layout.panes(avoiding: proxy.verticalDivision())
      HStack(alignment: .top, spacing: panes.gap) {
        leading
          .frame(width: panes.leading)
          .frame(maxHeight: .infinity, alignment: .top)
          .accessibilitySortPriority(2)
        trailing
          .frame(width: panes.trailing)
          .frame(maxHeight: .infinity, alignment: .top)
          .accessibilitySortPriority(1)
      }
      .accessibilityElement(children: .contain)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    // Each pane keeps a small inner margin of its own instead of the single column's centring margin, so inset
    // cards keep their rounded corners and line up with the pinned buttons.
    .contentMargins(.horizontal, LayoutMetrics.gutter, for: .scrollContent)
    .background(Color.groupedBackground.ignoresSafeArea())
  }
}

/// A setup step: its step track and header, its sections, and its pinned actions.
///
/// In Compact and Column it is one form with the header on top and the actions pinned under it. In Two-pane the
/// header sits in the left pane and the sections and actions in the right pane.
struct SetupStepLayout<Header: View, Content: View, Actions: View>: View {
  @Environment(\.adaptiveLayout) private var layout
  @ViewBuilder let header: Header
  @ViewBuilder let content: Content
  @ViewBuilder let actions: Actions

  var body: some View {
    if layout.arrangement == .twoPane {
      TwoPaneContainer {
        ScrollView {
          header
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 24)
            .padding(.bottom, 16)
        }
      } trailing: {
        Form { content }
          .contentMargins(.top, 24, for: .scrollContent)
          .setupActions(maximumWidth: layout.paneWidth) { actions }
      }
    } else {
      Form {
        Section {
          header.setupBareRow()
        }
        content
      }
      .contentMargins(.top, 8, for: .scrollContent)
      .listSectionSpacing(.compact)
      .setupActions { actions }
    }
  }
}
