import CryptoKit
import Foundation

/// One actor owns storage, hashing and the read-modify-write sequence.
/// Neither Keychain IPC nor pruning a full ledger runs on the main actor.
actor ImportedSampleLedger {
  private static let hmacKeyAccount = "imported-sample-ledger-hmac-key"
  private static let defaultsKey = "imported-sample-ledger"
  private static let sourcesKey = "imported-sample-sources-v1"
  private static let keyCheck = "key-check"
  private static let keyChallenge = Data("\0PumpSync.ledger.key.v1".utf8)
  private static let targetEntries = 5000
  private static let retentionInterval: TimeInterval = 370 * 24 * 60 * 60

  private let keychain: SecureKeychainStore
  private let defaults: UserDefaults?
  // One Keychain read per instance. Keep the key available to record a
  // confirmed write even if the device locks during HealthKit submission.
  private var cachedHmacKey: SymmetricKey?

  init(keychain: SecureKeychainStore, suiteName: String? = nil) {
    self.keychain = keychain
    // Open the domain here so no mutable defaults instance crosses actors.
    // A failed test-domain open must never fall back to live history.
    if let suiteName {
      defaults = UserDefaults(suiteName: suiteName)
    } else {
      defaults = .standard
    }
  }

  /// Even an unreadable index is evidence against treating this as a new install.
  nonisolated static func hasStoredHistory(in defaults: UserDefaults) -> Bool {
    defaults.object(forKey: defaultsKey) != nil || defaults.object(forKey: sourcesKey) != nil
  }

  func filterUnseen(_ samples: [SampleDTO]) throws -> [SampleDTO] {
    guard !samples.isEmpty else { return [] }
    let history = try loadHistory()
    let digests = Self.digests(for: samples, key: history.key)
    try Task.checkCancellation()
    return try zip(samples, digests).compactMap { sample, digest in
      try Task.checkCancellation()
      return try history.contains(sample, digest: digest) ? nil : sample
    }
  }

  func recordImported(_ samples: [SampleDTO], importedAt: Date = Date()) throws {
    guard !samples.isEmpty else { return }
    // A confirmed HealthKit write must be ledgered even if the task has since
    // been cancelled. No suspension points between reading and committing.
    guard let defaults else { throw HealthImportError.unreadableLedger }
    var history = try loadHistory(now: importedAt)
    let digests = Self.digests(for: samples, key: history.key)
    for (sample, digest) in zip(samples, digests) {
      let receipt = try history.receipt(for: sample, digest: digest)
      history.record(receipt, digest: digest, at: importedAt)
    }
    // Save membership first, in the existing format. If interrupted between
    // writes, an entry without a source retains the earlier duplicate behavior.
    let retained = prune(history.dates, now: importedAt)
    let ids = Set(retained.keys.map(Self.indexKey))
    var sources = history.sources.filter { ids.contains($0.key) }
    sources[Self.keyCheck] = Data(HMAC<SHA256>.authenticationCode(for: Self.keyChallenge, using: history.key))
    defaults.set(retained, forKey: Self.defaultsKey)
    defaults.set(sources, forKey: Self.sourcesKey)
  }

  /// Upgrades only a ledger key created before background Keychain access was
  /// enabled. It deliberately preserves the key: regenerating it would make
  /// the existing ledger digests unusable and could re-import Health samples.
  @discardableResult
  func migrateHmacKeyForBackgroundAccess() throws -> Bool {
    try keychain.migrateAccessibilityToAfterFirstUnlock(account: Self.hmacKeyAccount)
  }

  // Only the secondary index uses an abbreviated locator. Confirm membership
  // and the keyed event identity before accepting a match.
  private static func indexKey(_ digest: String) -> String { String(digest.prefix(32)) }

  // The first half identifies one source event. The second authenticates
  // its reported amount and elapsed time. Neither stores a readable value.
  private struct Receipt {
    static let tagLength = 16
    static let length = 2 * tagLength
    let bytes: Data

    var identity: Data { bytes.prefix(Self.tagLength) }
  }

  private struct History {
    let key: SymmetricKey
    var dates: [String: TimeInterval]
    var sources: [String: Data]
    private var byEvent: [Data: Data] = [:]

    init(key: SymmetricKey, dates: [String: TimeInterval], sources: [String: Data]) throws {
      self.key = key
      self.dates = dates
      self.sources = sources
      for (id, bytes) in sources where id != ImportedSampleLedger.keyCheck && bytes.count == Receipt.length {
        let receipt = Receipt(bytes: bytes)
        if let previous = byEvent.updateValue(bytes, forKey: receipt.identity), previous != bytes {
          throw HealthImportError.unreadableLedger
        }
      }
    }

    func contains(_ sample: SampleDTO, digest: String) throws -> Bool {
      let known = dates[digest] != nil
      // On first use and for legacy entries there is no additional evidence.
      // Only a basal event can be looked up under a different external ID.
      if sources.isEmpty { return known }
      if sample.type != "insulin.basal", sources[ImportedSampleLedger.indexKey(digest)] == nil { return known }
      let proof = try receipt(for: sample, digest: digest)
      return known || byEvent[proof.identity] != nil
    }

    mutating func record(_ receipt: Receipt, digest: String, at date: Date) {
      dates[digest] = date.timeIntervalSince1970
      sources[ImportedSampleLedger.indexKey(digest)] = receipt.bytes
      byEvent[receipt.identity] = receipt.bytes
    }

    func receipt(for sample: SampleDTO, digest: String) throws -> Receipt {
      let index = ImportedSampleLedger.indexKey(digest)
      let owner = "\0PumpSync.ledger.source.v1\0\(digest)\0\(sample.type)\0\(sample.source.deviceId)"
      let identity: Data
      if sample.type == "insulin.basal" {
        // A basal external ID includes UTC ticks. Reinterpreting the same
        // pump-local interval in another zone must not create a second dose.
        guard !sample.source.eventIds.isEmpty else { throw HealthImportError.invalidSample }
        let events = sample.source.eventIds.joined(separator: "\0")
        identity = tag("\0PumpSync.ledger.basal.v1\0\(sample.source.deviceId)\0\(events)")
      } else {
        identity = tag(owner)
      }
      // Match the parser's millisecond precision, before applying a
      // concentration. Changing the user's setting never rewrites old data.
      let duration = sample.endAt.timeIntervalSince(sample.startAt)
      guard let milliseconds = Int64(exactly: (duration * 1000).rounded()) else { throw HealthImportError.invalidSample }
      let amount = NSDecimalNumber(decimal: sample.value).stringValue
      let details = "\0PumpSync.ledger.measurement.v1\0\(identity.base64EncodedString())\0\(sample.unit)\0\(amount)\0\(milliseconds)"
      let receipt = Receipt(bytes: identity + tag(details))

      if let saved = sources[index] {
        guard dates[digest] != nil else { throw HealthImportError.unreadableLedger }
        // The older source-only tag can check ownership, but has no value to compare.
        let matches = saved.count == Receipt.tagLength ? saved == tag(owner) : saved == receipt.bytes
        guard matches else { throw HealthImportError.conflictingDuplicate }
      }
      if let saved = byEvent[identity], saved != receipt.bytes { throw HealthImportError.conflictingDuplicate }
      return receipt
    }

    private func tag(_ input: String) -> Data {
      Data(HMAC<SHA256>.authenticationCode(for: Data(input.utf8), using: key).prefix(Receipt.tagLength))
    }
  }

  private func loadHistory(now: Date = Date()) throws -> History {
    guard let defaults else { throw HealthImportError.unreadableLedger }
    let dates = try loadLedger(defaults: defaults, now: now)
    let stored = defaults.object(forKey: Self.sourcesKey)
    let key = try hmacKey(hasHistory: !dates.isEmpty || stored != nil)
    var sources: [String: Data] = [:]
    if let stored {
      guard !dates.isEmpty, let index = stored as? [String: Data],
            let check = index[Self.keyCheck],
            HMAC<SHA256>.isValidAuthenticationCode(check, authenticating: Self.keyChallenge, using: key),
            index.allSatisfy({ name, data in
              name == Self.keyCheck || (Self.isDigest(name, count: 32) &&
                (data.count == Receipt.tagLength || data.count == Receipt.length))
            })
      else { throw HealthImportError.unreadableLedger }
      sources = index
    }
    cachedHmacKey = key
    return try History(key: key, dates: dates, sources: sources)
  }

  private func loadLedger(defaults: UserDefaults, now: Date) throws -> [String: TimeInterval] {
    guard let value = defaults.object(forKey: Self.defaultsKey) else { return [:] }
    guard let stored = value as? [String: Any], stored.keys.allSatisfy({ Self.isDigest($0) }) else {
      throw HealthImportError.unreadableLedger
    }
    // The digest establishes membership. A missing retention date must
    // never make a known record, or its neighbors, look new to HealthKit.
    return stored.mapValues { value in
      // A property-list Boolean also bridges to the numbers zero and one.
      // Repair the timestamp on the next commit without losing membership.
      guard let number = value as? NSNumber,
            CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else {
        return now.timeIntervalSince1970
      }
      return number.doubleValue
    }
  }

  // Both the existing release and the current writer use 32 bytes of
  // lowercase hexadecimal. A malformed key can hide a previously saved sample.
  nonisolated private static func isDigest(_ key: String, count: Int = 64) -> Bool {
    let numbers = UInt8(ascii: "0")...UInt8(ascii: "9")
    let letters = UInt8(ascii: "a")...UInt8(ascii: "f")
    return key.utf8.count == count && key.utf8.allSatisfy { numbers.contains($0) || letters.contains($0) }
  }

  private func prune(_ ledger: [String: TimeInterval], now: Date) -> [String: TimeInterval] {
    let minimumTimestamp = now.addingTimeInterval(-Self.retentionInterval).timeIntervalSince1970
    var retained = ledger.filter { $0.value >= minimumTimestamp }
    let overflow = retained.count - Self.targetEntries
    guard overflow > 0 else { return retained }

    // A small follow-up batch must not evict records from an earlier batch
    // that Tandem can return again. Protect the entire lookback, including
    // its lower bound, even when a permission change keeps the cursor back.
    // Import time is at least as recent as the end of a confirmed sample.
    let cutoff = TandemSyncRequest.earliestStart(relativeTo: now).timeIntervalSince1970
    let evicted = retained
      .filter { $0.value < cutoff }
      .sorted { ($0.value, $0.key) < ($1.value, $1.key) }
      .prefix(overflow)
    for entry in evicted {
      retained.removeValue(forKey: entry.key)
    }
    return retained
  }

  /// Keep the original lowercase hex representation so an upgrade can read
  /// the existing ledger. Avoid allocating a formatted string for every byte.
  private static func digests(for samples: [SampleDTO], key: SymmetricKey) -> [String] {
    let digits = Array("0123456789abcdef".utf8)
    return samples.map { sample in
      let code = HMAC<SHA256>.authenticationCode(for: Data(sample.externalId.utf8), using: key)
      var hex = [UInt8]()
      hex.reserveCapacity(64)
      for byte in code {
        hex.append(digits[Int(byte >> 4)])
        hex.append(digits[Int(byte & 0x0f)])
      }
      return String(decoding: hex, as: UTF8.self)
    }
  }

  private func hmacKey(hasHistory: Bool) throws -> SymmetricKey {
    if let cachedHmacKey {
      return cachedHmacKey
    }

    let key: SymmetricKey
    if let data = try keychain.readData(account: Self.hmacKeyAccount) {
      guard data.count == 32 else { throw HealthImportError.unreadableLedger }
      key = SymmetricKey(data: data)
    } else {
      // Device-only keys may be absent after a restore. A fresh key cannot
      // match an existing ledger. Preserve it and block before writing to Health.
      guard !hasHistory else { throw HealthImportError.unreadableLedger }
      let candidate = SymmetricKey(size: .bits256)
      let data = candidate.withUnsafeBytes { Data($0) }
      if try keychain.insertIfAbsent(data, account: Self.hmacKeyAccount) {
        key = candidate
      } else {
        // Another bootstrap won. Never replace a key already in use.
        guard let existing = try keychain.readData(account: Self.hmacKeyAccount), existing.count == 32 else {
          throw HealthImportError.unreadableLedger
        }
        key = SymmetricKey(data: existing)
      }
    }

    return key
  }
}
