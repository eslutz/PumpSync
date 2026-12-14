import XCTest
@testable import PumpSync

@MainActor
final class ProtectedAppRecordsTests: XCTestCase {
    private let choice = "insulinConcentration"
    private let metadata = "sync-metadata"
    private let log = "diagnostics-log"

    func testExistingAccountChoiceHistoryActiveCheckpointAndEventsSurviveMigrationAndRelaunch() throws {
        let (defaults, keychain) = try isolatedStorage()
        defaults.set(true, forKey: "direct.install.present")
        let signIn = Data("synthetic existing account".utf8)
        try keychain.writeData(signIn, account: "tandem-source-credentials")
        let owner = TandemSyncOwner(accountId: UUID())
        let previous = SyncMetadataStore(defaults: defaults)
        let now = Date()
        previous.recordSuccess(sampleCount: 18, importedCount: 15, completedAt: now, watermark: now, owner: owner)
        let history = SyncAttemptStore(defaults: defaults)
        let done = UUID()
        let pending = UUID()
        let scope = previous.metadata.historyScopeID
        history.begin(operationID: done, trigger: .manual, historyScopeID: scope)
        history.finish(operationID: done, outcome: .completed, reason: .completed)
        history.begin(operationID: pending, trigger: .background, historyScopeID: scope)
        let concentration = InsulinConcentrationStore(defaults: defaults)
        concentration.confirm(.u500)
        concentration.requireReviewIfSaved()
        DiagnosticsLogStore(defaults: defaults) { scope }.record(source: .sync, title: "Synthetic event")

        let records = try open(defaults, keychain)
        XCTAssertEqual(try keychain.readData(account: "tandem-source-credentials"), signIn)
        let sealed = try AppRecordKey.allCases.map(\.protectedName).map { field in
            try XCTUnwrap(defaults.dictionary(forKey: field) as? [String: Data])
        }
        XCTAssertEqual(sealed.count, 6)
        XCTAssertEqual(Set(sealed.compactMap { $0["sealed-v1"] }).count, 6)
        XCTAssertNil(defaults.string(forKey: choice))
        XCTAssertNil(defaults.data(forKey: metadata), "Older app versions must not infer completed setup")
        XCTAssertNil(defaults.data(forKey: log))
        let bytes = try PropertyListSerialization.data(fromPropertyList: sealed, format: .binary, options: 0)
        for sensitive in ["Synthetic event", "u500", owner.accountId.uuidString, scope.uuidString] {
            XCTAssertNil(bytes.range(of: Data(sensitive.utf8)))
        }
        XCTAssertEqual(records.object(forKey: .concentration) as? String, "u500")
        let settings = InsulinConcentrationStore(defaults: records, hasPreviousSync: true)
        XCTAssertNil(settings.concentration)
        XCTAssertTrue(settings.needsAccountReview)
        let reopened = try open(defaults, keychain, unlocked: false)
        XCTAssertEqual(AppRecordKey.allCases.map(\.protectedName).compactMap { defaults.dictionary(forKey: $0) as? [String: Data] }, sealed)
        XCTAssertEqual(SyncMetadataStore(defaults: reopened).metadata, previous.metadata)
        XCTAssertEqual(DiagnosticsLogStore(defaults: reopened).entries.map(\.title), ["Synthetic event"])
        let restored = SyncAttemptStore(defaults: reopened)
        XCTAssertEqual(restored.history.first { $0.operationID == done }?.outcome, .completed)
        XCTAssertEqual(restored.history.first { $0.operationID == pending }?.outcome, .interrupted)
        XCTAssertNil(defaults.object(forKey: AppRecordKey.active.protectedName))
        let checked = InsulinConcentrationStore(defaults: reopened, hasPreviousSync: true)
        XCTAssertNil(checked.concentration)
        checked.confirm(.u200)
        let next = try open(defaults, keychain)
        XCTAssertEqual(InsulinConcentrationStore(defaults: next, hasPreviousSync: true).concentration, .u200)
        XCTAssertNil(defaults.object(forKey: AppRecordKey.accountReview.protectedName))
        XCTAssertNil(defaults.string(forKey: choice))
    }

