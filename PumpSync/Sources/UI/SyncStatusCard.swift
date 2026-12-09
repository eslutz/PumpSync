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

/// One connection the sync depends on, shown under the status title.
struct SyncDependencyChip: Identifiable, Equatable {
  let id: String
  let title: String
  let systemImage: String
  let needsAttention: Bool
}

/// The Sync screen's status: what happened, what is happening, or what to fix.
struct SyncStatusCard: View {
  let status: SyncHomeStatus
  var chips: [SyncDependencyChip] = []
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top, spacing: 12) {
        Group {
          if status.tone == .progress && !reduceMotion {
            ProgressView().frame(width: 28, height: 28)
          } else {
            Image(systemName: status.systemImage)
              .font(.title2)
              .foregroundStyle(status.tone.color)
          }
        }
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          // The card keeps the standard background; only the icon and title carry status.
          Text(status.title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(status.tone.color)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("SyncProgressTitle")
          ForEach(Array(status.lines.enumerated()), id: \.offset) { index, line in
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
      if let stage = status.stage {
        SyncStageBar(phase: stage)
      } else if !chips.isEmpty {
        SyncChipRow(chips: chips)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(.vertical, 6)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("SyncInlineStatus")
  }
}

/// Prepare, Download and Add to Apple Health as three segments.
struct SyncStageBar: View {
  let phase: SyncPhase

  private static let stages: [(SyncPhase, LocalizedStringKey)] = [
    (.preparing, "Prepare"), (.downloading, "Download"), (.updatingHealth, "Save to Health")
  ]

  private var currentIndex: Int { Self.stages.firstIndex { $0.0 == phase } ?? 0 }

  var body: some View {
    HStack(alignment: .top, spacing: 6) {
      ForEach(Array(Self.stages.enumerated()), id: \.offset) { index, stage in
        VStack(alignment: .leading, spacing: 5) {
          Capsule()
            .fill(fill(for: index))
            .frame(height: 5)
          Text(stage.1)
            .font(.caption)
            .foregroundStyle(index <= currentIndex ? Color.primary : Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("Sync progress"))
    .accessibilityValue(Text("Step \(currentIndex + 1) of 3"))
    .accessibilityIdentifier("SyncStageBar")
  }

  private func fill(for index: Int) -> AnyShapeStyle {
    if index < currentIndex { return AnyShapeStyle(Color.accentColor) }
    if index == currentIndex { return AnyShapeStyle(Color.accentColor.opacity(0.45)) }
    return AnyShapeStyle(Color.secondary.opacity(0.25))
  }
}

private struct SyncChipRow: View {
  let chips: [SyncDependencyChip]

  var body: some View {
    FlowLayout(spacing: 6) {
      ForEach(chips) { chip in
        HStack(spacing: 4) {
          Image(systemName: chip.needsAttention ? "exclamationmark.circle.fill" : chip.systemImage)
            .foregroundStyle(chip.needsAttention ? Color.statusWarning : Color.statusPositive)
            .accessibilityHidden(true)
          Text(chip.title)
            .foregroundStyle(.primary)
        }
        .font(.footnote)
        .padding(.horizontal, 9)
        .frame(minHeight: 30)
        .background(.fill.tertiary, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityValue(chip.needsAttention ? Text("Needs attention") : Text(""))
      }
    }
    .accessibilityIdentifier("SyncDependencyChips")
  }
}

/// Wraps chips onto new lines when the text is large.
struct FlowLayout: Layout {
  var spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
    let width = rows.map(\.width).max() ?? 0
    let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
    return CGSize(width: width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var y = bounds.minY
    for row in arrange(width: bounds.width, subviews: subviews) {
      var x = bounds.minX
      for index in row.indices {
        let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
        x += size.width + spacing
      }
      y += row.height + spacing
    }
  }

  private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

  private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
    var rows: [Row] = [Row()]
    for index in subviews.indices {
      let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
      let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
      if needed > width && !rows[rows.count - 1].indices.isEmpty {
        rows.append(Row())
      }
      var row = rows.removeLast()
      row.width = row.indices.isEmpty ? min(size.width, width) : row.width + spacing + size.width
      row.height = max(row.height, size.height)
      row.indices.append(index)
      rows.append(row)
    }
    return rows.filter { !$0.indices.isEmpty }
  }
}
