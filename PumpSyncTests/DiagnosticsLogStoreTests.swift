import XCTest
@testable import PumpSync

@MainActor
final class DiagnosticsLogStoreTests: XCTestCase {
  func testOnlyTheCurrentHistoryScopeCanDisplayOrExportSyncAndPreviewCounts() async throws {
    let defaults = try isolatedDefaults()
    let metadata = SyncMetadataStore(defaults: defaults)
    metadata.reconcileOwner(TandemSyncOwner(accountId: UUID()))
    let previous = metadata.metadata
    let store = DiagnosticsLogStore(defaults: defaults) { metadata.metadata.historyScopeID }
    store.record(source: .credential, title: "Keychain status")
    store.record(source: .sync, title: "Import preview", message: "count=233",
                 importPreview: ImportPreviewDiagnostic(status: .ready, source: .tandemSource, recordCount: 233))
    store.record(source: .sync, title: "Sync completed", message: "Returned 153, imported 133.")
    metadata.reconcileOwner(TandemSyncOwner(accountId: UUID()))
    let old = SyncAttempt(operationID: UUID(), trigger: .manual, startedAt: .now, stage: .terminal,
                          outcome: .contextReplaced, historyScopeID: previous.historyScopeID)
    store.record(source: .sync, title: "Owned sync attempt", syncAttempt: old)
    store.record(source: .sync, title: "New sync", message: "Returned 8, imported 3.")
    let retained = DiagnosticsLogStore(defaults: defaults).entries
    let visible = retained.filter { $0.isVisible(in: metadata.metadata) }
    XCTAssertEqual(visible.map(\.title), ["New sync", "Keychain status"])
    XCTAssertEqual(retained.filter { $0.isVisible(in: nil) }.map(\.title), ["Keychain status"])
    XCTAssertEqual(retained.filter { $0.isVisible(in: previous) }.count, 4)
    let export = DiagnosticLogSnapshot.events(visible)
    let prepared = try await export.text()
    XCTAssertEqual(prepared.ids, visible.map(\.id))
    let text = prepared.value
    XCTAssertEqual(export.ids, visible.map(\.id))
    XCTAssertTrue(text.contains("Returned 8, imported 3."))
    for value in ["count=233", "Returned 153", old.operationID.uuidString, previous.historyScopeID.uuidString] {
      XCTAssertFalse(text.contains(value))
    }
  }

  func testOneUnreadableEventCannotPreventOtherEntriesFromBeingRedacted() throws {
    let defaults = try isolatedDefaults()
    let old = #"{"id":"11111111-1111-1111-1111-111111111111","timestamp":0,"source":"Sync","severity":"Info","title":"Old","message":"password=old-marker"}"#
    let invalid = #"{"id":"22222222-2222-2222-2222-222222222222","timestamp":1,"source":"Pump Credentials","severity":"Info","title":"Unreadable","historyScopeID":false,"message":"unknown-marker"}"#
    let recent = #"{"id":"33333333-3333-3333-3333-333333333333","timestamp":2,"source":"Sync","severity":"Info","title":"Recent","message":"password=recent-marker"}"#
    defaults.set(Data("[\(recent),\(invalid),\(old)]".utf8), forKey: "diagnostics-log")
    let log = DiagnosticsLogStore(defaults: defaults)
    XCTAssertEqual(log.entries.map(\.title), ["Recent", "Old"])
    XCTAssertFalse(log.entries.contains { $0.isVisible(in: nil) })
    XCTAssertTrue(log.entries.allSatisfy { $0.message == "password=[redacted-secret]" })
    let persisted = try XCTUnwrap(defaults.data(forKey: "diagnostics-log"))
    XCTAssertFalse(String(decoding: persisted, as: UTF8.self).contains("-marker"))
    XCTAssertEqual(DiagnosticsLogStore(defaults: defaults).entries, log.entries)
  }