    func testOpeningAnOlderBuildCannotResetTheCurrentAccountOrOverwriteProtectedHistory() throws {
        let (defaults, keychain) = try isolatedStorage()
        let records = try open(defaults, keychain)
        let history = SyncMetadataStore(defaults: records)
        let owner = TandemSyncOwner(accountId: UUID())
        history.recordSuccess(sampleCount: 5, importedCount: 3, completedAt: .now, watermark: .now, owner: owner)
        let settings = InsulinConcentrationStore(defaults: records)
        settings.confirm(.u500)
        let original = history.metadata
        // Earlier builds create empty metadata and log a startup event even
        // before the user taps anything.
        let old = SyncMetadataStore(defaults: defaults)
        old.reconcileOwner(owner)
        XCTAssertNil(old.metadata.lastSuccessfulSyncAt)
        XCTAssertFalse(InsulinConcentrationStore(defaults: defaults).isConfirmed)
        DiagnosticsLogStore(defaults: defaults).record(source: .sync, title: "Legacy startup")
        let restored = try open(defaults, keychain)
        XCTAssertEqual(SyncMetadataStore(defaults: restored).metadata, original)
        XCTAssertEqual(InsulinConcentrationStore(defaults: restored).concentration, .u500)
        XCTAssertNil(defaults.object(forKey: metadata))
        XCTAssertNil(defaults.object(forKey: log))
    }

    func testConflictingDowngradeChoiceOrImportIsNotAdoptedAndPreservesBothCopies() throws {
        let (defaults, keychain) = try isolatedStorage()
        let records = try open(defaults, keychain)
        records.set("u500", forKey: .concentration)
        let owner = TandemSyncOwner(accountId: UUID())
        let current = SyncMetadataStore(defaults: records)
        current.recordSuccess(sampleCount: 3, importedCount: 2, completedAt: .now, watermark: .now, owner: owner)
        let before = current.metadata
        defaults.set("u100", forKey: choice)
        XCTAssertThrowsError(try open(defaults, keychain))
        XCTAssertEqual(defaults.string(forKey: choice), "u100")
        XCTAssertEqual(records.object(forKey: .concentration) as? String, "u500")
        defaults.removeObject(forKey: choice)
        let legacy = SyncMetadataStore(defaults: defaults)
        legacy.recordSuccess(sampleCount: 6, importedCount: 4, completedAt: .now, watermark: .now, owner: owner)
        XCTAssertThrowsError(try open(defaults, keychain))
        XCTAssertEqual(SyncMetadataStore(defaults: defaults).metadata.lastImportedCount, 4)
        XCTAssertEqual(SyncMetadataStore(defaults: records).metadata, before)
    }

    func testMixedMigrationResumesWithoutChangingAlreadyProtectedFields() throws {
        let (defaults, keychain) = try isolatedStorage()
        let records = try open(defaults, keychain)
        records.set(Data("existing".utf8), forKey: .metadata)
        let before = try XCTUnwrap(defaults.dictionary(forKey: AppRecordKey.metadata.protectedName) as? [String: Data])
        defaults.removeObject(forKey: "private-app-records-protected-v1")
        defaults.set("u200", forKey: choice)
        defaults.set(Data("events".utf8), forKey: log)
        let restored = try open(defaults, keychain)
        XCTAssertEqual(defaults.dictionary(forKey: AppRecordKey.metadata.protectedName) as? [String: Data], before)
        XCTAssertEqual(restored.object(forKey: .concentration) as? String, "u200")
        XCTAssertEqual(restored.data(forKey: .events), Data("events".utf8))
        XCTAssertNil(defaults.string(forKey: choice))
        XCTAssertNil(defaults.data(forKey: log))
    }

