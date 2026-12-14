import CryptoKit
import XCTest
import Security
@testable import PumpSync

@MainActor
final class ImportedSampleLedgerTests: XCTestCase {
  func testFilterUnseenExcludesAlreadyImportedSamples() async throws {
    let ledger = makeLedger()
    let seen = sample(externalId: "sample-1")
    let unseen = sample(externalId: "sample-2")
    try await ledger.recordImported([seen])

    let result = try await ledger.filterUnseen([seen, unseen])

    XCTAssertEqual(result.map(\.externalId), ["sample-2"])
  }

  func testRecordImportedIsIdempotent() async throws {
    let ledger = makeLedger()
    let sample = sample(externalId: "sample-1")

    try await ledger.recordImported([sample])
    try await ledger.recordImported([sample])

    let unseen = try await ledger.filterUnseen([sample])
    XCTAssertTrue(unseen.isEmpty)
  }

  func testReusedIdentifierOnAnotherPumpStopsTheBatchWithoutReassigningIt() async throws {
    let domain = "LedgerSources.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    let keychain = SecureKeychainStore(service: domain)
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: domain)
    }
    let saved = sample(externalId: "tandem-bolus-5-20-0-410", pump: "synthetic-A")
    let other = sample(externalId: saved.externalId, pump: "synthetic-B")
    let fresh = sample(externalId: "tandem-bolus-6-20-0-412", pump: "synthetic-B")
    try await ImportedSampleLedger(keychain: keychain, suiteName: domain).recordImported([saved])
    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: domain)
    do {
      _ = try await ledger.filterUnseen([fresh, other])
      XCTFail("An identifier shared between pumps is ambiguous, not a known duplicate")
    } catch HealthImportError.conflictingDuplicate {}
    do {
      try await ledger.recordImported([fresh, other])
      XCTFail("A conflict must not replace the known source or commit part of this batch")
    } catch HealthImportError.conflictingDuplicate {}
    let remaining = try await ledger.filterUnseen([saved, fresh])
    XCTAssertEqual(remaining, [fresh])
    let preferences = try XCTUnwrap(defaults.persistentDomain(forName: domain))
    let encoded = try PropertyListSerialization.data(fromPropertyList: preferences, format: .xml, options: 0)
    for raw in [saved.externalId, saved.source.deviceId, other.source.deviceId, saved.type] {
      XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(raw))
    }
  }

  func testSameBasalIntervalAcrossDeviceZonesIsStillOneImport() async throws {
    let suite = "LedgerBasalReanchor.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let keychain = SecureKeychainStore(service: suite)
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: suite)
    }

    // The pump's two local times are unchanged. Existing external identifiers
    // include both UTC tick values, which change when the phone moves.
    let report = #"""
    {"events":[
      {"eventCode":3,"sequenceNumber":101,"pumpDateTime":"2026-11-01T08:00:00","eventProperties":{"commandedBasalRate":1}},
      {"eventCode":3,"sequenceNumber":102,"pumpDateTime":"2026-11-01T09:00:00","eventProperties":{"commandedBasalRate":0}}
    ]}
    """#
    let west = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
    let east = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
    func parse(_ body: String, in zone: TimeZone, pump: String = "test-pump") throws -> SampleDTO {
      let samples = try TandemPumpReports.samples(Data(body.utf8), pump: pump, zone: zone, window: .distantPast ... .distantFuture)
      return try XCTUnwrap(samples.first)
    }
    let original = try parse(report, in: east)
    let shifted = try parse(report, in: west)
    XCTAssertNotEqual(original.externalId, shifted.externalId)
    XCTAssertEqual(original.source, shifted.source)
    XCTAssertEqual(shifted.startAt.timeIntervalSince(original.startAt), 3 * 3600)
    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: suite)
    try await ledger.recordImported([original])
    let reopened = ImportedSampleLedger(keychain: keychain, suiteName: suite)
    let other = try parse(report, in: west, pump: "different-pump")
    let unseen = try await reopened.filterUnseen([original, shifted, other])
    XCTAssertEqual(unseen, [other])

    for correction in [report.replacingOccurrences(of: "09:00", with: "08:30"),
                       report.replacingOccurrences(of: "Rate\":1", with: "Rate\":2")] {
      for zone in [east, west] {
        let changed = try parse(correction, in: zone)
        do {
          _ = try await reopened.filterUnseen([other, changed])
          XCTFail("A changed amount or interval for one original event must stop the batch")
        } catch HealthImportError.conflictingDuplicate {}
      }
    }
    let retry = try await reopened.filterUnseen([original, shifted])
    XCTAssertTrue(retry.isEmpty)
    let data = try PropertyListSerialization.data(fromPropertyList: defaults.persistentDomain(forName: suite) ?? [:],
                                                  format: .xml, options: 0)
    for raw in [original.externalId, "test-pump", "3-0-101", "Los_Angeles"] {
      XCTAssertNil(data.range(of: Data(raw.utf8)))
    }
  }

  func testChangedReportedAmountCannotHideAsADuplicate() async throws {
    let ledger = makeLedger()
    let known = sample(externalId: "record")
    try await ledger.recordImported([known])
    func changingValue(to amount: Decimal) -> SampleDTO {
      SampleDTO(externalId: known.externalId, type: known.type, value: amount, unit: known.unit,
                startAt: known.startAt, endAt: known.endAt, metadata: [:], source: known.source)
    }
    let scaled = changingValue(to: try XCTUnwrap(Decimal(string: "1.00")))
    let same = try await ledger.filterUnseen([scaled])
    XCTAssertTrue(same.isEmpty)
    do {
      _ = try await ledger.filterUnseen([changingValue(to: 2)])
      XCTFail("The same external ID with a different amount needs review")
    } catch HealthImportError.conflictingDuplicate {}
    do {
      try await ledger.recordImported([changingValue(to: 2)])
      XCTFail("A conflicting confirmation must not change the original")
    } catch HealthImportError.conflictingDuplicate {}
    let unchanged = try await ledger.filterUnseen([known])
    XCTAssertTrue(unchanged.isEmpty)
  }

  func testEarlierSourceOnlyTagsRemainReadableAndBoundToTheirPump() async throws {
    let suite = "LedgerPriorSources.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let keychain = SecureKeychainStore(service: suite)
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: suite)
    }
    let item = sample(externalId: "earlier")
    let bytes = Data(0..<32)
    try keychain.writeData(bytes, account: "imported-sample-ledger-hmac-key")
    func code(_ value: String) -> Data {
      Data(HMAC<SHA256>.authenticationCode(for: Data(value.utf8), using: SymmetricKey(data: bytes)))
    }
    let id = code(item.externalId).map { String(format: "%02x", $0) }.joined()
    let owner = code("\0PumpSync.ledger.source.v1\0\(id)\0\(item.type)\0\(item.source.deviceId)")
    defaults.set([id: Date.now.timeIntervalSince1970], forKey: "imported-sample-ledger")
    defaults.set(["key-check": code("\0PumpSync.ledger.key.v1"), String(id.prefix(32)): Data(owner.prefix(16))],
                 forKey: "imported-sample-sources-v1")
    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: suite)
    let fresh = sample(externalId: "fresh")
    let remaining = try await ledger.filterUnseen([item, fresh])
    XCTAssertEqual(remaining, [fresh])
    try await ledger.recordImported(remaining)
    let reopened = ImportedSampleLedger(keychain: keychain, suiteName: suite)
    let unseen = try await reopened.filterUnseen([item, fresh])
    XCTAssertTrue(unseen.isEmpty)
    do {
      _ = try await reopened.filterUnseen([sample(externalId: item.externalId, pump: "other")])
      XCTFail("A previous tag must still detect an assignment change")
    } catch HealthImportError.conflictingDuplicate {}
  }

  func testWrongFullLengthKeyCannotRewriteExistingMembership() async throws {
    let domain = "LedgerKeyChange.\(UUID())"
    let keychain = SecureKeychainStore(service: domain)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: domain)
    }
    let record = sample(externalId: "known")
    let account = "imported-sample-ledger-hmac-key"
    try await ImportedSampleLedger(keychain: keychain, suiteName: domain).recordImported([record])
    let original = try XCTUnwrap(keychain.readData(account: account))
    let stored = try XCTUnwrap(defaults.dictionary(forKey: "imported-sample-ledger") as? [String: Double])
    var replacement = original
    replacement[replacement.startIndex] ^= 1
    try keychain.writeData(replacement, account: account)
    let reopened = ImportedSampleLedger(keychain: keychain, suiteName: domain)
    do {
      _ = try await reopened.filterUnseen([record])
      XCTFail("A key with the right size still has to match this ledger")
    } catch HealthImportError.unreadableLedger {}
    do {
      try await reopened.recordImported([record])
      XCTFail("Do not append identifiers derived from an unrelated key")
    } catch HealthImportError.unreadableLedger {}
    XCTAssertEqual(defaults.dictionary(forKey: "imported-sample-ledger") as? [String: Double], stored)
    try keychain.writeData(original, account: account)
    let remaining = try await reopened.filterUnseen([record])
    XCTAssertTrue(remaining.isEmpty, "A failed key check must not cache the rejected key")
  }

  func testMissingOrDamagedSourceInformationCannotReimportARecord() async throws {
    let domain = "LedgerInterruption.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    let keychain = SecureKeychainStore(service: domain)
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: domain)
    }
    let stored = "imported-sample-sources-v1"
    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: domain)
    let first = sample(externalId: "one")
    let second = sample(externalId: "two")
    try await ledger.recordImported([first])
    let oldSources = try XCTUnwrap(defaults.dictionary(forKey: stored) as? [String: Data])
    try await ledger.recordImported([second])
    // A process can exit between the membership and source writes.
    defaults.set(oldSources, forKey: stored)
    let relaunched = ImportedSampleLedger(keychain: keychain, suiteName: domain)
    let unseen = try await relaunched.filterUnseen([first, second])
    XCTAssertTrue(unseen.isEmpty)

    for damage in [["key-check": Data(repeating: 0, count: 32)], oldSources.merging(["invalid": Data()]) { _, new in new }] {
      defaults.set(damage, forKey: stored)
      do {
        _ = try await relaunched.filterUnseen([second])
        XCTFail("An invalid source index must not reset the saved membership")
      } catch HealthImportError.unreadableLedger {}
      XCTAssertEqual(defaults.dictionary(forKey: stored) as? [String: Data], damage)
    }
    defaults.set(oldSources, forKey: stored)
    defaults.removeObject(forKey: "imported-sample-ledger")
    do {
      _ = try await relaunched.filterUnseen([first])
      XCTFail("Source information without any duplicate ledger is not a fresh install")
    } catch HealthImportError.unreadableLedger {}
  }

  func testConcurrentConfirmationsPreserveEveryImportedIdentifier() async throws {
    let ledger = makeLedger()
    let records = (0..<32).map { sample(externalId: "concurrent-\($0)") }
    try await withThrowingTaskGroup(of: Void.self) { group in
      for record in records {
        group.addTask { try await ledger.recordImported([record]) }
      }
      try await group.waitForAll()
    }
    let unseen = try await ledger.filterUnseen(records)
    XCTAssertTrue(unseen.isEmpty)
  }

  func testCompetingKeyCreationKeepsTheOriginalBytes() throws {
    let keychain = SecureKeychainStore(service: "LedgerCreation.\(UUID())")
    defer { try? keychain.deleteAll() }
    let account = "imported-sample-ledger-hmac-key"
    let original = Data(0..<32)
    XCTAssertTrue(try keychain.insertIfAbsent(original, account: account))
    XCTAssertFalse(try keychain.insertIfAbsent(Data(1...32), account: account))
    XCTAssertEqual(try keychain.readData(account: account), original)
  }

  func testDigestsAreStableAcrossLedgerInstancesSharingAKeychainAndDefaults() async throws {
    let keychain = SecureKeychainStore(service: "dev.ericslutz.PumpSyncTests.\(UUID().uuidString)")
    let name = "ImportedSampleLedgerTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: name)
    }
    let sample = sample(externalId: "sample-1")

    let first = ImportedSampleLedger(keychain: keychain, suiteName: name)
    try await first.recordImported([sample])

    // A fresh instance against the same keychain/defaults must bootstrap the
    // same HMAC key rather than generating a new one, or every relaunch
    // would silently forget what's already been imported and re-deliver it.
    let second = ImportedSampleLedger(keychain: keychain, suiteName: name)
    let result = try await second.filterUnseen([sample])

    XCTAssertTrue(result.isEmpty)
  }

  func testMigratingLegacyHmacKeyPreservesKeyAndMakesItAvailableAfterFirstUnlock() async throws {
    let keychain = SecureKeychainStore(service: "dev.ericslutz.PumpSyncTests.\(UUID().uuidString)")
    let keyData = Data(repeating: 0x42, count: 32)
    let account = "imported-sample-ledger-hmac-key"
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychain.service,
      kSecAttrAccount as String: account,
      kSecValueData as String: keyData,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    ]
    XCTAssertEqual(SecItemAdd(query as CFDictionary, nil), errSecSuccess)
    defer { try? keychain.deleteAll() }

    let ledger = ImportedSampleLedger(
      keychain: keychain,
      suiteName: "ImportedSampleLedgerTests-\(UUID())"
    )

    try await ledger.migrateHmacKeyForBackgroundAccess()

    XCTAssertEqual(try keychain.readData(account: account), keyData)
    XCTAssertEqual(
      try accessibility(of: keychain, account: account),
      kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
    )
  }

  func testPruneDropsEntriesOlderThanRetentionWindow() async throws {
    let ledger = makeLedger()
    let stale = sample(externalId: "stale-sample")
    let fresh = sample(externalId: "fresh-sample")
    let importedAt = Date(timeIntervalSince1970: 1_000_000)

    try await ledger.recordImported([stale], importedAt: importedAt)
    // 370 days + a margin, matching the ledger's retention window.
    try await ledger.recordImported([fresh], importedAt: importedAt.addingTimeInterval(371 * 24 * 60 * 60))

    let result = try await ledger.filterUnseen([stale, fresh])

    XCTAssertEqual(result.map(\.externalId), ["stale-sample"], "the stale entry should have been pruned out of the ledger and treated as unseen again")
  }

  func testASecondBatchCannotEvictEntriesThatCanStillReturnFromTandem() async throws {
    let name = "LedgerOverlap.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    let keychain = SecureKeychainStore(service: name)
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: name)
    }
    let initial = Date(timeIntervalSince1970: 1_800_000_000)
    let atBoundary = initial.addingTimeInterval(14 * 86400)
    XCTAssertEqual(TandemSyncRequest.earliestStart(relativeTo: atBoundary), initial)
    let first = (0...5000).map { sample(externalId: "first-\($0)") }
    let later = sample(externalId: "second")
    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: name)
    try await ledger.recordImported(first, importedAt: initial)
    try await ledger.recordImported([later], importedAt: atBoundary)
    let relaunched = ImportedSampleLedger(keychain: keychain, suiteName: name)
    let unseen = try await relaunched.filterUnseen(first + [later])
    XCTAssertEqual(unseen.count, 0, "Even one evicted hash can make an overlapping import submit a known record")

    let last = sample(externalId: "third")
    try await relaunched.recordImported([last], importedAt: atBoundary.addingTimeInterval(1))
    let stored = try XCTUnwrap(defaults.dictionary(forKey: "imported-sample-ledger"))
    XCTAssertEqual(stored.count, 5000, "Resume ordinary pruning once older entries age out of the download window")
    let sources = try XCTUnwrap(defaults.dictionary(forKey: "imported-sample-sources-v1"))
    XCTAssertEqual(sources.count, stored.count + 1, "Prune source checks with their records and retain one key check")
    let newest = try await relaunched.filterUnseen([later, last])
    XCTAssertTrue(newest.isEmpty)
  }

  func testABooleanRetentionValueCannotSilentlyEvictAKnownRecord() async throws {
    let name = "LedgerDate.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    let keychain = SecureKeychainStore(service: name)
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: name)
    }
    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: name)
    let previous = sample(externalId: "confirmed")
    let key = "imported-sample-ledger"
    try await ledger.recordImported([previous])
    let stored = try XCTUnwrap(defaults.dictionary(forKey: key))
    let digest = try XCTUnwrap(stored.keys.first)
    defaults.set([digest: false], forKey: key)
    try await ledger.recordImported([sample(externalId: "more")])
    let unseen = try await ledger.filterUnseen([previous])
    XCTAssertTrue(unseen.isEmpty)
    let repaired = try XCTUnwrap(defaults.dictionary(forKey: key) as? [String: Double])
    let repairedDate = try XCTUnwrap(repaired[digest])
    XCTAssertGreaterThan(repairedDate, 1)
  }

  func testPruneCapsRetainedEntriesToNewestByTimestamp() async throws {
    // Seed the existing ledger so this test isolates pruning from hashing.
    let defaultsKey = "imported-sample-ledger"
    let name = "LedgerPrune.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    let keychain = SecureKeychainStore(service: name)
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: name)
    }
    try keychain.writeData(Data(0..<32), account: "imported-sample-ledger-hmac-key")
    let baseTimestamp: TimeInterval = 1_000_000
    func digest(_ index: Int) -> String { String(format: "%064x", index) }
    let seeded = Dictionary(uniqueKeysWithValues: (0..<5000).map { (digest($0), baseTimestamp + Double($0)) })
    defaults.set(seeded, forKey: defaultsKey)

    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: name)
    // All seeded entries have aged beyond the maximum download window.
    let importedAt = Date(timeIntervalSince1970: baseTimestamp + 15 * 86400)
    try await ledger.recordImported([sample(externalId: "newest-sample")], importedAt: importedAt)

    let stored = defaults.dictionary(forKey: defaultsKey) as? [String: TimeInterval]

    XCTAssertEqual(stored?.count, 5000, "Older hashes should yield to the 5000-entry target")
    XCTAssertNil(stored?[digest(0)], "the oldest entry should have been evicted to make room for the new one")
    XCTAssertNotNil(stored?[digest(4999)], "recently-seen entries should be retained over older ones")
  }

  func testDigestsRemainCompatibleWithThePreviousRelease() async throws {
    let name = "LedgerCompatibility.\(UUID())"
    let keychain = SecureKeychainStore(service: name)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: name)
    }
    let data = Data(0..<32)
    try keychain.writeData(data, account: "imported-sample-ledger-hmac-key")
    let item = sample(externalId: "fixture-\u{00e9}")
    let digest = HMAC<SHA256>.authenticationCode(for: Data(item.externalId.utf8), using: SymmetricKey(data: data))
    let legacy = Data(digest).map { String(format: "%02x", $0) }.joined()
    defaults.set([legacy: Date().timeIntervalSince1970], forKey: "imported-sample-ledger")
    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: name)
    let unseen = try await ledger.filterUnseen([item])
    XCTAssertTrue(unseen.isEmpty)
    try await ledger.recordImported([item])
    XCTAssertEqual(defaults.dictionary(forKey: "imported-sample-ledger")?.count, 1)
  }

  func testLostDeviceKeyDoesNotSilentlyReplaceTheLedgerOnRelaunch() async throws {
    let name = "LedgerMissingKey.\(UUID())"
    let keychain = SecureKeychainStore(service: name)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: name)
    }
    let key = "imported-sample-ledger-hmac-key"
    let storage = "imported-sample-ledger"
    let item = sample(externalId: "existing")
    try await ImportedSampleLedger(keychain: keychain, suiteName: name).recordImported([item])
    let saved = try XCTUnwrap(defaults.dictionary(forKey: storage) as? [String: Double])
    let originalKey = try XCTUnwrap(keychain.readData(account: key))
    try keychain.delete(account: key)
    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: name)
    do {
      _ = try await ledger.filterUnseen([item])
      XCTFail("A missing key must not make a saved record look new")
    } catch HealthImportError.unreadableLedger {}
    do {
      try await ledger.recordImported([item])
      XCTFail("Never append incompatible digests to the saved ledger")
    } catch HealthImportError.unreadableLedger {}
    XCTAssertNil(try keychain.readData(account: key))
    XCTAssertEqual(defaults.dictionary(forKey: storage) as? [String: Double], saved)

    try keychain.writeData(originalKey, account: key)
    let unseen = try await ledger.filterUnseen([item])
    XCTAssertTrue(unseen.isEmpty)
  }

  func testInvalidDigestDoesNotPassAsAnEmptyOrPartialLedger() async throws {
    let name = "MalformedLedger.\(UUID())"
    let keychain = SecureKeychainStore(service: name)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: name)
    }
    let storage = "imported-sample-ledger"
    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: name)
    let item = sample(externalId: "existing")
    try await ledger.recordImported([item])
    let original = try XCTUnwrap(defaults.dictionary(forKey: storage) as? [String: Double])
    for invalid in [String(repeating: "z", count: 64), String(repeating: "0", count: 63), ""] {
      var damaged = original
      damaged[invalid] = 100
      defaults.set(damaged, forKey: storage)
      do {
        _ = try await ledger.filterUnseen([sample(externalId: "new")])
        XCTFail("Invalid digests must stop the import")
      } catch HealthImportError.unreadableLedger {}
      XCTAssertEqual(defaults.dictionary(forKey: storage) as? [String: Double], damaged)
    }
  }

  func testDamagedTimestampCannotHideOtherDeduplicationEntries() async throws {
    let name = "LedgerTest.\(UUID())"
    let keychain = SecureKeychainStore(service: name)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: name)
    }
    let ledger = ImportedSampleLedger(keychain: keychain, suiteName: name)
    let records = [sample(externalId: "one"), sample(externalId: "two")]
    try await ledger.recordImported(records)
    var saved = try XCTUnwrap(defaults.dictionary(forKey: "imported-sample-ledger"))
    saved[try XCTUnwrap(saved.keys.first)] = "damaged"
    defaults.set(saved, forKey: "imported-sample-ledger")
    let unseen = try await ledger.filterUnseen(records)
    XCTAssertTrue(unseen.isEmpty)
    try await ledger.recordImported([sample(externalId: "three")])
    let repaired = defaults.dictionary(forKey: "imported-sample-ledger") as? [String: TimeInterval]
    XCTAssertEqual(repaired?.count, 3)
  }

  func testUndecodableLedgerAndTruncatedKeyPreserveExistingDataAndStopImports() async throws {
    let name = "LedgerTest.\(UUID())"
    let keychain = SecureKeychainStore(service: name)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer {
      try? keychain.deleteAll()
      defaults.removePersistentDomain(forName: name)
    }
    let item = sample(externalId: "one")
    let key = "imported-sample-ledger-hmac-key"
    let storage = "imported-sample-ledger"
    try keychain.writeData(Data(repeating: 1, count: 32), account: key)
    defaults.set("damaged", forKey: storage)
    do {
      _ = try await ImportedSampleLedger(keychain: keychain, suiteName: name).filterUnseen([item])
      XCTFail("An unreadable ledger must not look empty")
    } catch is HealthImportError {}
    XCTAssertEqual(defaults.string(forKey: storage), "damaged")

    defaults.set(["existing": 123.0], forKey: storage)
    let truncated = Data(repeating: 1, count: 4)
    try keychain.writeData(truncated, account: key)
    do {
      _ = try await ImportedSampleLedger(keychain: keychain, suiteName: name).filterUnseen([item])
      XCTFail("An invalid key must not generate new digests")
    } catch is HealthImportError {}
    XCTAssertEqual(try keychain.readData(account: key), truncated)
    XCTAssertEqual(defaults.dictionary(forKey: storage) as? [String: Double], ["existing": 123.0])
  }

  private func makeLedger() -> ImportedSampleLedger {
    let name = "ImportedSampleLedgerTests-\(UUID())"
    let keychain = SecureKeychainStore(service: name)
    addTeardownBlock {
      try keychain.deleteAll()
      UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
    }
    return ImportedSampleLedger(keychain: keychain, suiteName: name)
  }

  private func accessibility(of keychain: SecureKeychainStore, account: String) throws -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychain.service,
      kSecAttrAccount as String: account,
      kSecReturnAttributes as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    guard status == errSecSuccess else {
      throw KeychainStoreError.unexpectedStatus(status)
    }
    return (result as? [String: Any])?[kSecAttrAccessible as String] as? String
  }

  private func sample(externalId: String, pump: String = "pump-1") -> SampleDTO {
    SampleDTO(
      externalId: externalId,
      type: "insulin.bolus",
      value: 1,
      unit: "IU",
      startAt: Date(timeIntervalSince1970: 1_000),
      endAt: Date(timeIntervalSince1970: 1_060),
      metadata: [:],
      source: SourceDTO(deviceId: pump, eventIds: ["1"])
    )
  }
}
