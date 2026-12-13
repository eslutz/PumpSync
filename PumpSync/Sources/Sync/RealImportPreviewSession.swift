import Foundation

enum PreviewPreparationError: Error {
    case signInRequired, signInUnavailable, concentrationRequired, confirmationRequired

    var message: String {
        switch self {
        case .signInRequired: String(localized: "Validate your Tandem account in Settings to inspect records.")
        case .signInUnavailable: String(localized: "The saved sign-in is unavailable. Check your Tandem account in Settings.")
        case .concentrationRequired: String(localized: "Choose your insulin concentration in Settings before inspecting source data.")
        case .confirmationRequired: String(localized: "Confirm your insulin concentration on the Sync tab before inspecting source data.")
        }
    }
}

@MainActor
final class RealImportPreviewSession {
    let controller: ImportPreviewController
    private let context: () -> ImportSessionSnapshot?
    private let credentialStore: TandemCredentialStore
    private let metadataStore: SyncMetadataStore
    private let concentrationStore: InsulinConcentrationStore

    init(dataSource: any TandemDataSource, credentialStore: TandemCredentialStore, metadataStore: SyncMetadataStore, concentrationStore: InsulinConcentrationStore, diagnostics: DiagnosticsLogStore? = nil, previewSource: DataSourceMode = .tandemSource) {
        self.credentialStore = credentialStore
        self.metadataStore = metadataStore
        self.concentrationStore = concentrationStore
        let snapshot = { () -> ImportSessionSnapshot? in
            guard var context = credentialStore.currentImportSnapshot else { return nil }
            context.dataSourceMode = previewSource
            return context
        }
        context = snapshot
        controller = ImportPreviewController(dataSource: dataSource, diagnostics: diagnostics, currentContext: snapshot)
    }

    var currentContext: ImportSessionSnapshot? { context() }

    func loadIfNeeded() async {
        controller.validateSnapshot()
        if case .idle = controller.state { await load() }
    }

    func load() async {
        guard !Task.isCancelled else { return }
        guard let context = currentContext else {
            controller.fail(signInIssue.message)
            return
        }
        await controller.load(context: context, prepare: prepareRequest)
    }

    private var signInIssue: PreviewPreparationError {
        credentialStore.ownershipAvailable ? .signInRequired : .signInUnavailable
    }

    /// Only a previous successful import for this account can establish the legacy
    /// default. During setup, even the standard value requires confirmation.
    static func inspectionConcentration(for credentials: TandemCredentialStore, metadata: SyncMetadata,
                                        store: InsulinConcentrationStore) throws(PreviewPreparationError) -> InsulinConcentration {
        guard let account = credentials.currentImportSnapshot?.accountId else {
            throw credentials.ownershipAvailable ? .signInRequired : .signInUnavailable
        }
        guard metadata.owner?.accountId == account else { throw .confirmationRequired }
        guard let concentration = store.concentration else { throw .concentrationRequired }
        guard metadata.lastSuccessfulSyncAt != nil || store.isConfirmed else { throw .confirmationRequired }
        return concentration
    }

    private func prepareRequest() async throws -> ImportPreviewController.Input {
        guard let credentials = try? await credentialStore.load() else { throw signInIssue }
        try Task.checkCancellation()
        // Recheck after the Keychain read. Inspection never reconciles owners
        // or changes the cursor, history range or concentration.
        let metadata = metadataStore.metadata
        let concentration = try Self.inspectionConcentration(for: credentialStore, metadata: metadata, store: concentrationStore)
        let now = Date()
        // A sync may have received a deadline before the app relaunched.
        // Read it only after checking account ownership. Do not mutate history.
        if let deadline = metadata.lastRetryAfter, deadline > now {
            throw DirectTandemError.rateLimited(retryAfter: deadline)
        }
        let minimum = metadata.syncWatermark ?? metadata.initialImportRange.minimumDate(relativeTo: now)
        let request = TandemSyncRequest(tandem: credentials, minDate: minimum, maxDate: now,
                                        timeZoneIdentifier: TimeZone.current.identifier)
        return (request, concentration)
    }
}