    func testInterruptedMigrationRemovesOnlyIdenticalPlaintextCopies() throws {
        let (defaults, keychain) = try isolatedStorage()
        let records = try open(defaults, keychain)
        records.set("u500", forKey: .concentration)
        records.set(true, forKey: .accountReview)
        records.set(Data([1, 2]), forKey: .metadata)
        let keys: [AppRecordKey] = [.concentration, .accountReview, .metadata]
        let before = try keys.map {
            try XCTUnwrap(defaults.dictionary(forKey: $0.protectedName) as? [String: Data])
        }
        defaults.removeObject(forKey: "private-app-records-protected-v1")
        defaults.set("u500", forKey: choice)
        defaults.set(true, forKey: AppRecordKey.accountReview.rawValue)
        defaults.set(Data([1, 2]), forKey: metadata)
        let restored = try open(defaults, keychain)
        XCTAssertEqual(restored.object(forKey: .concentration) as? String, "u500")
        XCTAssertEqual(restored.object(forKey: .accountReview) as? Bool, true)
        XCTAssertEqual(restored.data(forKey: .metadata), Data([1, 2]))
        for (key, box) in zip(keys, before) {
            XCTAssertNil(defaults.object(forKey: key.rawValue))
            XCTAssertEqual(defaults.dictionary(forKey: key.protectedName) as? [String: Data], box)
        }
    }

    func testInterruptedMigrationPreservesConflictingChoicesAndHistoryForRecovery() throws {
        let (defaults, keychain) = try isolatedStorage()
        let records = try open(defaults, keychain)
        records.set("u500", forKey: .concentration)
        records.set(Data([3]), forKey: .history)
        let original = try XCTUnwrap(defaults.dictionary(forKey: AppRecordKey.concentration.protectedName) as? [String: Data])
        // An older version may change settings after the protected copy is
        // written, but before migration removes the plaintext and marks success.
        let marker = "private-app-records-protected-v1"
        defaults.removeObject(forKey: marker)
        defaults.set("u100", forKey: choice)
        defaults.set(Data([7]), forKey: metadata)
        XCTAssertThrowsError(try open(defaults, keychain))
        XCTAssertEqual(defaults.string(forKey: choice), "u100")
        XCTAssertEqual(defaults.dictionary(forKey: AppRecordKey.concentration.protectedName) as? [String: Data], original)
        XCTAssertNil(defaults.object(forKey: marker))
        XCTAssertEqual(defaults.data(forKey: metadata), Data([7]))
        XCTAssertNil(defaults.object(forKey: AppRecordKey.metadata.protectedName))

        defaults.set("u500", forKey: choice)
        defaults.set(Data([4]), forKey: AppRecordKey.history.rawValue)
        XCTAssertThrowsError(try open(defaults, keychain))
        XCTAssertEqual(defaults.string(forKey: choice), "u500")
        XCTAssertEqual(defaults.data(forKey: AppRecordKey.history.rawValue), Data([4]))
        XCTAssertEqual(records.data(forKey: .history), Data([3]))
        XCTAssertNil(defaults.object(forKey: marker))
    }

    func testMalformedOrUnknownEnvelopePreservesEveryOtherFieldDuringMigration() throws {
        let (defaults, keychain) = try isolatedStorage()
        _ = try open(defaults, keychain)
        defaults.removeObject(forKey: "private-app-records-protected-v1")
        defaults.set("u500", forKey: choice)
        defaults.set(Data("before".utf8), forKey: metadata)
        for box in [["sealed-v2": Data([0])], ["sealed-v1": Data([1, 2])]] {
            defaults.set(box, forKey: AppRecordKey.events.protectedName)
            XCTAssertThrowsError(try open(defaults, keychain))
            XCTAssertEqual(defaults.string(forKey: choice), "u500")
            XCTAssertEqual(defaults.data(forKey: metadata), Data("before".utf8))
            XCTAssertEqual(defaults.dictionary(forKey: AppRecordKey.events.protectedName) as? [String: Data], box)
            XCTAssertNil(defaults.object(forKey: "private-app-records-protected-v1"))
        }
    }