  func testStructuredSyncLogKeepsOneCopyAndExportsTheSameDetailsAfterUpgrade() throws {
    let defaults = try isolatedDefaults()
    let diagnostics = DiagnosticsLogStore(defaults: defaults)
    let attempts = SyncAttemptStore(defaults: defaults, diagnostics: diagnostics)
    let operationID = UUID()
    attempts.begin(operationID: operationID, trigger: .manual)
    attempts.recordCounts(operationID: operationID, returned: 5, imported: 4, permissionSkipped: 1)
    attempts.finish(operationID: operationID, result: .completed)
    let current = try XCTUnwrap(diagnostics.entries.first)
    XCTAssertNil(current.message)
    let attempt = try XCTUnwrap(current.syncAttempt)
    let expected = DiagnosticPresentation.export(current)
    XCTAssertTrue(expected.contains("operation=\(operationID)"))
    XCTAssertTrue(expected.contains("returned=5 imported=4 permissionSkipped=1"))

    let original = try XCTUnwrap(defaults.data(forKey: "diagnostics-log"))
    var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [[String: Any]])
    legacy[0]["message"] = SyncAttemptStore.description(attempt) + " residual-private-text"
    defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: "diagnostics-log")
    let loaded = DiagnosticsLogStore(defaults: defaults)
    XCTAssertEqual(loaded.entries, diagnostics.entries)
    XCTAssertEqual(DiagnosticPresentation.export(try XCTUnwrap(loaded.entries.first)), expected)
    let saved = try XCTUnwrap(defaults.data(forKey: "diagnostics-log"))
    XCTAssertEqual(saved, original)
    XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("residual-private-text"))
  }

  func testLegacySyncAndPreviewCountsDoNotAcquireTheNextAccountsScope() {
    let linked = SyncMetadata(lastAttemptAt: nil, lastSuccessfulSyncAt: nil, lastSampleCount: 0,
                              lastImportedCount: 0, lastErrorMessage: nil, owner: TandemSyncOwner(accountId: UUID()))
    let entry = DiagnosticEntry(source: .sync, severity: .info, title: "Sync completed", message: "Returned 3, imported 2.")
    let preview = DiagnosticEntry(source: .sync, severity: .info, title: "Import preview",
                                  message: "purpose=real state=ready source=tandemSource count=233")
    XCTAssertFalse(entry.isVisible(in: linked))
    XCTAssertFalse(preview.isVisible(in: linked))
    let earlyFailure = SyncAttempt(operationID: UUID(), trigger: .background, startedAt: .now, stage: .validating,
                                   outcome: .blocked, reason: .credentials)
    XCTAssertFalse(earlyFailure.isVisible(in: linked))
    XCTAssertFalse(earlyFailure.isVisible(in: nil))
  }

  func testStructuredPreviewMetadataSurvivesRelaunch() async throws {
    let defaults = try isolatedDefaults()
    let metadata = SyncMetadataStore(defaults: defaults)
    metadata.reconcileOwner(TandemSyncOwner(accountId: UUID()))
    let store = DiagnosticsLogStore(defaults: defaults) { metadata.metadata.historyScopeID }
    let preview = ImportPreviewDiagnostic(status: .ready, source: .tandemSource, recordCount: 233)
    let expected = "purpose=real state=ready source=tandemSource count=233"
    store.record(source: .sync, title: "Import preview", message: expected, importPreview: preview)
    let entry = try XCTUnwrap(store.entries.first)
    XCTAssertNil(entry.message)
    let original = DiagnosticPresentation.export(entry)
    XCTAssertTrue(original.hasSuffix(expected))

    // Earlier versions kept a second, unstructured copy of the same fields.
    let data = try XCTUnwrap(defaults.data(forKey: "diagnostics-log"))
    var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    old[0]["message"] = "purpose=real state=ready source=tandemSource count=999 residual-preview-text"
    defaults.set(try JSONSerialization.data(withJSONObject: old), forKey: "diagnostics-log")
    let loaded = try XCTUnwrap(DiagnosticsLogStore(defaults: defaults).entries.first)
    XCTAssertEqual(loaded.importPreview, preview)
    XCTAssertNil(loaded.message)
    XCTAssertEqual(DiagnosticPresentation.summary(for: loaded), "Preview ready · 233 records available")
    let copy = try await DiagnosticLogSnapshot.events([loaded]).text()
    XCTAssertEqual(copy.value, original)

    let context = SupportBundleContext(bundleInfo: AppBundleInfo(version: "1", build: "1"),
      systemVersion: "27", deviceModel: "iPad", syncMetadata: metadata.metadata,
      appDiagnostics: [loaded], nativeDiagnostics: [])
    let bundle = SupportBundleBuilder.build(context: context)
    XCTAssertTrue(bundle.contains(original))
    let sanitized = try XCTUnwrap(defaults.data(forKey: "diagnostics-log"))
    for output in [String(decoding: sanitized, as: UTF8.self), copy.value, bundle] {
      XCTAssertFalse(output.contains("count=999"))
      XCTAssertFalse(output.contains("residual-preview-text"))
    }
  }

  func testLegacyAndFuturePreviewMetadataDoNotDiscardRetainedEntries() throws {
    let defaults = try isolatedDefaults()
    let legacy = #"{"id":"11111111-1111-1111-1111-111111111111","timestamp":0,"source":"Sync","severity":"Info","title":"Import preview","message":"purpose=real state=loading"}"#
    let future = #"{"id":"22222222-2222-2222-2222-222222222222","timestamp":1,"source":"Sync","severity":"Info","title":"Import preview","message":"password=private-marker","importPreview":{"status":"futureState"}}"#
    defaults.set(Data("[\(legacy),\(future)]".utf8), forKey: "diagnostics-log")
    let entries = DiagnosticsLogStore(defaults: defaults).entries
    XCTAssertEqual(entries.count, 2)
    XCTAssertNil(entries.first?.importPreview)
    XCTAssertEqual(DiagnosticPresentation.importPreview(for: try XCTUnwrap(entries.first))?.status, .loading)
    XCTAssertNil(entries.last?.importPreview)
    XCTAssertFalse(try XCTUnwrap(entries.last?.message).contains("private-marker"))
  }

  func testDecodedPreviewMetadataDoesNotInventNegativeOrPrematureCounts() throws {
    let ready = try JSONDecoder().decode(ImportPreviewDiagnostic.self,
      from: Data(#"{"status":"ready","source":"tandemSource","recordCount":-1}"#.utf8))
    XCTAssertNil(ready.recordCount)
    let loading = try JSONDecoder().decode(ImportPreviewDiagnostic.self,
      from: Data(#"{"status":"loading","source":"tandemSource","recordCount":10}"#.utf8))
    XCTAssertNil(loading.source)
    XCTAssertNil(loading.recordCount)
  }

  func testProviderSecretsAndReportURLsAreRedactedBeforeStorageAndExport() throws {
    let defaults = try isolatedDefaults()
    let store = DiagnosticsLogStore(defaults: defaults)
    let message = #"""
    {"access_token":"access-marker","id_token":"identity-marker","refresh_token":"refresh-marker"}
    Authorization: Basic YWJjOmRlZg==
    {"Set-Cookie": "name=private-header; Secure"}
    password=part&private-tail:more
    Cookie: session=private-cookie; another=private-second
    code_verifier=private-verifier&client_secret=client-marker
    https://source.eu.tandemdiabetes.com/api/reports/bff/pump-logs/device-marker?pumperId=person-marker
    """#
    store.record(source: .auth, title: "Connection", message: message)
    let entry = try XCTUnwrap(DiagnosticsLogStore(defaults: defaults).entries.first)
    let persisted = String(decoding: try XCTUnwrap(defaults.data(forKey: "diagnostics-log")), as: UTF8.self)
    for value in [entry.message ?? "", DiagnosticPresentation.export(entry), persisted] {
      for marker in ["access-marker", "identity-marker", "refresh-marker", "YWJjOmRlZg", "private-cookie",
                     "private-second", "private-verifier", "client-marker", "device-marker", "person-marker",
                     "private-header", "private-tail"] {
        XCTAssertFalse(value.contains(marker), marker)
      }
    }
    XCTAssertEqual(entry.message.map(DiagnosticsLogStore.redacted), entry.message)
  }

  func testFrameworkErrorsExcludeArbitraryDescriptions() throws {
    let store = DiagnosticsLogStore(defaults: try isolatedDefaults())
    let error = NSError(domain: "test", code: 42, userInfo: [NSLocalizedDescriptionKey: "private-pump-record"])
    store.record(error: error, source: .health, title: "Authorization failed")
    let message = try XCTUnwrap(store.entries.first?.message)
    XCTAssertFalse(message.contains("private-pump-record"))
    XCTAssertTrue(message.contains("42"))
  }

  func testSecretRedactionIsIdempotentAcrossRepeatedExportBoundaries() {
    let value = #"password="a multiword secret" accessToken=unquoted-token user@example.com"#
    let once = DiagnosticsLogStore.redacted(value)
    XCTAssertEqual(DiagnosticsLogStore.redacted(once), once)
  }

  func testQuotedSecretsAreFullyRemovedFromPersistenceAndExports() throws {
    let defaults = try isolatedDefaults()
    let store = DiagnosticsLogStore(defaults: defaults)
    store.record(source: .auth, title: "Failure", message: #"password="correct horse,battery;staple" accessToken='escaped secret phrase'"#)
    let entry = try XCTUnwrap(DiagnosticsLogStore(defaults: defaults).entries.first)
    for output in [entry.message ?? "", DiagnosticPresentation.export(entry), String(decoding: try XCTUnwrap(defaults.data(forKey: "diagnostics-log")), as: UTF8.self)] {
      for secret in ["correct", "horse", "battery", "staple", "escaped", "phrase"] { XCTAssertFalse(output.contains(secret), secret) }
    }
  }

  func testRedactsNamedSecretsAndTitlesBeforePersistence() throws {
    let store = DiagnosticsLogStore(defaults: try isolatedDefaults())
    store.record(source: .auth, title: "Failure for private@example.com", message: "password=secret-marker accessToken=access-marker authorization=Basic-secret")
    let entry = store.entries[0]
    XCTAssertFalse(entry.title.contains("private@example.com"))
    XCTAssertFalse(entry.message?.contains("secret-marker") ?? true)
    XCTAssertFalse(entry.message?.contains("access-marker") ?? true)
    XCTAssertFalse(entry.message?.contains("Basic-secret") ?? true)
  }

  func testRedactsRenewableSessionCredentialsAndChallenges() {
    let redacted = DiagnosticsLogStore.redacted(
      "refresh=psrt1.019c1234567890abcdef1234567890ab.aVeryLongRefreshSecretValue123456789 challenge=psc1.payloadPayloadPayloadPayload.signatureSignatureSignature"
    )

    XCTAssertFalse(redacted.contains("psrt1."))
    XCTAssertFalse(redacted.contains("psc1."))
    XCTAssertTrue(redacted.contains("[redacted renewable credential]"))
  }

  func testRedactsEmailAndBearerToken() {
    let redacted = DiagnosticsLogStore.redacted(
      "Authorization failed for user@example.com with Bearer eyJhbGciOi.fake-token-value-1234567890."
    )

    XCTAssertFalse(redacted.contains("user@example.com"))
    XCTAssertFalse(redacted.contains("eyJhbGciOi.fake-token-value-1234567890"))
    XCTAssertTrue(redacted.contains("[redacted email]"))
    XCTAssertTrue(redacted.contains("Bearer [redacted token]"))
  }

  func testRecordKeepsNewestEntriesFirst() throws {
    let store = DiagnosticsLogStore(defaults: try isolatedDefaults())

    store.record(source: .sync, title: "First")
    store.record(source: .sync, title: "Second")

    XCTAssertEqual(store.entries.map(\.title), ["Second", "First"])
  }

  func testRecordCapsAtTwoHundredEntries() throws {
    let store = DiagnosticsLogStore(defaults: try isolatedDefaults())

    for index in 0..<205 {
      store.record(source: .sync, title: "Entry \(index)")
    }

    XCTAssertEqual(store.entries.count, 200)
    XCTAssertEqual(store.entries.first?.title, "Entry 204")
    XCTAssertEqual(store.entries.last?.title, "Entry 5")
  }

  func testEntriesSurviveARelaunchAcrossTheSameDefaults() throws {
    let defaults = try isolatedDefaults()

    let store = DiagnosticsLogStore(defaults: defaults)
    store.record(source: .sync, severity: .error, title: "Sync failed", message: "user@example.com Bearer eyJhbGciOi.fake-token-value-1234567890")

    // A fresh instance against the same defaults simulates a crash-relaunch:
    // this is the whole point of persisting the log at all.
    let relaunched = DiagnosticsLogStore(defaults: defaults)

    XCTAssertEqual(relaunched.entries.count, 1)
    XCTAssertEqual(relaunched.entries.first?.title, "Sync failed")
    XCTAssertEqual(relaunched.entries.first?.severity, .error)
    // The persisted copy must carry the same redaction as what was held in
    // memory — there's no separate persistence-time redaction path to drift.
    XCTAssertEqual(relaunched.entries.first?.message, store.entries.first?.message)
    XCTAssertFalse(relaunched.entries.first?.message?.contains("user@example.com") ?? true)
  }

  func testClearRemovesPersistedEntries() throws {
    let defaults = try isolatedDefaults()
    let store = DiagnosticsLogStore(defaults: defaults)
    store.record(source: .sync, title: "First")

    store.clear()

    XCTAssertTrue(store.entries.isEmpty)
    XCTAssertTrue(DiagnosticsLogStore(defaults: defaults).entries.isEmpty)
  }

  private func isolatedDefaults(for test: StaticString = #function) throws -> UserDefaults {
    // The simulator may keep an empty preferences file even after removal.
    // Reuse a distinct suite per test and clear it before and after every run.
    let suite = "DiagnosticsLogStoreTests-\(test)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    addTeardownBlock {
      let persisted = try XCTUnwrap(UserDefaults(suiteName: suite))
      persisted.removePersistentDomain(forName: suite)
      XCTAssertTrue(persisted.persistentDomain(forName: suite)?.isEmpty ?? true)
    }
    return defaults
  }
}
