import SwiftUI

struct SyncHistorySections: View {
    let runs: [RecentSync]
    let calendar: Calendar
    let now: Date
    let showsPlaceholder: Bool
    @Binding var syncHistoryRange: SyncHistoryRange

    var body: some View {
        if showsPlaceholder {
            Section {
                EmptyHistory()
            } header: {
                historyTitle
            }
        } else {
            // Keep the range menu available when the selected period contains
            // only empty checks but another period has failures or skipped records.
            let visible = runs.filter { syncHistoryRange.includes($0.date, relativeTo: now, calendar: calendar) }
            historySections(visible, now: now)
        }
    }

    @ViewBuilder
    private func historySections(_ runs: [RecentSync], now: Date) -> some View {
        let days = RecentSyncDay.groups(for: runs, calendar: calendar)
        if days.isEmpty {
            Section {
                Text("No syncs in this period.")
                    .foregroundStyle(Color.secondaryText)
            } header: {
                historyHeader
            }
        }
        ForEach(days) { day in
            Section {
                ForEach(day.entries.enumerated(), id: \.element.id) { index, entry in
                    NavigationLink(value: SyncDestination.details(entry.newest.id)) {
                        RecentSyncRow(entry: entry)
                    }
                    .accessibilityIdentifier("RecentSyncRow\(day.firstRow + index)")
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    if day.id == days.first?.id { historyHeader }
                    Text(day.title(now: now, calendar: calendar))
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        }
    }

    private var historyTitle: some View {
        Text("History")
            .font(.title3.weight(.semibold))
            .foregroundStyle(Color.secondaryText)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("RecentSyncsHeading")
    }

    private var historyHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                historyTitle
                Spacer(minLength: 8)
                rangeMenu
            }
            VStack(alignment: .leading, spacing: 2) {
                historyTitle
                rangeMenu
            }
        }
        .textCase(nil)
        .padding(.bottom, 4)
    }

    private var rangeMenu: some View {
        Menu {
            Picker("Show history for", selection: $syncHistoryRange) {
                ForEach(SyncHistoryRange.allCases, id: \.self) { range in Text(range.title).tag(range) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(syncHistoryRange.title)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
        }
        .accessibilityLabel("Show history for")
        .accessibilityValue(Text(syncHistoryRange.title))
        .accessibilityIdentifier("HistoryRangeMenu")
    }
}

private struct RecentSyncRow: View {
    let entry: RecentSyncEntry
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ScaledMetric(relativeTo: .title3) private var iconWidth: CGFloat = 28

    var body: some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        HStack(alignment: .center, spacing: 12) {
            // At the largest sizes the result text conveys the same status. Let
            // it and the localized time use the space taken by the decorative icon.
            if dynamicTypeSize < .accessibility3 {
                Image(systemName: icon.name)
                    .font(.title3)
                    .foregroundStyle(icon.color)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
            }
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(Color.secondaryText)
                    }
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(time)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch entry {
        case .run(let run): run.summary
        case .quiet: String(localized: "No new records")
        }
    }

    private var subtitle: String? {
        switch entry {
        case .run(let run): return run.failureSummary ?? run.retrievalSummary
        case .quiet(_, _, let count):
            return String(AttributedString(localized: "^[\(count, format: .number) check](inflect: true)").inflected().characters)
        }
    }

    private var time: String {
        switch entry {
        case .run(let run):
            return run.date.formatted(date: .omitted, time: .shortened)
        case let .quiet(newest, oldest, _):
            guard oldest < newest.date else { return newest.date.formatted(date: .omitted, time: .shortened) }
            return (oldest..<newest.date).formatted(.interval.hour().minute())
        }
    }

    private var icon: (name: String, color: Color) {
        let run = entry.newest
        if case .quiet = entry { return ("minus.circle", .secondary) }
        switch run.outcome {
        case .completed:
            if (run.permissionSkipped ?? 0) > 0 { return ("exclamationmark.circle.fill", .statusWarning) }
            if (run.saved ?? 0) > 0 { return ("checkmark.circle.fill", .statusPositive) }
            return ("minus.circle", .secondary)
        case .failed, .interrupted, .blocked: return ("exclamationmark.triangle.fill", .statusNegative)
        case .skipped, .deferred: return ("clock", .secondary)
        case .canceled, .contextReplaced: return ("minus.circle", .secondary)
        }
    }
}

/// Shown until a sync saves records, in place of rows that would only say nothing was new.
private struct EmptyHistory: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "clock")
                .font(.title)
                .foregroundStyle(Color.secondaryText)
                .accessibilityHidden(true)
            Text("No records yet")
                .fontWeight(.semibold)
            Text("Each sync that saves records to Apple Health shows up here.")
                .font(.subheadline)
                .foregroundStyle(Color.secondaryText)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("EmptyHistory")
    }
}
