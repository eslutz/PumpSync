import SwiftUI
import Accessibility

struct DiagnosticsLogView: View {
  @Environment(AppServices.self) private var services
  @Environment(\.calendar) private var calendar
  let destination: DiagnosticsLogDestination
  @State private var copyRequested = false
  @State private var confirmsClear = false
  @State private var copied = false

  private var content: DiagnosticsLogExport {
    switch destination {
    case .appEvents: .events(services.visibleDiagnosticEvents)
    case .devicePerformance: .performance(services.nativeDiagnosticsStore.visibleEntries)
    }
  }

  var body: some View {
    let log = content
    let ids = log.ids
    // A disconnect hides prior-account events without taking away the
    // person's ability to delete those retained entries from the device.
    let hasRetainedEntries = destination == .appEvents
      ? !services.diagnosticsLogStore.entries.isEmpty : !services.nativeDiagnosticsStore.entries.isEmpty
    let unavailable = destination == .devicePerformance ? services.nativeDiagnosticsStore.storageMessage : nil
    let loading = destination == .devicePerformance && services.nativeDiagnosticsStore.isLoading
    List {
      if loading {
        ProgressView("Loading reports…")
          .frame(maxWidth: .infinity, minHeight: 44)
          .listRowBackground(Color.clear)
      } else if let unavailable {
        ContentUnavailableView("Reports unavailable", systemImage: "exclamationmark.triangle", description: Text(unavailable))
      } else if ids.isEmpty {
        ContentUnavailableView {
          if destination == .appEvents, hasRetainedEntries {
            Label("No events for this account", systemImage: destination.systemImage)
          } else {
            Label(destination == .appEvents ? "No app events" : "No performance reports", systemImage: destination.systemImage)
          }
        } description: {
          if destination == .appEvents, hasRetainedEntries {
            Text("Sync events appear here for the current account. You can clear all retained events in Log actions.")
          } else if destination == .appEvents {
            Text("App events will appear here as PumpSync runs.")
          } else {
            Text("iOS delivers performance reports periodically. A new installation may not have one yet.")
          }
        }
        .accessibilityIdentifier("EmptyDiagnosticsLog")
      } else if case .events(let entries) = log {
        ForEach(DiagnosticEventDay.days(from: entries, calendar: calendar)) { day in
          Section(day.id.formatted(date: .abbreviated, time: .omitted)) {
            ForEach(day.groups) { group in
              NavigationLink { DiagnosticEventDetailView(group: group) } label: {
                DiagnosticEventRow(group: group)
              }
            }
          }
        }
      } else if case .performance(let entries) = log {
        ForEach(entries) { entry in
          NavigationLink {
            DiagnosticDetailView(title: entry.title, text: DiagnosticPresentation.export(entry), report: entry.report,
                                 appVersion: "\(entry.appVersion) (\(entry.buildNumber))", timestamp: entry.timestamp)
          } label: {
            PerformanceReportRow(entry: entry)
          }
        }
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle(destination == .appEvents ? "App event log" : "Performance")
    .navigationBarTitleDisplayMode(.inline)
    .accessibilityIdentifier(destination.rawValue + "LogScreen")
    .onChange(of: ids) { _, _ in
      copied = false
      copyRequested = false
    }
    .onDisappear { copyRequested = false }
    .task(id: copyRequested) {
      guard copyRequested else { return }
      defer { copyRequested = false }
      guard let text = try? await log.text(), !Task.isCancelled, copyRequested,
            ids == content.ids else { return }
      DiagnosticsClipboard.copy(text)
      copied = true
      let announcement = destination == .appEvents
        ? String(localized: "All app events copied") : String(localized: "All performance reports copied")
      AccessibilityNotification.Announcement(announcement).post()
    }
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu("Log actions", systemImage: "ellipsis") {
          Button(copied ? "Copied" : "Copy all", systemImage: copied ? "checkmark" : "doc.on.doc") {
            copyRequested = true
          }
          .accessibilityLabel(copied
            ? (destination == .appEvents ? "All app events copied" : "All performance reports copied")
            : (destination == .appEvents ? "Copy all app events" : "Copy all performance reports"))
          .accessibilityValue(copied ? "Copied" : "")
          .accessibilityIdentifier("CopyDiagnosticsLog")
          .disabled(ids.isEmpty || copyRequested || unavailable != nil)
          ShareLink(item: log, preview: SharePreview(Text(destination.title))) {
            Label("Share all", systemImage: "square.and.arrow.up")
          }
          .accessibilityIdentifier("ShareDiagnosticsLog")
          .disabled(ids.isEmpty || unavailable != nil)
          Button(destination.clearTitle, systemImage: "trash", role: .destructive) { confirmsClear = true }
            .accessibilityIdentifier("ClearDiagnosticsLog").disabled(!hasRetainedEntries || unavailable != nil)
        }.accessibilityIdentifier("DiagnosticsLogActions")
      }
    }
    .alert(destination.clearTitle + "?", isPresented: $confirmsClear) {
      Button(destination.clearTitle, role: .destructive, action: clear)
      Button("Cancel", role: .cancel) {}
    } message: {
      if destination == .appEvents {
        Text("This clears all app events on this device, including events from previous accounts. Sync history, sign-ins, performance reports, and Apple Health records remain.")
      } else {
        Text("This clears all performance reports on this device. Sync history, sign-ins, app events, and Apple Health records remain.")
      }
    }
  }

  private func clear() {
    if destination == .appEvents { services.diagnosticsLogStore.clear() }
    else { services.nativeDiagnosticsStore.clear() }
    copied = false
  }
}

enum DiagnosticsLogDestination: String, Identifiable {
  case appEvents, devicePerformance
  var id: String { rawValue }
  var title: String { self == .appEvents ? "App event log" : "Device performance diagnostics" }
  var systemImage: String { self == .appEvents ? "list.bullet.rectangle" : "waveform.path.ecg" }
  var clearTitle: String { self == .appEvents ? "Clear app events" : "Clear performance reports" }
}

private struct DiagnosticEventRow: View {
  let group: DiagnosticEventGroup

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(group.title).font(.headline)
      if let reason = group.latest.syncAttempt.flatMap(DiagnosticPresentation.reason) {
        Text(reason).font(.subheadline)
      } else if let summary = group.summary {
        Text(summary).font(.subheadline).lineLimit(2)
      }
      Text("\(group.timestamp.formatted(date: .omitted, time: .shortened)) · \(group.latest.source.title)")
        .font(.caption).foregroundStyle(Color.secondaryText)
    }
  }
}

private struct PerformanceReportRow: View {
  let entry: NativeDiagnosticEntry

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(entry.title).font(.headline)
      if let report = entry.report, let start = report.windowStart, let end = report.windowEnd {
        Text(start..<max(end, start.addingTimeInterval(1)), format: .interval.day().month(.abbreviated).hour().minute())
          .font(.subheadline)
      } else {
        Text(entry.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute()).font(.subheadline)
      }
      Text(entry.report == nil ? "Legacy report · full window unavailable" : entry.report?.measurements.isEmpty == true ? "See report data" : "App \(entry.appVersion) (\(entry.buildNumber))")
        .font(.caption).foregroundStyle(Color.secondaryText)
    }
  }
}
