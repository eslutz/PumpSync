import SwiftUI

/// The four setup steps, shown across the top of each setup screen.
struct SetupStepIndicator: View {
  let current: SyncView.SetupStep
  let available: SyncView.SetupStep
  var allowsNavigation = true
  let onSelect: (SyncView.SetupStep) -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .footnote) private var markerSize: CGFloat = 28

  private static let titles: [LocalizedStringResource] = ["Connect Tandem", "Apple Health",
                                                          "Confirm insulin", "Choose history"]

  var body: some View {
    Group {
      if dynamicTypeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 10) {
          ForEach(SyncView.SetupStep.allCases, id: \.self) { step in
            stepControl(step) {
              HStack(spacing: 12) {
                marker(step)
                title(step)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }
      } else {
        HStack(alignment: .top, spacing: 0) {
          ForEach(SyncView.SetupStep.allCases, id: \.self) { step in
            stepControl(step) {
              VStack(spacing: 6) {
                HStack(spacing: 0) {
                  connector(complete: step.rawValue <= available.rawValue).opacity(step == .tandem ? 0 : 1)
                  marker(step)
                  connector(complete: step.rawValue < available.rawValue).opacity(step == .history ? 0 : 1)
                }
                title(step)
                  .multilineTextAlignment(.center)
                  .padding(.horizontal, 2)
              }
              .frame(maxWidth: .infinity)
            }
          }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Step \(current.rawValue) of \(Self.titles.count), \(String(localized: Self.titles[current.rawValue - 1]))"))
    .accessibilityIdentifier("SetupProgress")
  }

  @ViewBuilder
  private func stepControl<Label: View>(_ step: SyncView.SetupStep, @ViewBuilder label: () -> Label) -> some View {
    if allowsNavigation && step != current && step.rawValue <= available.rawValue {
      Button { onSelect(step) } label: {
        label()
          .frame(minHeight: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(Self.titles[step.rawValue - 1]))
      .accessibilityIdentifier("SetupStep-\(step.rawValue)")
    } else {
      label().accessibilityHidden(true)
    }
  }

  private func state(_ step: SyncView.SetupStep) -> SetupStepState {
    if step == current { return .current }
    return step.rawValue < available.rawValue ? .done : .upcoming
  }

  private func title(_ step: SyncView.SetupStep) -> some View {
    let state = state(step)
    return Text(Self.titles[step.rawValue - 1])
      .font(.footnote.weight(state == .current ? .semibold : .regular))
      .foregroundStyle(state == .current ? Color.primary : Color.secondaryText)
      .fixedSize(horizontal: false, vertical: true)
  }

  private func connector(complete: Bool) -> some View {
    Rectangle()
      .fill(complete ? Color.statusPositive : Color.secondaryText.opacity(0.6))
      .frame(height: 2)
      .frame(maxWidth: .infinity)
  }

  @ViewBuilder
  private func marker(_ step: SyncView.SetupStep) -> some View {
    let state = state(step)
    ZStack {
      switch state {
      case .done:
        Circle().fill(Color.statusPositive)
        Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Color.onStatusPositive)
      case .current:
        Circle().fill(Color("ProminentActionColor"))
        Text(step.rawValue.formatted()).font(.subheadline.weight(.bold)).foregroundStyle(.white)
      case .upcoming:
        Circle().strokeBorder(Color.secondaryText, lineWidth: 2)
        Text(step.rawValue.formatted()).font(.subheadline.weight(.bold)).foregroundStyle(Color.secondaryText)
      }
    }
    .frame(width: markerSize, height: markerSize)
  }
}

private enum SetupStepState { case done, current, upcoming }

/// The icon, title and explanation at the top of a setup screen.
struct SetupHeader: View {
  let systemImage: String
  let title: String
  let subtitle: String
  @ScaledMetric(relativeTo: .largeTitle) private var tileSize: CGFloat = 56

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Image(systemName: systemImage)
        .font(.title)
        .foregroundStyle(.tint)
        .frame(width: tileSize, height: tileSize)
        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: tileSize / 4, style: .continuous))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 8) {
        Text(title)
          .font(.largeTitle.bold())
          .accessibilityAddTraits(.isHeader)
          .accessibilityIdentifier("SetupTitle")
        Text(subtitle)
          .foregroundStyle(Color.secondaryText)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
  }
}