    func testMissingWrongOrTruncatedKeyIsNeverSilentlyReplaced() throws {
        let (defaults, keychain) = try isolatedStorage()
        let records = try open(defaults, keychain)
        records.set("u500", forKey: .concentration)
        let saved = try XCTUnwrap(defaults.dictionary(forKey: AppRecordKey.concentration.protectedName) as? [String: Data])
        let account = ProtectedAppRecords.keyAccount
        let correct = try XCTUnwrap(keychain.readData(account: account))
        XCTAssertEqual(correct.count, 32)
        try keychain.delete(account: account)
        XCTAssertThrowsError(try open(defaults, keychain))
        XCTAssertNil(try keychain.readData(account: account))
        for invalid in [Data([42]), Data(correct.map { $0 ^ 1 })] {
            try keychain.writeData(invalid, account: account)
            XCTAssertThrowsError(try open(defaults, keychain))
            XCTAssertEqual(try keychain.readData(account: account), invalid)
            XCTAssertEqual(defaults.dictionary(forKey: AppRecordKey.concentration.protectedName) as? [String: Data], saved)
        }
        try keychain.writeData(correct, account: account)
        XCTAssertEqual(try open(defaults, keychain).object(forKey: .concentration) as? String, "u500")
    }

    func testSwappedModifiedAndPlaintextRecordsCannotBypassAuthentication() throws {
        let (defaults, keychain) = try isolatedStorage()
        let records = try open(defaults, keychain)
        records.set("u500", forKey: .concentration)
        records.set(Data("events".utf8), forKey: .events)
        let original = try XCTUnwrap(defaults.dictionary(forKey: AppRecordKey.concentration.protectedName) as? [String: Data])
        var bytes = try XCTUnwrap(original["sealed-v1"])
        bytes[bytes.count - 1] ^= 1
        let swapped = try XCTUnwrap(defaults.dictionary(forKey: AppRecordKey.events.protectedName))
        for replacement in [swapped, ["sealed-v1": bytes], "u100"] as [Any] {
            defaults.set(replacement, forKey: AppRecordKey.concentration.protectedName)
            XCTAssertThrowsError(try open(defaults, keychain))
        }
        let settings = InsulinConcentrationStore(defaults: records)
        XCTAssertFalse(records.isAvailable)
        XCTAssertNil(settings.concentration)
        settings.confirm(.u100)
        records.removeObject(forKey: .events)
        XCTAssertNil(settings.concentration)
        XCTAssertEqual(defaults.dictionary(forKey: AppRecordKey.events.protectedName) as? [String: Data], swapped as? [String: Data])
        defaults.set(original, forKey: AppRecordKey.concentration.protectedName)
        XCTAssertEqual(try open(defaults, keychain).object(forKey: .concentration) as? String, "u500")
    }

    func testFailedSerializationStopsFurtherWritesWithoutLosingTheSavedChoice() throws {
        let (defaults, keychain) = try isolatedStorage()
        let records = try open(defaults, keychain)
        let settings = InsulinConcentrationStore(defaults: records)
        settings.confirm(.u200)
        records.set(NSNull(), forKey: .events)
        XCTAssertFalse(records.isAvailable)
        XCTAssertNil(settings.concentration)
        settings.confirm(.u100)
        XCTAssertNil(defaults.object(forKey: AppRecordKey.events.protectedName))
        XCTAssertEqual(try open(defaults, keychain).object(forKey: .concentration) as? String, "u200")
    }

    func testMissingInstallMarkerWithOriginalSetupPreservesSettingsAndSignIn() throws {
        let (defaults, keychain) = try isolatedStorage()
        let signIn = Data("synthetic existing account".utf8)
        try keychain.writeData(signIn, account: "tandem-source-credentials")
        defaults.set("u500", forKey: choice)

        XCTAssertThrowsError(try open(defaults, keychain)) { error in
            XCTAssertTrue(error is ProtectedAppRecords.Failure)
        }
        XCTAssertNil(defaults.object(forKey: "direct.install.present"))
        XCTAssertEqual(try keychain.readData(account: "tandem-source-credentials"), signIn)
        XCTAssertNil(try keychain.readData(account: ProtectedAppRecords.keyAccount))
        XCTAssertEqual(defaults.string(forKey: choice), "u500")
    }

