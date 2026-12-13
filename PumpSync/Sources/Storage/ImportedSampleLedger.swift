import CryptoKit
import Foundation

/// One actor owns storage, hashing and the read-modify-write sequence.
/// Neither Keychain IPC nor pruning a full ledger runs on the main actor.
actor ImportedSampleLedger {
  private static let hmacKeyAccount = "imported-sample-ledger-hmac-key"
  private static let defaultsKey = "imported-sample-ledger"
  private static let maxEntries = 5000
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

  func filterUnseen(_ samples: [SampleDTO]) throws -> [SampleDTO] {
    guard !samples.isEmpty else { return [] }
    let digests = try Self.digests(for: samples, key: hmacKey())
    try Task.checkCancellation()
    let ledger = try loadLedger()
    return zip(samples, digests).compactMap { sample, digest in
      ledger[digest] == nil ? sample : nil
    }
  }

  func recordImported(_ samples: [SampleDTO], importedAt: Date = Date()) throws {
    guard !samples.isEmpty else { return }
    // A confirmed HealthKit write must be ledgered even if the task has since
    // been cancelled. No suspension points between reading and committing.
    guard let defaults else { throw HealthImportError.unreadableLedger }
    let digests = try Self.digests(for: samples, key: hmacKey())
    var ledger = try loadLedger(now: importedAt)
    let timestamp = importedAt.timeIntervalSince1970
    for digest in digests { ledger[digest] = timestamp }
    defaults.set(prune(ledger, now: importedAt, protecting: Set(digests)), forKey: Self.defaultsKey)
  }

  /// Upgrades only a ledger key created before background Keychain access was
  /// enabled. It deliberately preserves the key: regenerating it would make
  /// the existing ledger digests unusable and could re-import Health samples.
  @discardableResult
  func migrateHmacKeyForBackgroundAccess() throws -> Bool {
    try keychain.migrateAccessibilityToAfterFirstUnlock(account: Self.hmacKeyAccount)
  }

  private func loadLedger(now: Date = Date()) throws -> [String: TimeInterval] {
    guard let defaults else { throw HealthImportError.unreadableLedger }
    guard let value = defaults.object(forKey: Self.defaultsKey) else { return [:] }
    guard let stored = value as? [String: Any], stored.keys.allSatisfy(Self.isDigest) else {
      throw HealthImportError.unreadableLedger
    }
    // The digest establishes membership. A missing retention date must
    // never make a known record, or its neighbors, look new to HealthKit.
    return stored.mapValues { value in
      guard let timestamp = value as? TimeInterval, timestamp.isFinite else { return now.timeIntervalSince1970 }
      return timestamp
    }
  }

  // Both the existing release and the current writer use 32 bytes of
  // lowercase hexadecimal. A malformed key can hide a previously saved sample.
  nonisolated private static func isDigest(_ key: String) -> Bool {
    let numbers = UInt8(ascii: "0")...UInt8(ascii: "9")
    let letters = UInt8(ascii: "a")...UInt8(ascii: "f")
    return key.utf8.count == 64 && key.utf8.allSatisfy { numbers.contains($0) || letters.contains($0) }
  }

  private func prune(_ ledger: [String: TimeInterval], now: Date, protecting protected: Set<String>) -> [String: TimeInterval] {
    let minimumTimestamp = now.addingTimeInterval(-Self.retentionInterval).timeIntervalSince1970
    let retained = ledger.filter { $0.value >= minimumTimestamp }

    if retained.count <= Self.maxEntries {
      return retained
    }

    // Never evict the batch that was just recorded: an evicted entry whose
    // sample is re-fetched inside the next sync's watermark overlap would be
    // re-imported into Apple Health as a duplicate. Equal timestamps (one
    // large import batch stamps every entry identically) are broken by key so
    // eviction is deterministic rather than following dictionary order. The
    // cap may be exceeded transiently when a single batch is larger than
    // maxEntries; the following prune shrinks it back.
    let overflow = retained.count - Self.maxEntries
    let evicted = retained
      .filter { !protected.contains($0.key) }
      .sorted { ($0.value, $0.key) < ($1.value, $1.key) }
      .prefix(overflow)

    var result = retained
    for entry in evicted {
      result.removeValue(forKey: entry.key)
    }

    return result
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

  private func hmacKey() throws -> SymmetricKey {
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
      guard try loadLedger().isEmpty else { throw HealthImportError.unreadableLedger }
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

    cachedHmacKey = key
    return key
  }
}
