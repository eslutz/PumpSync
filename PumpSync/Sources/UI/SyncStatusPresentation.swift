import Foundation

extension SyncCompletion {
  var message: String {
    if saved > 0 {
      let text = AttributedString(localized: "^[\(saved, format: .number) record](inflect: true) saved to Apple Health")
      return String(text.inflected().characters)
    }
    if received == 0 { return String(localized: "No new records") }
    if permissionSkipped > 0 { return String(localized: "No records saved to Apple Health") }
    return String(localized: "All records were already in Apple Health")
  }

  var gapNotice: String? {
    gapBefore.map {
      String(localized: "History before \($0.formatted(date: .abbreviated, time: .omitted)) was outside the 14-day import window.")
    }
  }
}

/// Which Apple Health write permissions are off, for naming skipped records.
struct HealthAccessSummary: Equatable {
  var insulinAllowed: Bool
  var carbohydratesAllowed: Bool

  static let allowed = Self(insulinAllowed: true, carbohydratesAllowed: true)

  init(insulinAllowed: Bool, carbohydratesAllowed: Bool) {
    self.insulinAllowed = insulinAllowed
    self.carbohydratesAllowed = carbohydratesAllowed
  }

  init(_ permissions: [HealthWritePermission]) {
    func allowed(_ kind: HealthWriteSampleKind) -> Bool {
      permissions.first { $0.kind == kind }?.status == .sharingAuthorized
    }
    self.init(insulinAllowed: allowed(.insulinDelivery), carbohydratesAllowed: allowed(.dietaryCarbohydrates))
  }

  var isFullyAllowed: Bool { insulinAllowed && carbohydratesAllowed }

  /// Short chip label for the Sync status card.
  var chipTitle: String {
    switch (insulinAllowed, carbohydratesAllowed) {
    case (true, true): String(localized: "Apple Health")
    case (true, false): String(localized: "Carbs off")
    case (false, true): String(localized: "Insulin off")
    case (false, false): String(localized: "Apple Health off")
    }
  }

  /// Settings row value.
  var settingsValue: String {
    switch (insulinAllowed, carbohydratesAllowed) {
    case (true, true): String(localized: "Insulin and carbs allowed")
    case (true, false): String(localized: "Carbs off")
    case (false, true): String(localized: "Insulin off")
    case (false, false): String(localized: "Not allowed")
    }
  }

  /// Names what is off, and claims the other type was saved only when the sync saved records.
  func skippedExplanation(saved: Int) -> String {
    switch (insulinAllowed, carbohydratesAllowed) {
    case (true, false):
      saved > 0
        ? String(localized: "Carbohydrates is turned off for PumpSync in Apple Health. Insulin records were saved.")
        : String(localized: "Carbohydrates is turned off for PumpSync in Apple Health.")
    case (false, true):
      saved > 0
        ? String(localized: "Insulin Delivery is turned off for PumpSync in Apple Health. Carbohydrate records were saved.")
        : String(localized: "Insulin Delivery is turned off for PumpSync in Apple Health.")
    default:
      String(localized: "Apple Health access is off for PumpSync.")
    }
  }
}

/// The status card at the top of the Sync screen.
struct SyncHomeStatus: Equatable {
  enum Tone: Equatable { case success, progress, warning, failure }
  enum Action: Equatable { case reconnect, reviewHealth }

  var title: String
  var lines: [String]
  /// An explanation that follows the status lines, such as skipped records or an import gap.
  var notice: String?
  var tone: Tone
  var stage: SyncPhase?
  var action: Action?
  var tandemNeedsAttention = false
  /// Whether the card lists Tandem, Apple Health and the insulin concentration.
  var showsDependencies = true

  var systemImage: String {
    switch tone {
    case .success: "checkmark.circle.fill"
    case .progress: "arrow.triangle.2.circlepath"
    case .warning: "exclamationmark.circle.fill"
    case .failure: "exclamationmark.triangle.fill"
    }
  }

  var announcement: String {
    ([title] + lines + [notice].compactMap { $0 }).joined(separator: ". ")
  }

  static func lastSynced(_ date: Date) -> String {
    String(localized: "Last synced \(relativeDateTime(date))")
  }

  static func relativeDateTime(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    formatter.doesRelativeDateFormatting = true
    formatter.formattingContext = .middleOfSentence
    return formatter.string(from: date)
  }