    func testMissingInstallMarkerWithOnlyDuplicateHistoryCannotEraseItsKey() async throws {
        let (defaults, keychain) = try isolatedStorage()
        let ledger = ImportedSampleLedger(keychain: keychain, suiteName: keychain.service)
        let timestamp = Date()
        let record = SampleDTO(
            externalId: "fixture", type: "insulin.bolus", value: 1, unit: "IU",
            startAt: timestamp, endAt: timestamp, metadata: [:], source: SourceDTO(deviceId: "fixture", eventIds: ["1"])
        )
        try await ledger.recordImported([record])
        let account = "imported-sample-ledger-hmac-key"
        let original = try XCTUnwrap(keychain.readData(account: account))
        XCTAssertThrowsError(try open(defaults, keychain))
        XCTAssertEqual(try keychain.readData(account: account), original)
        XCTAssertNil(defaults.object(forKey: "direct.install.present"))
        let reopened = ImportedSampleLedger(keychain: keychain, suiteName: keychain.service)
        let unseen = try await reopened.filterUnseen([record])
        XCTAssertTrue(unseen.isEmpty)
    }

    func testLockedFirstLaunchAndMissingInstallMarkerDoNotEraseKeys() throws {
        let (defaults, keychain) = try isolatedStorage()
        let otherAccount = "synthetic"
        try keychain.writeData(Data([8]), account: otherAccount)
        XCTAssertThrowsError(try open(defaults, keychain, unlocked: false))
        XCTAssertNil(try keychain.readData(account: ProtectedAppRecords.keyAccount))
        XCTAssertEqual(try keychain.readData(account: otherAccount), Data([8]))
        let records = try open(defaults, keychain)
        XCTAssertNil(try keychain.readData(account: otherAccount))
        records.set("u500", forKey: .concentration)
        let saved = try XCTUnwrap(keychain.readData(account: ProtectedAppRecords.keyAccount))
        defaults.removeObject(forKey: "direct.install.present")
        XCTAssertThrowsError(try open(defaults, keychain))
        XCTAssertEqual(try keychain.readData(account: ProtectedAppRecords.keyAccount), saved)
        XCTAssertNotNil(defaults.dictionary(forKey: AppRecordKey.concentration.protectedName))
    }

    func testMissingChoiceAfterPreviousSyncNeedsConfirmationWhileFreshSetupCanSuggestU100() throws {
        let (defaults, keychain) = try isolatedStorage()
        let records = try open(defaults, keychain)
        let fresh = InsulinConcentrationStore(defaults: records)
        XCTAssertEqual(fresh.setupSelection, .u100)
        XCTAssertNil(fresh.concentration)
        XCTAssertFalse(fresh.isConfirmed)
        fresh.confirm(.u500)
        defaults.removeObject(forKey: AppRecordKey.concentration.protectedName)
        let restored = InsulinConcentrationStore(defaults: try open(defaults, keychain), hasPreviousSync: true)
        XCTAssertTrue(restored.needsAccountReview)
        XCTAssertNil(restored.concentration)
        XCTAssertNil(restored.setupSelection)
        XCTAssertFalse(restored.isConfirmed)
        restored.confirm(.u100)
        XCTAssertTrue(InsulinConcentrationStore(defaults: try open(defaults, keychain), hasPreviousSync: true).isConfirmed)
    }

    private func open(_ defaults: UserDefaults, _ keychain: SecureKeychainStore,
                      unlocked: Bool = true) throws -> ProtectedAppRecords {
        try ProtectedAppRecords.prepare(defaults: defaults, keychain: keychain, protectedDataAvailable: unlocked)
    }

    private func isolatedStorage(for test: StaticString = #function) throws -> (UserDefaults, SecureKeychainStore) {
        let name = "dev.ericslutz.PumpSyncTests.records.\(test)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let keychain = SecureKeychainStore(service: name)
        defaults.removePersistentDomain(forName: name)
        try keychain.deleteAll()
        addTeardownBlock {
            UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
            try keychain.deleteAll()
        }
        return (defaults, keychain)
    }
}
