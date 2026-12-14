import SwiftUI

struct ImportPreviewView: View {
    let controller: ImportPreviewController
    let retry: () async -> Void
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase
    @State private var expandedRecords: Set<String> = []
    @State private var refreshID: UUID?

    var body: some View {
        Group {
            if scenePhase == .active {
                records
            } else {
                Color("SourcePrivacyBackground")
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
        }
        .navigationTitle("Source data")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if scenePhase == .active, case .ready = controller.state {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Refresh records", systemImage: "arrow.clockwise") {
                        refreshID = UUID()
                    }
                    .labelStyle(.iconOnly)
                    .disabled(controller.isRefreshing)
                }
            }
        }
        .task(id: refreshID) {
            guard let id = refreshID, scenePhase == .active, !Task.isCancelled else { return }
            await retry()
            if refreshID == id { refreshID = nil }
        }
        .onDisappear { stopLoading() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { controller.validateSnapshot() } else { stopLoading() }
        }
        .onChange(of: controller.loadedAt) { _, loadedAt in
            if loadedAt == nil {
                expandedRecords.removeAll()
            } else if !expandedRecords.isEmpty {
                expandedRecords.formIntersection(controller.recordsNewestFirst.lazy.map(\.id))
            }
        }
    }

    private func stopLoading() {
        refreshID = nil
        controller.suspend()
    }

    private var records: some View {
        List {
            switch controller.state {
            case .idle:
                status {
                    Text("Load records from your connected Tandem account to inspect them here.")
                    Button("Load records") { refreshID = UUID() }
                }
            case .loading:
                status {
                    SourceProgressRow("Loading records from Tandem…")
                    Button("Cancel") { controller.cancel() }
                }
            case .failed(let message):
                status {
                    Text(message)
                    Button("Try again") { refreshID = UUID() }
                }
            case let .ready(plan, loadedAt, zone):
                // Plans are oldest first. A closed basal interval can begin
                // before the requested range and span a clock change.
                let first = plan.samples.first?.original.startAt ?? plan.effectiveMinDate
                let time = SourceTimePresentation(timeZone: zone, calendar: calendar, locale: locale,
                                                  start: min(first, plan.effectiveMinDate), end: plan.effectiveMaxDate)
                status { summary(plan, loadedAt: loadedAt, time: time) }
                timeRange(plan, zone: zone, time: time)
                if !plan.samples.isEmpty {
                    recordRows(plan, time: time)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func status<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        Section { content() } footer: {
            Text("Viewing or refreshing these records doesn’t change Apple Health.")
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("PreviewSafetyNotice")
        }
    }

    private func timeRange(_ plan: ImportPlan, zone: TimeZone, time: SourceTimePresentation) -> some View {
        Section {
            LabeledContent("Start") {
                Text(plan.effectiveMinDate.formatted(time.timestamp)).foregroundStyle(.primary)
            }
            LabeledContent("End") {
                Text(plan.effectiveMaxDate.formatted(time.timestamp)).foregroundStyle(.primary)
            }
            LabeledContent("Time zone") {
                Text(zone.identifier).foregroundStyle(.primary)
            }
        } header: {
            SectionHeader("Time range")
        }
        .textCase(nil)
    }

    private func recordRows(_ plan: ImportPlan, time: SourceTimePresentation) -> some View {
        Section {
            ForEach(controller.recordsNewestFirst.enumerated(), id: \.element.id) { index, sample in
                ImportPreviewRecordRow(
                    sample: sample, concentration: plan.concentration, time: time,
                    isExpanded: Binding(
                        get: { expandedRecords.contains(sample.id) },
                        set: { expanded in
                            if expanded { expandedRecords.insert(sample.id) }
                            else { expandedRecords.remove(sample.id) }
                        }
                    )
                )
                .accessibilityIdentifier("InspectionRecord-\(index)")
            }
        } header: {
            SectionHeader(plan.samples.count > 1 ? "Records · newest first" : "Records")
        }
    }

    @ViewBuilder
    private func summary(_ plan: ImportPlan, loadedAt: Date, time: SourceTimePresentation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if plan.samples.isEmpty {
                Text("No records in this time range").font(.headline)
            } else {
                Text("^[\(plan.samples.count) record](inflect: true)")
                    .font(.headline)
            }
            Text("Loaded \(loadedAt.formatted(time.timestamp))")
                .accessibilityIdentifier("PreviewLoadedAt")
            if !plan.samples.isEmpty {
                Text("Insulin equivalents: \(plan.concentration.title)")
            }
        }
        .font(.subheadline)

        if controller.isRefreshing {
            SourceProgressRow("Refreshing records…")
            Button("Cancel refresh") { controller.suspend() }
        } else if let error = controller.refreshError {
            Text("\(error) Showing the last successful download.")
        }
    }
}

private struct SourceProgressRow: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        HStack(spacing: 12) {
            ProgressView().accessibilityHidden(true)
            Text(title)
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ImportPreviewRecordRow: View {
    let sample: PlannedImportSample
    let concentration: InsulinConcentration
    let time: SourceTimePresentation
    @Binding var isExpanded: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                if isInsulin {
                    Text("Apple Health equivalent: \(sample.convertedValue.formatted()) IU")
                    Text("Calculated using \(concentration.title) (\(concentration.healthMultiplierFactor)× pump-reported amount).")
                }
                Text("Source: \(sample.original.source.deviceId)")
                let start = sample.original.startAt
                let end = sample.original.endAt
                if start == end {
                    Text("Time: \(start.formatted(time.detail))")
                } else {
                    let style = time.detailStyle(from: start, to: end)
                    Text("Start: \(start.formatted(style))")
                    Text("End: \(end.formatted(style))")
                }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if isInsulin {
                    Text("Pump-reported: \(sample.original.value.formatted()) units")
                } else {
                    Text("\(sample.original.value.formatted()) \(sample.original.unit)")
                }
                Text(timeRange).font(.subheadline).foregroundStyle(Color.secondaryText)
            }
            .foregroundStyle(Color.primary)
            .accessibilityElement(children: .combine)
        }
    }

    private var isInsulin: Bool { sample.original.type.hasPrefix("insulin.") }

    private var title: String {
        switch sample.original.type {
        case "insulin.bolus": "Bolus insulin"
        case "insulin.basal": "Basal insulin"
        default: "Carbohydrates"
        }
    }

    private var timeRange: String {
        let record = sample.original
        guard record.type == "insulin.basal" else { return record.startAt.formatted(time.timestamp) }
        return time.range(from: record.startAt, to: record.endAt)
    }
}

