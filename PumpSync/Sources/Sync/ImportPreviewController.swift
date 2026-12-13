import Foundation
import Observation

@MainActor
@Observable
final class ImportPreviewController {
    enum State {
        case idle, loading, failed(String)
        // A retained preview has one timestamp and one interpretation of
        // the pump clock, even if the device changes zones before a retry.
        case ready(ImportPlan, loadedAt: Date, timeZone: TimeZone)
    }
    private(set) var state: State = .idle {
        didSet {
            let summary: String
            let preview: ImportPreviewDiagnostic
            switch state {
            case .idle:
                summary = "state=idle"
                preview = ImportPreviewDiagnostic(status: .idle)
            case .loading:
                summary = "state=loading"
                preview = ImportPreviewDiagnostic(status: .loading)
            case .ready(let plan, _, _):
                summary = "state=ready source=\(plan.context.dataSourceMode.rawValue) count=\(plan.downloadedRecordCount)"
                preview = ImportPreviewDiagnostic(status: .ready, source: plan.context.dataSourceMode, recordCount: plan.downloadedRecordCount)
            case .failed:
                summary = "state=failed reason=previewUnavailable"
                preview = ImportPreviewDiagnostic(status: .failed)
            }
            diagnostics?.record(source: .sync, title: "Import preview", message: "purpose=real \(summary)", importPreview: preview)
        }
    }
    private let diagnostics: DiagnosticsLogStore?
    private let dataSource: any TandemDataSource
    private var operationID = UUID()
    private var loadingContext: ImportSessionSnapshot?
    private var task: Task<Void, Never>?
    private let currentContext: () -> ImportSessionSnapshot?
    var loadedAt: Date? {
        guard case .ready(_, let date, _) = state else { return nil }
        return date
    }
    private(set) var isRefreshing = false
    private(set) var refreshError: String?

    var recordsNewestFirst: ReversedCollection<[PlannedImportSample]> {
        guard case .ready(let plan, _, _) = state else { return [].reversed() }
        return plan.samples.reversed()
    }

    init(dataSource: any TandemDataSource, diagnostics: DiagnosticsLogStore? = nil, currentContext: @escaping () -> ImportSessionSnapshot?) {
        self.diagnostics = diagnostics
        self.dataSource = dataSource
        self.currentContext = currentContext
    }

    typealias Input = (request: TandemSyncRequest, concentration: InsulinConcentration)

    /// The same cancellation and identity checks protect the Keychain read,
    /// the network request and the resulting preview.
    func load(context: ImportSessionSnapshot, prepare: @escaping @MainActor () async throws -> Input) async {
        guard !Task.isCancelled else { return }
        suspend()
        if case .ready(let plan, _, _) = state, plan.context == context, context == currentContext() {
            isRefreshing = true
        } else {
            state = .loading
        }
        loadingContext = context
        refreshError = nil
        let id = operationID
        let task = Task { @MainActor in
            do {
                guard canContinue(id, context: context) else { return }
                let (request, concentration) = try await prepare()
                guard canContinue(id, context: context) else { return }
                guard let zone = request.reportTimeZone else { throw DirectTandemError.invalidWindow }
                let response = try await dataSource.load(request)
                guard canContinue(id, context: context) else { return }
                let plan = try await ImportPlanner.prepare(response: response, context: context, concentration: concentration)
                guard canContinue(id, context: context) else { return }
                state = .ready(plan, loadedAt: Date(), timeZone: zone)
            } catch {
                guard canContinue(id, context: context) else { return }
                handleLoadFailure(error)
            }
        }
        self.task = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if id == operationID {
            self.task = nil
            loadingContext = nil
            isRefreshing = false
            // Parent cancellation can finish without a view lifecycle callback.
            if case .loading = state { state = .idle }
        }
    }

    private func handleLoadFailure(_ error: Error) {
        if let issue = error as? PreviewPreparationError {
            fail(issue.message)
        } else if error is HealthImportError {
            fail("Tandem returned records that could not be verified.")
        } else {
            let provider = error as? DirectTandemError
            let message = provider?.localizedDescription ?? "Records could not be loaded. Try again."
            // A temporary outage can leave the last successful download visible.
            // Access denial invalidates the records already on screen.
            if case .ready = state, provider != .credentialsRejected, provider != .accessDenied {
                refreshError = message
            } else {
                fail(message)
            }
        }
    }

    private func canContinue(_ id: UUID, context: ImportSessionSnapshot) -> Bool {
        guard !Task.isCancelled, id == operationID else { return false }
        guard context == currentContext() else {
            fail("Your Tandem account changed. Load the records again.")
            return false
        }
        return true
    }

    func fail(_ message: String) {
        clearSnapshot()
        state = .failed(message)
    }

    func cancel() {
        clearSnapshot()
        if case .idle = state { return }
        state = .idle
    }

    private func clearSnapshot() {
        suspend()
        refreshError = nil
    }

    /// Stop unfinished work without discarding a completed in-memory snapshot.
    func suspend() {
        operationID = UUID()
        loadingContext = nil
        task?.cancel()
        task = nil
        isRefreshing = false
        if case .loading = state { state = .idle }
    }

    func validateSnapshot() {
        let expected: ImportSessionSnapshot?
        if case .ready(let plan, _, _) = state { expected = plan.context } else { expected = loadingContext }
        if let expected, expected != currentContext() {
            fail("Your Tandem account changed. Load the records again.")
        }
    }
}