  /// Builds the card. `lastSuccess` is nil before the first sync finishes.
  static func make(state: SyncOperationState, lastSuccess: Date?, health: HealthAccessSummary,
                   now: Date, staleInterval: TimeInterval = AppConstants.staleNoticeInterval,
                   calendar: Calendar = .current, nothingSavedYet: InitialImportRange? = nil) -> Self? {
    switch state {
    case .running(let progress):
      guard let lastSuccess else {
        return Self(title: String(localized: "Running your first sync"),
                    lines: [progress.phase.message,
                            String(localized: "Keep PumpSync open until this finishes. You can switch tabs.")],
                    tone: .progress, stage: progress.phase)
      }
      return Self(title: String(localized: "Syncing"), lines: [progress.phase.message, lastSynced(lastSuccess)],
                  tone: .progress, stage: progress.phase)
    case .failed(let failure):
      return failed(failure, lastSuccess: lastSuccess, now: now)
    case .succeeded(let result) where result.permissionSkipped > 0:
      let title = result.permissionSkipped == 1
        ? String(localized: "1 record wasn’t saved")
        : String(localized: "\(result.permissionSkipped, format: .number) records weren’t saved")
      // Access can be turned back on before the next sync runs. Skipped records stay behind the
      // sync watermark, so the next sync saves them; don't ask for access that is already allowed.
      let explanation = health.isFullyAllowed
        ? String(localized: "Apple Health access is on now. Tap Sync now to save these records.")
        : health.skippedExplanation(saved: result.saved)
      let notice = [explanation, result.gapNotice].compactMap { $0 }.joined(separator: " ")
      return Self(title: title, lines: [], notice: notice, tone: .warning,
                  action: health.isFullyAllowed ? nil : .reviewHealth)
    case .idle, .succeeded:
      guard let lastSuccess else { return nil }
      if now.timeIntervalSince(lastSuccess) >= staleInterval {
        return stale(lastSuccess: lastSuccess, now: now, calendar: calendar)
      }
      if let range = nothingSavedYet {
        let done = range == .startFromNow
          ? String(localized: "Setup is done. You chose to start from now, so there was nothing to copy yet.")
          : String(localized: "Setup is done. Tandem had no records to copy yet.")
        return Self(title: String(localized: "Ready for new records"),
                    lines: [done, String(localized: "PumpSync checks in the background and each time you open it.")],
                    tone: .success, showsDependencies: false)
      }
      var lines = [lastSynced(lastSuccess)]
      var notice: String?
      if case .succeeded(let result) = state {
        lines.append(result.message)
        notice = result.gapNotice
      }
      return Self(title: String(localized: "Up to date"), lines: lines, notice: notice, tone: .success)
    }
  }

  private static func failed(_ failure: SyncFailure, lastSuccess: Date?, now: Date) -> Self {
    let lastUpdated = lastSuccess.map {
      String(localized: "Apple Health was last updated \(relativeDateTime($0)).")
    }
    switch failure.displayKind {
    case .network:
      return Self(title: String(localized: "Couldn’t reach Tandem"),
                  lines: [String(localized: "Check your internet connection, then tap Sync now.")] + [lastUpdated].compactMap { $0 },
                  tone: .failure, tandemNeedsAttention: true)
    case .signIn:
      return Self(title: String(localized: "Tandem sign-in needs updating"),
                  lines: [String(localized: "Tandem didn’t accept the saved sign-in. Reconnect to keep syncing.")]
                    + [lastUpdated].compactMap { $0 },
                  tone: .failure, action: .reconnect, tandemNeedsAttention: true)
    case .healthAccess:
      return Self(title: String(localized: "Apple Health access is off"),
                  lines: [String(localized: "Allow PumpSync to write to Apple Health, then sync again.")]
                    + [lastUpdated].compactMap { $0 },
                  tone: .failure, action: .reviewHealth)
    case .rateLimited:
      let wait = if let until = failure.retryAfter, until > now {
        String(localized: "Tandem is limiting requests. Try again after \(until.formatted(date: .omitted, time: .shortened)).")
      } else {
        String(localized: "Tandem is limiting requests. Tap Sync now to try again.")
      }
      return Self(title: String(localized: "Tandem is busy"), lines: [wait] + [lastUpdated].compactMap { $0 },
                  tone: .failure, tandemNeedsAttention: true)
    case .other:
      return Self(title: String(localized: "Sync didn’t finish"),
                  lines: [failure.message] + [lastUpdated].compactMap { $0 }, tone: .failure)
    }
  }

  private static func stale(lastSuccess: Date, now: Date, calendar: Calendar) -> Self {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    formatter.formattingContext = .middleOfSentence
    let elapsed = formatter.localizedString(for: lastSuccess, relativeTo: now)
    let since = calendar.isDate(lastSuccess, inSameDayAs: now)
      ? lastSuccess.formatted(date: .omitted, time: .shortened)
      : lastSuccess.formatted(date: .abbreviated, time: .shortened)
    return Self(title: String(localized: "Last synced \(elapsed)"),
                lines: [String(localized: "Background sync hasn’t run since \(since). iOS decides when it runs; opening PumpSync also checks for new records.")],
                tone: .warning)
  }
}