/// Build the formats once per preview in the zone used to read the pump's
/// wall clock. On a clock-change day, even one time such as 1:30 can repeat.
struct SourceTimePresentation {
    let timestamp: Date.FormatStyle
    let detail: Date.FormatStyle
    private let clock: Date.FormatStyle
    private let calendar: Calendar

    init(timeZone: TimeZone, calendar: Calendar, locale: Locale, start: Date, end: Date) {
        var local = calendar
        local.timeZone = timeZone
        self.calendar = local
        let first = local.startOfDay(for: start)
        let last = local.dateInterval(of: .day, for: end)?.end ?? end
        let showsOffset = timeZone.secondsFromGMT(for: first) != timeZone.secondsFromGMT(for: last)
        func style(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> Date.FormatStyle {
            let base = Date.FormatStyle(date: date, time: time, locale: locale, calendar: local, timeZone: timeZone)
            return showsOffset ? base.timeZone(.localizedGMT(.short)) : base
        }
        timestamp = style(date: .abbreviated, time: .shortened)
        detail = style(date: .abbreviated, time: .standard)
        clock = style(date: .omitted, time: .shortened)
    }

    func detailStyle(from start: Date, to end: Date, includingDate: Bool = true) -> Date.FormatStyle {
        let style = includingDate ? detail : clock.second(.twoDigits)
        if end > start, calendar.isDate(start, equalTo: end, toGranularity: .second) {
            return style.secondFraction(.fractional(3))
        }
        return style
    }

    func range(from start: Date, to end: Date) -> String {
        if end > start, calendar.isDate(start, equalTo: end, toGranularity: .minute) {
            let startStyle = detailStyle(from: start, to: end)
            let endStyle = detailStyle(from: start, to: end, includingDate: false)
            return "\(start.formatted(startStyle)) – \(end.formatted(endStyle))"
        }
        let endStyle = calendar.isDate(start, inSameDayAs: end) ? clock : timestamp
        return "\(start.formatted(timestamp)) – \(end.formatted(endStyle))"
    }
}

struct RealImportPreviewView: View {
    @State private var session: RealImportPreviewSession
    @Environment(\.scenePhase) private var scenePhase

    init(services: AppServices) {
        _session = State(initialValue: RealImportPreviewSession(
            dataSource: services.dataSource, credentialStore: services.credentialStore,
            metadataStore: services.syncMetadataStore, concentrationStore: services.insulinConcentrationStore,
            diagnostics: services.diagnosticsLogStore, previewSource: services.previewSource
        ))
    }

    var body: some View {
        ImportPreviewView(controller: session.controller, retry: session.load)
            .task(id: scenePhase) {
                guard scenePhase == .active, !Task.isCancelled else { return }
                await session.loadIfNeeded()
            }
            .onChange(of: session.currentContext) { _, _ in session.controller.validateSnapshot() }
    }
}
