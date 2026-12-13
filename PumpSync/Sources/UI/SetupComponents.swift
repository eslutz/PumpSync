import SwiftUI

/// The four setup steps, shown across the top of each setup screen.
struct SetupStepIndicator: View {
  let current: SyncView.SetupStep
  let available: SyncView.SetupStep
  var allowsNavigation = true
  let onSelect: (SyncView.SetupStep) -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .footnote) private var markerSize: CGFloat = 28
  @State private var showsSteps = false

  private static let stepCount = SyncView.SetupStep.allCases.count

  private func stepTitle(_ step: SyncView.SetupStep) -> LocalizedStringResource {
    switch step {
    case .tandem: "Connect Tandem"
    case .health: "Apple Health"
    case .concentration: "Confirm insulin"
    case .history: "Choose history"
    }
  }

  var body: some View {
    Group {
      if dynamicTypeSize >= .xxLarge {
        compactProgress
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
  }

  private var currentStepLabel: Text {
    Text("Step \(current.rawValue) of \(Self.stepCount), \(String(localized: stepTitle(current)))")
  }

  /// At large sizes a four-column track breaks words, and a vertical list
  /// can take up the entire screen before the first form field.
  private var compactProgress: some View {
    VStack(alignment: .leading, spacing: 6) {
      let steps = SyncView.SetupStep.allCases.filter { $0.rawValue <= available.rawValue && $0 != current }
      if allowsNavigation && !steps.isEmpty {
        DisclosureGroup(isExpanded: $showsSteps) {
          ForEach(steps, id: \.self) { step in
            Button {
              showsSteps = false
              onSelect(step)
            } label: {
              Text(stepTitle(step))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityValue(state(step) == .done ? Text("Completed") : Text(""))
            .accessibilityIdentifier("SetupStep-\(step.rawValue)")
          }
        } label: {
          Text("Step \(current.rawValue) of \(Self.stepCount)")
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .accessibilityLabel(currentStepLabel)
            .accessibilityHint("Review setup steps")
            .accessibilityIdentifier("SetupProgress")
        }
      } else {
        Text("Step \(current.rawValue) of \(Self.stepCount)")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color.secondaryText)
          .accessibilityLabel(currentStepLabel)
          .accessibilityIdentifier("SetupProgress")
      }
      ProgressView(value: Double(current.rawValue), total: Double(Self.stepCount))
        .accessibilityHidden(true)
    }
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
      .accessibilityLabel(Text(stepTitle(step)))
      .accessibilityValue(state(step) == .done ? Text("Completed") : Text(""))
      .accessibilityIdentifier("SetupStep-\(step.rawValue)")
    } else if step == current {
      // VoiceOver visits the children of a container, skipping its own label.
      label()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(currentStepLabel)
        .accessibilityIdentifier("SetupProgress")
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
    return Text(stepTitle(step))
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
        Image(systemName: "checkmark")
          .font(.caption.weight(.bold))
          .foregroundStyle(Color.onStatusPositive)
          .accessibilityHidden(true)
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
  let subtitle: String?
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        if !dynamicTypeSize.isAccessibilitySize {
          Image(systemName: systemImage)
            .font(.title2.weight(.semibold))
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
        }
        Text(title)
          .font(.title.bold())
          .accessibilityAddTraits(.isHeader)
          .accessibilityIdentifier("SetupTitle")
      }
      if let subtitle {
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

/// A single-select option shared by setup and Settings. Keep a selected
/// trait for VoiceOver, even when an app-specific confirmation is required.
struct ImportChoiceRow: View {
  let title: String
  let detail: String?
  let isSelected: Bool
  let select: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    Button(action: select) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .fontWeight(isSelected && !dynamicTypeSize.isAccessibilitySize ? .semibold : .regular)
            .foregroundStyle(Color.primary)
          if let detail {
            Text(detail)
              .font(.subheadline)
              .foregroundStyle(Color.secondaryText)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        // Reserve the same text width at accessibility sizes so selection
        // cannot wrap the label onto a new line and shift VoiceOver focus.
        if isSelected || dynamicTypeSize.isAccessibilitySize {
          Image(systemName: "checkmark")
            .fontWeight(.semibold)
            .foregroundStyle(.tint)
            .opacity(isSelected ? 1 : 0)
            .accessibilityHidden(true)
        }
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .listRowInsets(.vertical, 6)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

/// The full-width action pinned to the bottom of a setup screen.
struct SetupPrimaryButton: View {
  @Environment(\.isEnabled) private var isEnabled
  let title: String
  var isWorking = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        if isWorking { ProgressView().tint(isEnabled ? .white : .primary) }
        Text(title)
          .fontWeight(.semibold)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
      .foregroundStyle(isEnabled ? Color.white : Color.primary)
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.glassProminent)
    .tint(Color("ProminentActionColor"))
    .controlSize(.large)
    .frame(minHeight: 44)
    .accessibilityValue(isWorking ? Text("In progress") : Text(""))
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
  /// The system manages scroll-edge effects, including when the keyboard is present.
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
  @State private var foldInset: CGFloat = 0
  @Environment(\.adaptiveLayout) private var layout
  @Environment(\.setupActionsMaxWidth) private var containerWidth

  /// In Column the buttons share the cards' edges; in Compact they keep the 16 pt gutters. A container that caps its
  /// pages, such as the Settings split view's detail column, sets its own width.
  private var width: CGFloat {
    maximumWidth ?? containerWidth ?? (layout.arrangement == .compact ? .infinity : layout.columnWidth)
  }

  func body(content: Content) -> some View {
    content
      // Let the system blend the bar into a wide pane. In a single column
      // keep scrolling text out of the gap between the button and tab bar.
      .scrollEdgeEffectStyle(layout.arrangement == .twoPane ? .automatic : .hard, for: .bottom)
      .safeAreaBar(edge: .bottom, spacing: 0) {
        VStack(spacing: 12) { actions }
          .frame(maxWidth: width)
          .padding(.horizontal, gutter)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity)
          // A single scrolling column can span a fold. Keep its pinned controls together on the trailing side.
          .padding(.leading, foldInset)
          .onGeometryChange(for: CGFloat.self) { [gutter] proxy in
            guard let division = proxy.verticalDivision(gutter: gutter) else { return 0 }
            return proxy.size.width - division.trailingWidth
          } action: { foldInset = $0 }
      }
  }
}

extension EnvironmentValues {
  /// The width of pinned setup actions, set by a container that caps its pages; nil uses the layout's column width.
  @Entry var setupActionsMaxWidth: CGFloat?
}
