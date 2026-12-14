import SwiftUI

extension Color {
  static let statusPositive = Color("StatusPositiveColor")
  /// Glyphs on a status-positive fill: white in light mode, black in dark mode, where white is only 2:1.
  static let onStatusPositive = Color("OnStatusPositiveColor")
  static let statusWarning = Color("StatusWarningColor")
  static let statusNegative = Color("StatusNegativeColor")
  /// Secondary text that keeps 7:1 contrast on grouped backgrounds in both appearances.
  static let secondaryText = Color("SecondaryTextColor")
  /// The grouped-form background (background-grouped), for surfaces drawn over a form such as the setup action bar.
  static let groupedBackground = Color("GroupedBackgroundColor")
}

/// A grouped-form section header in the high-contrast secondary color.
struct SectionHeader: View {
  let title: LocalizedStringKey
  init(_ title: LocalizedStringKey) { self.title = title }
  var body: some View { Text(title).foregroundStyle(Color.secondaryText) }
}

extension SyncHomeStatus.Tone {
  var color: Color {
    switch self {
    case .success: .statusPositive
    case .progress: .accentColor
    case .warning: .statusWarning
    case .failure: .statusNegative
    }
  }
}

/// One setting the sync depends on, shown under the status title.
struct SyncDependency: Identifiable, Equatable {
  let id: String
  let title: String
  let systemImage: String
  let needsAttention: Bool
}

/// The Sync screen's status: what happened, what is happening, or what to fix.
struct SyncStatusCard: View {
  let status: SyncHomeStatus
  var dependencies: [SyncDependency] = []
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let headingLayout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
      : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
    VStack(alignment: .leading, spacing: 14) {
      headingLayout {
        Group {
          if status.tone == .progress && !reduceMotion {
            ProgressView()
          } else {
            Image(systemName: status.systemImage)
              .font(.title2)
              .foregroundStyle(status.tone.color)
          }
        }
        .frame(minWidth: 28, minHeight: 28)
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          // The card keeps the standard background; only the icon and title carry status.
          Text(status.title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(status.tone.color)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("SyncProgressTitle")
            .accessibilityValue(SyncStageBar.step(for: status.stage), isEnabled: !dependencies.isEmpty && status.stage != nil)
          ForEach(status.lines.enumerated(), id: \.offset) { index, line in
            Text(line)
              .font(.subheadline)
              .foregroundStyle(Color.secondaryText)
              .accessibilityIdentifier(index == 0 ? "SyncProgressDetail" : "SyncStatusLine\(index)")
          }
          if let notice = status.notice {
            Text(notice)
              .font(.subheadline)
              .foregroundStyle(Color.secondaryText)
              .padding(.top, status.lines.isEmpty ? 0 : 4)
              .accessibilityIdentifier("SyncCompletionDetail")
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if !dependencies.isEmpty {
        SyncDependencyLabels(dependencies: dependencies)
      } else if let stage = status.stage {
        SyncStageBar(phase: stage)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(.vertical, 6)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("SyncInlineStatus")
  }
}

/// Show real phases without implying that network and Health work have equal durations.
private struct SyncStageBar: View {
  let phase: SyncPhase

  private static let stages: [(SyncPhase, LocalizedStringKey)] = [
    (.preparing, "Prepare"), (.downloading, "Download"), (.updatingHealth, "Save")
  ]

  static func step(for phase: SyncPhase?) -> Text {
    guard let index = stages.firstIndex(where: { $0.0 == phase }) else { return Text("") }
    return Text("Step \(index + 1) of \(stages.count)")
  }

  var body: some View {
    let current = Self.stages.firstIndex { $0.0 == phase } ?? 0
    let step = Self.step(for: phase)
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        ForEach(Self.stages.enumerated(), id: \.offset) { index, stage in
          HStack(spacing: 4) {
            Image(systemName: symbol(for: index, current: current))
              .foregroundStyle(index <= current ? Color.accentColor : Color.secondaryText)
            Text(stage.1)
              .fontWeight(index == current ? .semibold : .regular)
              .foregroundStyle(index == current ? Color.primary : Color.secondaryText)
          }
        }
      }
      .fixedSize()
      step
        .fontWeight(.semibold)
        .foregroundStyle(Color.secondaryText)
    }
    .font(.footnote)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("Sync progress"))
    .accessibilityValue(step)
    .accessibilityIdentifier("SyncStageBar")
  }

  private func symbol(for index: Int, current: Int) -> String {
    if index < current { return "checkmark.circle.fill" }
    return index == current ? "\(index + 1).circle.fill" : "\(index + 1).circle"
  }
}

/// Read-only labels stay separate from the glass controls. Keep each symbol with its text.
private struct SyncDependencyLabels: View {
  let dependencies: [SyncDependency]

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 14) { labels }
        .fixedSize()
      VStack(alignment: .leading, spacing: 8) { labels }
    }
    .font(.footnote)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("SyncDependencyChips")
  }

  private var labels: some View {
    ForEach(dependencies) { dependency in
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Image(systemName: dependency.needsAttention ? "exclamationmark.circle.fill" : dependency.systemImage)
          .foregroundStyle(dependency.needsAttention ? Color.statusWarning : Color.statusPositive)
          .accessibilityHidden(true)
        Text(dependency.title)
          .foregroundStyle(Color.secondaryText)
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("SyncCheck-\(dependency.id)")
      .accessibilityValue(Text("Needs attention"), isEnabled: dependency.needsAttention)
    }
  }
}
