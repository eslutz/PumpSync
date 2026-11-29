#if DEBUG
import SwiftUI

/// Opt-in UI-test driver. Only synthetic screenshot services may reach it;
/// it changes presentation state without network requests or Health writes.
struct SyncFeedbackSequenceFixture: ViewModifier {
  @Environment(AppServices.self) private var services
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var step = 0
  @State private var startedAt = Date()

  private var isEnabled: Bool {
    AppLaunchEnvironment.isScreenshotMode
      && ProcessInfo.processInfo.arguments.contains("--pumpsync-feedback-sequence")
  }

  func body(content: Content) -> some View {
    content.overlay(alignment: .topTrailing) {
      if isEnabled {
        Button {
          step += 1
          services.syncCoordinator.applyScreenshotFeedbackState(state(for: step))
        } label: {
          Image(systemName: "forward.end.alt")
            .font(.system(size: 18))
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Advance feedback fixture")
        .accessibilityValue("\(step)|\(systemCategory)")
        .accessibilityIdentifier("AdvanceFeedbackFixture")
        .padding(.trailing, 4)
      }
    }
  }

  private var systemCategory: String {
    // Keep the UI test evidence comparable to the test runner's UIKit category.
    let suffix = switch dynamicTypeSize {
    case .xSmall: "XS"
    case .small: "S"
    case .medium: "M"
    case .large: "L"
    case .xLarge: "XL"
    case .xxLarge: "XXL"
    case .xxxLarge: "XXXL"
    case .accessibility1: "AccessibilityM"
    case .accessibility2: "AccessibilityL"
    case .accessibility3: "AccessibilityXL"
    case .accessibility4: "AccessibilityXXL"
    case .accessibility5: "AccessibilityXXXL"
    @unknown default: "Unknown"
    }
    return "UICTContentSizeCategory\(suffix)"
  }

  private func state(for step: Int) -> SyncOperationState {
    switch step {
    case 1, 5:
      return .running(SyncProgress(phase: .preparing, trigger: .manual, startedAt: startedAt))
    case 2:
      return .running(SyncProgress(phase: .downloading, trigger: .manual, startedAt: startedAt))
    case 3:
      return .running(SyncProgress(phase: .updatingHealth, trigger: .manual, startedAt: startedAt))
    case 4, 6:
      return .failed(SyncFailure(
        message: "Sync could not be completed. Check your connection and try again. Your previously saved samples remain available in Apple Health.",
        recovery: .retry))
    case 7:
      return .succeeded(SyncCompletion(received: 48, saved: 4, gapBefore: startedAt.addingTimeInterval(-14 * 86400), completedAt: startedAt))
    default:
      return .succeeded(SyncCompletion(received: 48, saved: 4, completedAt: startedAt))
    }
  }
}
#endif
