import SwiftUI

struct ImportPreviewView: View {
    let controller: ImportPreviewController
    let retry: () async -> Void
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
            Section {
                switch controller.state {
                case .idle:
                    Text("Load records from your connected Tandem account to inspect them here.")
                    Button("Load records") { refreshID = UUID() }
                case .loading:
                    ProgressView("Loading records from Tandem…")
                    Button("Cancel") { controller.cancel() }
                case .failed(let message):
                    Text(message)
                    Button("Try again") { refreshID = UUID() }
                case .ready(let plan):
                    summary(plan)
                }
            } footer: {
                Text("Viewing or refreshing these records doesn’t change Apple Health.")
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("PreviewSafetyNotice")
            }

            if case .ready(let plan) = controller.state {
                Section {
                    LabeledContent("Start") {
                        Text(plan.effectiveMinDate, format: .dateTime.year().month(.abbreviated).day().hour().minute())
                            .foregroundStyle(.primary)
                    }
                    LabeledContent("End") {
                        Text(plan.effectiveMaxDate, format: .dateTime.year().month(.abbreviated).day().hour().minute())
                            .foregroundStyle(.primary)
                    }
                    LabeledContent("Time zone") {
                        Text(TimeZone.current.identifier).foregroundStyle(.primary)
                    }
                } header: {
                    SectionHeader("Time range")
                }
                .textCase(nil)
            }

            if case .ready(let plan) = controller.state, !plan.samples.isEmpty {
                Section {
                    ForEach(controller.recordsNewestFirst.enumerated(), id: \.element.id) { index, sample in
                        ImportPreviewRecordRow(
                            sample: sample,
                            concentration: plan.concentration,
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
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func summary(_ plan: ImportPlan) -> some View {
        if plan.samples.isEmpty {
            Text("No records in this time range").font(.headline)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("^[\(plan.samples.count) record](inflect: true)")
                    .font(.headline)
                if let loadedAt = controller.loadedAt {
                    Text("Loaded \(loadedAt.formatted(date: .abbreviated, time: .shortened))")
                }
                Text("Insulin equivalents: \(plan.concentration.title)")
            }
            .font(.subheadline)
        }

        if controller.isRefreshing {
            ProgressView("Refreshing records…")
            Button("Cancel refresh") { controller.suspend() }
        } else if let error = controller.refreshError {
            Text("\(error) Showing the records loaded earlier.")
        }
    }
}

private struct ImportPreviewRecordRow: View {
    let sample: PlannedImportSample
    let concentration: InsulinConcentration
    @Binding var isExpanded: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                if isInsulin {
                    Text("Apple Health equivalent: \(sample.convertedValue.formatted()) IU")
                    Text("Calculated using \(concentration.title) (\(concentration.healthMultiplierFactor)× pump-reported amount).")
                }
                Text("Source: \(sample.original.source.deviceId)")
                Text("Start: \(sample.original.startAt.formatted())")
                Text("End: \(sample.original.endAt.formatted())")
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
        let start = sample.original.startAt.formatted(date: .abbreviated, time: .shortened)
        guard sample.original.type == "insulin.basal" else { return start }
        let sameDay = Calendar.current.isDate(sample.original.startAt, inSameDayAs: sample.original.endAt)
        let end = sample.original.endAt.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
        return "\(start) – \(end)"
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
