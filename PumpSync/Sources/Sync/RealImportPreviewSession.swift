import Foundation

enum PreviewPreparationError: Error {
    case signInRequired, signInUnavailable, concentrationRequired

    var message: String {
        switch self {
        case .signInRequired: String(localized: "Validate your Tandem account in Settings to inspect records.")
        case .signInUnavailable: String(localized: "The saved sign-in is unavailable. Check your Tandem account in Settings.")
        case .concentrationRequired: String(localized: "Choose Insulin concentration in Settings before viewing records.")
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

    private func prepareRequest() async throws -> ImportPreviewController.Input {
        guard let credentials = try? await credentialStore.load() else { throw signInIssue }
        try Task.checkCancellation()
        let now = Date()
        // Preview may use a cursor only when its durable owner matches. It does
        // not mutate live sync metadata while inspecting replacement credentials.
        let owner = credentialStore.accountId.map { TandemSyncOwner(accountId: $0) }
        let metadata = metadataStore.metadata
        let sameOwner = owner != nil && metadata.owner == owner
        let replacingAccount = metadata.owner != nil && !sameOwner
        guard let concentration = replacingAccount ? .u100 : concentrationStore.concentration else {
            throw PreviewPreparationError.concentrationRequired
        }
        let range = replacingAccount ? InitialImportRange.default : metadata.initialImportRange
        let minimum = (sameOwner ? metadata.syncWatermark : nil) ?? range.minimumDate(relativeTo: now)
        let request = TandemSyncRequest(tandem: credentials, minDate: minimum, maxDate: now,
                                        timeZoneIdentifier: TimeZone.current.identifier)
        return (request, concentration)
    }
}
