import XCTest
@testable import PumpSync

@MainActor
final class PreviewBoundaryRegressionTests: XCTestCase {
  func testClosingInspectionWhileKeychainIsBlockedDoesNotFetchOrRepublishRecords() async throws {
    let suite = "Preview.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let persistence = FailingTandemPersistence()
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? persistence.keychain.deleteAll()
    }
    let store = await TandemCredentialStore(keychain: persistence)
    try await store.saveValidated(.init(username: "fixture", password: "fixture", region: "us"))
    let response = TandemSyncResponse(samples: [], effectiveMinDate: Date(), effectiveMaxDate: Date(), dataSourceMode: .tandemSource)
    let source = DirectImportTestSource(.success(response))
    let metadata = SyncMetadataStore(defaults: defaults)
    metadata.reconcileOwner(.init(accountId: try XCTUnwrap(store.accountId)))
    let concentration = InsulinConcentrationStore(defaults: defaults)
    concentration.confirm(.u100)
    let session = RealImportPreviewSession(dataSource: source, credentialStore: store,
      metadataStore: metadata, concentrationStore: concentration)

    let initialRead = persistence.pauseNextRead()
    let initial = Task { await session.loadIfNeeded() }
    try await initialRead.waitForRead()
    guard case .loading = session.controller.state else {
      initialRead.release()
      await initial.value
      return XCTFail("Show Cancel while Keychain is busy")
    }
    session.controller.cancel()
    initialRead.release()
    await initial.value
    let canceledCalls = await source.callCount
    XCTAssertEqual(canceledCalls, 0)
    guard case .idle = session.controller.state else { return XCTFail("Late Keychain read reopened a canceled preview") }

    await session.load()
    let loadedAt = try XCTUnwrap(session.controller.loadedAt)

    let canceledRead = persistence.pauseNextRead()
    let canceled = Task { await session.load() }
    try await canceledRead.waitForRead()
    canceled.cancel()
    canceledRead.release()
    await canceled.value
    XCTAssertFalse(session.controller.isRefreshing)
    XCTAssertEqual(session.controller.loadedAt, loadedAt)