/// A problem on a setup screen. Like the Sync status card, it keeps the standard background and
/// carries its status in the icon and title only.
struct SetupNotice: View {
  enum Tone { case warning, failure }
  let tone: Tone
  let title: String
  let message: String

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: "exclamationmark.circle")
        .font(.title3)
        .foregroundStyle(color)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .fontWeight(.semibold)
          .foregroundStyle(color)
        Text(message)
          .font(.subheadline)
          .foregroundStyle(Color.secondaryText)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("SetupNotice")
  }

  private var color: Color { tone == .warning ? .statusWarning : .statusNegative }
}

/// The full-width action pinned to the bottom of a setup screen.
struct SetupPrimaryButton: View {
  let title: String
  var isWorking = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        if isWorking { ProgressView().tint(.white) }
        Text(title)
          .fontWeight(.semibold)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
      .foregroundStyle(.white)
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.glassProminent)
    .tint(Color("ProminentActionColor"))
    .controlSize(.large)
    .frame(minHeight: 44)
  }
}

extension View {
  /// A setup row drawn straight on the screen background rather than in a grouped card.
  func setupBareRow() -> some View {
    listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
  }

  /// Pins setup actions to the bottom of a scrolling form, within the readable width.
  ///
  /// The bar is filled with the form's background, with a short fade above it, so scrolled text never shows
  /// behind the buttons. A hairline marks its top edge only while content is under it.
  /// - Parameters:
  ///   - maximumWidth: The buttons' width cap. Nil follows the current column.
  ///   - gutter: The margin on each side of the buttons; zero inside a pane, which has its own edges.
  func setupActions(maximumWidth: CGFloat? = nil, gutter: CGFloat = LayoutMetrics.gutter,
                    @ViewBuilder _ actions: () -> some View) -> some View {
    modifier(SetupActionBar(maximumWidth: maximumWidth, gutter: gutter, actions: actions()))
  }
}

private struct SetupActionBar<Actions: View>: ViewModifier {
  let maximumWidth: CGFloat?
  let gutter: CGFloat
  let actions: Actions
  @Environment(\.adaptiveLayout) private var layout
  @State private var isContentUnderBar = false

  @Environment(\.setupActionsMaxWidth) private var containerWidth

  /// In Column the buttons share the cards' edges; in Compact they keep the 16 pt gutters. A container that caps its
  /// pages, such as the Settings split view's detail column, sets its own width.
  private var width: CGFloat {
    maximumWidth ?? containerWidth ?? (layout.arrangement == .compact ? .infinity : layout.columnWidth)
  }

  func body(content: Content) -> some View {
    content
      .onScrollGeometryChange(for: Bool.self) { geometry in
        let visibleBottom = geometry.contentOffset.y + geometry.containerSize.height - geometry.contentInsets.bottom
        return geometry.contentSize.height - visibleBottom > 1
      } action: { _, isUnder in
        isContentUnderBar = isUnder
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        VStack(spacing: 12) { actions }
          .frame(maxWidth: width)
          .padding(.horizontal, gutter)
          .padding(.top, 8)
          .padding(.bottom, 16)
          .frame(maxWidth: .infinity)
          .background(Color.groupedBackground.ignoresSafeArea(edges: .bottom))
          .overlay(alignment: .top) {
            if isContentUnderBar {
              Divider().accessibilityHidden(true)
            }
          }
          .background(alignment: .top) {
            if isContentUnderBar {
              LinearGradient(colors: [Color.groupedBackground.opacity(0), Color.groupedBackground],
                             startPoint: .top, endPoint: .bottom)
                .frame(height: LayoutMetrics.actionBarFade)
                .offset(y: -LayoutMetrics.actionBarFade)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
          }
      }
  }
}

extension EnvironmentValues {
  /// The width of pinned setup actions, set by a container that caps its pages; nil uses the layout's column width.
  @Entry var setupActionsMaxWidth: CGFloat?
}