    let refreshRead = persistence.pauseNextRead()
    let refresh = Task { await session.load() }
    try await refreshRead.waitForRead()
    XCTAssertTrue(session.controller.isRefreshing)
    session.controller.suspend()
    refreshRead.release()
    await refresh.value
    XCTAssertFalse(session.controller.isRefreshing)
    XCTAssertEqual(session.controller.loadedAt, loadedAt)
    let calls = await source.callCount
    XCTAssertEqual(calls, 1, "Only the explicit reload should reach Tandem")
  }

  func testInspectorDoesNotAssumeAConcentrationWhenTheStoredChoiceIsUnreadable() async throws {
    let name = "Preview.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    let keychain = SecureKeychainStore(service: name)
    defer {
      defaults.removePersistentDomain(forName: name)
      try? keychain.deleteAll()
    }
    let credentials = await TandemCredentialStore(keychain: keychain)
    try await credentials.saveValidated(.init(username: "fixture", password: "fixture", region: "us"))
    defaults.set("unknown", forKey: "insulinConcentration")
    let source = DirectImportTestSource(.failure(.unavailable))
    let metadata = SyncMetadataStore(defaults: defaults)
    metadata.recordSuccess(sampleCount: 1, importedCount: 1, completedAt: Date(), watermark: Date(),
                           owner: .init(accountId: try XCTUnwrap(credentials.accountId)))
    let preview = RealImportPreviewSession(dataSource: source, credentialStore: credentials,
      metadataStore: metadata, concentrationStore: .init(defaults: defaults))
    await preview.load()
    let calls = await source.callCount
    XCTAssertEqual(calls, 0)
    guard case .failed(let message) = preview.controller.state else { return XCTFail("Expected a recovery message") }
    XCTAssertTrue(message.localizedCaseInsensitiveContains("insulin concentration"))
  }

  func testInspectionUsesOnlyCurrentAccountCursorAndLeavesHistoryUntouched() async throws {
    let keychain = SecureKeychainStore(service: "Preview.\(UUID())")
    defer { try? keychain.deleteAll() }
    let credentials = await TandemCredentialStore(keychain: keychain)
    try await credentials.saveValidated(.init(username: "fixture", password: "fixture", region: "us"))
    let account = try XCTUnwrap(credentials.accountId)
    let suite = "Preview.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let metadata = SyncMetadataStore(defaults: defaults)
    let cursor = Date().addingTimeInterval(-600)
    let source = DirectImportTestSource(.success(.init(samples: [], effectiveMinDate: cursor, effectiveMaxDate: Date(), dataSourceMode: .tandemSource)))
    let concentration = InsulinConcentrationStore(defaults: defaults)
    let preview = RealImportPreviewSession(dataSource: source, credentialStore: credentials, metadataStore: metadata, concentrationStore: concentration)
    concentration.confirm(.u100)
    for sameAccount in [false, true] {
      metadata.recordSuccess(sampleCount: 1, importedCount: 1, completedAt: Date(), watermark: cursor, owner: .init(accountId: sameAccount ? account : UUID()))
      let before = metadata.metadata
      await preview.load()
      let requests = await source.requests
      XCTAssertEqual(metadata.metadata, before)
      if sameAccount {
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.last?.minDate, cursor)
        guard case .ready(let plan, _, _) = preview.controller.state else { return XCTFail("Expected read-only inspection") }
        XCTAssertEqual(plan.concentration, .u100, "Keep the confirmed choice for a prior successful import")
      } else {
        XCTAssertTrue(requests.isEmpty)
        guard case .failed = preview.controller.state else { return XCTFail("Never inspect a previous account's history") }
      }
    }
    try await credentials.delete()
    preview.controller.validateSnapshot()
    guard case .failed = preview.controller.state else { return XCTFail("Removed account retained its snapshot") }
  }

  func testPreviousSuccessDoesNotAuthorizeInspectionAtAnAssumedConcentration() async throws {
    let suite = "Preview.MissingChoice"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    let keychain = SecureKeychainStore(service: suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? keychain.deleteAll()
    }
    let credentials = await TandemCredentialStore(keychain: keychain)
    try await credentials.saveValidated(.init(username: "fixture", password: "fixture", region: "us"))
    let metadata = SyncMetadataStore(defaults: defaults)
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(credentials.accountId))
    metadata.recordSuccess(sampleCount: 2, importedCount: 2, completedAt: .now, watermark: .now, owner: owner)
    let session = InsulinConcentrationStore(defaults: defaults)
    XCTAssertFalse(session.isConfirmed)
    XCTAssertThrowsError(try RealImportPreviewSession.inspectionConcentration(
      for: credentials, metadata: metadata.metadata, store: session
    ))
    session.confirm(.u200)
    XCTAssertEqual(try RealImportPreviewSession.inspectionConcentration(
      for: credentials, metadata: metadata.metadata, store: session
    ), .u200)
  }

  func testInspectionHonorsARestoredSyncDeadlineWithoutChangingHistory() async throws {
    let suite = "Preview.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let keychain = SecureKeychainStore(service: suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? keychain.deleteAll()
    }
    let store = await TandemCredentialStore(keychain: keychain)
    try await store.saveValidated(.init(username: "fixture", password: "fixture", region: "us"))
    let metadata = SyncMetadataStore(defaults: defaults)
    let now = Date()
    let owner = TandemSyncOwner(accountId: try XCTUnwrap(store.accountId))
    metadata.recordSuccess(sampleCount: 1, importedCount: 1, completedAt: now, watermark: now, owner: owner)
    metadata.recordFailure(.init(message: "Wait", recovery: .waitAndRetry, retryAfter: now.addingTimeInterval(300)))
    let restored = SyncMetadataStore(defaults: defaults)
    let before = restored.metadata
    let source = DirectImportTestSource(.success(.init(samples: [], effectiveMinDate: now, effectiveMaxDate: now, dataSourceMode: .tandemSource)))
    let concentration = InsulinConcentrationStore(defaults: defaults)
    let session = RealImportPreviewSession(dataSource: source, credentialStore: store, metadataStore: restored,
                                           concentrationStore: concentration)
    concentration.confirm(.u100)
    await session.loadIfNeeded()
    await session.load()
    let whileWaiting = await source.callCount
    XCTAssertEqual(whileWaiting, 0)
    XCTAssertEqual(restored.metadata, before)
    guard case .failed(let message) = session.controller.state else { return XCTFail("Explain the wait") }
    XCTAssertTrue(message.localizedCaseInsensitiveContains("wait"))
    let deadline = try XCTUnwrap(before.lastRetryAfter)
    XCTAssertTrue(message.contains(deadline.formatted(date: .abbreviated, time: .standard)))
    restored.recordFailure(.init(message: "Wait", recovery: .waitAndRetry, retryAfter: now.addingTimeInterval(-1)))
    let expired = restored.metadata
    await session.load()
    let afterExpiry = await source.callCount
    XCTAssertEqual(afterExpiry, 1)
    XCTAssertEqual(restored.metadata, expired)
    guard case .ready = session.controller.state else { return XCTFail("Inspection should recover after the deadline") }

    restored.recordFailure(.init(message: "Wait", recovery: .waitAndRetry, retryAfter: deadline))
    let loadedAt = try XCTUnwrap(session.controller.loadedAt)
    await session.load()
    let refreshCalls = await source.callCount
    XCTAssertEqual(refreshCalls, 1)
    XCTAssertEqual(session.controller.loadedAt, loadedAt)
    XCTAssertEqual(session.controller.refreshError, message)
    guard case .ready = session.controller.state else { return XCTFail("A temporary wait preserves the last preview") }
  }

  func testInspectorDiscardsAnInFlightDownloadWhenTheAccountChanges() async throws {
    let keychain = SecureKeychainStore(service: "InFlightPreview.\(UUID())")
    defer { try? keychain.deleteAll() }
    let store = await TandemCredentialStore(keychain: keychain)
    let response = TandemSyncResponse(samples: [], effectiveMinDate: Date(), effectiveMaxDate: Date(), dataSourceMode: .tandemSource)
    let source = DirectImportTestSource(.success(response), held: true)
    let credentials = TandemCredentials(username: "fixture", password: "fixture", region: "us")
    try await store.saveValidated(credentials)
    let original = try XCTUnwrap(store.currentImportSnapshot)
    let controller = ImportPreviewController(dataSource: source, currentContext: { store.currentImportSnapshot })
    let request = TandemSyncRequest(tandem: credentials, minDate: nil, maxDate: nil, timeZoneIdentifier: "UTC")
    let task = Task { await controller.load(context: original) { (request, .u100) } }
    for _ in 0..<500 {
      if await source.callCount > 0 { break }
      try await Task.sleep(for: .milliseconds(2))
    }
    let calls = await source.callCount
    XCTAssertEqual(calls, 1)
    try await store.saveValidated(.init(username: "replacement", password: "fixture", region: "us"))
    controller.validateSnapshot()
    guard case .failed = controller.state else {
      await source.release()
      await task.value
      return XCTFail("Account change should immediately invalidate the active request")
    }
    await source.release()
    await task.value
    guard case .failed = controller.state else { return XCTFail("A late response replaced the account-change notice") }
    XCTAssertTrue(controller.recordsNewestFirst.isEmpty)
    XCTAssertNil(controller.loadedAt)
  }

  func testInspectionNeverUsesAnotherAccountsRangeOrConcentration() async throws {
    let keychain = SecureKeychainStore(service: "Preview.\(UUID())")
    let suite = "Preview.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: suite)
    }
    let store = await TandemCredentialStore(keychain: keychain)
    try await store.saveValidated(.init(username: "fixture", password: "fixture", region: "us"))
    let metadata = SyncMetadataStore(defaults: defaults)
    metadata.reconcileOwner(.init(accountId: UUID()))
    metadata.setInitialImportRange(.pastWeek)
    let concentration = InsulinConcentrationStore(defaults: defaults)
    concentration.confirm(.u500)
    let before = metadata.metadata
    let source = DirectImportTestSource(.success(.init(samples: [], effectiveMinDate: Date(), effectiveMaxDate: Date(), dataSourceMode: .tandemSource)))
    let preview = RealImportPreviewSession(dataSource: source, credentialStore: store,
                                           metadataStore: metadata, concentrationStore: concentration)
    await preview.load()
    let requests = await source.requests
    XCTAssertTrue(requests.isEmpty)
    guard case .failed = preview.controller.state else { return XCTFail("No conversion until the new account is ready") }
    XCTAssertEqual(metadata.metadata, before)
    XCTAssertEqual(concentration.concentration, .u500)
  }

  func testInspectorWaitsForConfirmationBeforeConvertingFirstAccountRecords() async throws {
    let name = "Preview.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    let keychain = SecureKeychainStore(service: name)
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: name)
    }
    let store = await TandemCredentialStore(keychain: keychain)
    try await store.saveValidated(.init(username: "fixture", password: "fixture", region: "us"))
    let metadata = SyncMetadataStore(defaults: defaults)
    metadata.reconcileOwner(.init(accountId: try XCTUnwrap(store.accountId)))
    let concentration = InsulinConcentrationStore(defaults: defaults)
    let before = metadata.metadata
    let source = DirectImportTestSource(.success(.init(samples: [], effectiveMinDate: Date(), effectiveMaxDate: Date(), dataSourceMode: .tandemSource)))
    let preview = RealImportPreviewSession(dataSource: source, credentialStore: store,
                                           metadataStore: metadata, concentrationStore: concentration)
    await preview.load()
    let blockedCalls = await source.callCount
    XCTAssertEqual(blockedCalls, 0)
    guard case .failed(let message) = preview.controller.state else { return XCTFail("Setup still needs a choice") }
    XCTAssertTrue(message.contains("Sync tab"))
    XCTAssertTrue(message.contains("Settings"))

    concentration.confirm(.u200)
    await preview.load()
    guard case .ready(let plan, _, _) = preview.controller.state else { return XCTFail("Expected an inspection") }
    XCTAssertEqual(plan.concentration, .u200)
    let requests = await source.requests
    XCTAssertEqual(requests.count, 1)
    let request = try XCTUnwrap(requests.first)
    XCTAssertEqual(request.minDate, request.maxDate)
    XCTAssertEqual(metadata.metadata, before)
  }

  func testStaleCompletionCannotRepublishClosedPreview() async throws {
    let context = ImportSessionSnapshot(accountId: UUID(), credentialRevision: 1)
    let source = DirectImportTestSource(.success(.init(samples: [], effectiveMinDate: Date(), effectiveMaxDate: Date(), dataSourceMode: .tandemSource)), held: true)
    let controller = ImportPreviewController(dataSource: source, currentContext: { context })
    let request = TandemSyncRequest(tandem: .init(username: "fixture", password: "fixture", region: "us"), minDate: nil, maxDate: nil, timeZoneIdentifier: "UTC")
    let task = Task { await controller.load(context: context) { (request, .u100) } }
    for _ in 0..<500 {
      if await source.callCount > 0 { break }
      try await Task.sleep(for: .milliseconds(2))
    }
    let calls = await source.callCount
    XCTAssertEqual(calls, 1)
    controller.cancel()
    await source.release()
    await task.value
    guard case .idle = controller.state else { return XCTFail("A late response restored a canceled preview") }
  }
}
