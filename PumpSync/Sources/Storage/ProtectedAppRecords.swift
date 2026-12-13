import CryptoKit
import Foundation
import Observation

/// Order matters during migration. Hide the previous sync success before
/// the choice so an older app cannot infer U-100 for a completed setup.
enum AppRecordKey: String, CaseIterable {
    case metadata = "sync-metadata"
    case concentration = "insulinConcentration"
    case accountReview = "insulinConcentrationNeedsAccountReview"
    case history = "sync-attempt-history-v1"
    case active = "sync-attempt-active-v1"
    case events = "diagnostics-log"

    // An older build writes empty sync metadata as soon as it opens.
    // It must never replace the encrypted copy belonging to this version.
    var protectedName: String { "private." + rawValue }

    var storesData: Bool {
        switch self {
        case .metadata, .history, .active, .events: true
        case .concentration, .accountReview: false
        }
    }
}

/// UI preferences, such as the visible history range, stay separate from private records.
@MainActor
protocol AppRecordStorage: AnyObject {
    var isAvailable: Bool { get }
    func object(forKey key: AppRecordKey) -> Any?
    func set(_ value: Any?, forKey key: AppRecordKey)
    func removeObject(forKey key: AppRecordKey)
}

extension AppRecordStorage {
    func data(forKey key: AppRecordKey) -> Data? { object(forKey: key) as? Data }
}

#if DEBUG
// Unit tests can supply isolated preferences to exercise the pre-migration formats.
extension UserDefaults: AppRecordStorage {
    var isAvailable: Bool { true }
    func object(forKey key: AppRecordKey) -> Any? { object(forKey: key.rawValue) }
    func set(_ value: Any?, forKey key: AppRecordKey) { set(value, forKey: key.rawValue) }
    func removeObject(forKey key: AppRecordKey) { removeObject(forKey: key.rawValue) }
}
#endif

/// Each record is authenticated independently. A progress checkpoint doesn't
/// rewrite a month of sync history. The key never enters preferences.
@MainActor
@Observable
final class ProtectedAppRecords: AppRecordStorage {
    enum Failure: Error { case cannotVerify }
    nonisolated static let keyAccount = "private-app-records-key-v1"

    private let defaults: UserDefaults
    private let cipher: RecordCipher
    private(set) var isAvailable = true

    private init(defaults: UserDefaults, cipher: RecordCipher) {
        self.defaults = defaults
        self.cipher = cipher
    }

    static func prepareDevice(keychain: SecureKeychainStore, protectedDataAvailable: Bool) async throws -> ProtectedAppRecords {
        let cipher = try await RecordCipher.prepareDevice(keychain: keychain, protectedDataAvailable: protectedDataAvailable)
        return ProtectedAppRecords(defaults: .standard, cipher: cipher)
    }

#if DEBUG
    static func prepare(defaults: UserDefaults, keychain: SecureKeychainStore,
                        protectedDataAvailable: Bool) throws -> ProtectedAppRecords {
        let cipher = try RecordCipher.prepare(defaults: defaults, keychain: keychain, protectedDataAvailable: protectedDataAvailable)
        return ProtectedAppRecords(defaults: defaults, cipher: cipher)
    }

    static func fixture(defaults: UserDefaults) throws -> ProtectedAppRecords {
        let cipher = try RecordCipher.open(defaults: defaults, key: SymmetricKey(size: .bits256))
        return ProtectedAppRecords(defaults: defaults, cipher: cipher)
    }
#endif

    func object(forKey name: AppRecordKey) -> Any? {
        guard isAvailable, let value = defaults.object(forKey: name.protectedName) else { return nil }
        do {
            return try cipher.unseal(value, name: name)
        } catch {
            isAvailable = false
            return nil
        }
    }

    func set(_ value: Any?, forKey name: AppRecordKey) {
        guard isAvailable else { return }
        guard let value else {
            removeObject(forKey: name)
            return
        }
        do {
            defaults.set(try cipher.seal(value, name: name), forKey: name.protectedName)
        } catch {
            isAvailable = false
        }
    }

    func removeObject(forKey name: AppRecordKey) {
        guard isAvailable else { return }
        defaults.removeObject(forKey: name.protectedName)
    }
}

/// Only the immutable cipher crosses the launch boundary. Preferences and
/// observable state stay with their owner on the main actor.
private struct RecordCipher: Sendable {
    typealias Failure = ProtectedAppRecords.Failure
    private let key: SymmetricKey
    private static let envelope = "sealed-v1"
    private static let migrationMarker = "private-app-records-protected-v1"

    @concurrent
    static func prepareDevice(keychain: SecureKeychainStore, protectedDataAvailable: Bool) async throws -> Self {
        try prepare(defaults: .standard, keychain: keychain, protectedDataAvailable: protectedDataAvailable)
    }

    static func prepare(defaults: UserDefaults, keychain: SecureKeychainStore,
                        protectedDataAvailable: Bool) throws -> Self {
        let protected = defaults.object(forKey: migrationMarker) != nil
            || AppRecordKey.allCases.contains { defaults.object(forKey: $0.protectedName) != nil }
        _ = try InstallStateReconciler.reconcile(defaults: defaults, protectedDataAvailable: protectedDataAvailable) {
            // Before the first encrypted upgrade, legacy fields or the
            // duplicate ledger can be the only evidence of an existing setup.
            // Never erase its sign-in or the only key for matching saved samples.
            let hasLegacyRecords = AppRecordKey.allCases.contains { defaults.object(forKey: $0.rawValue) != nil }
            guard !protected, !hasLegacyRecords,
                  !ImportedSampleLedger.hasStoredHistory(in: defaults) else { throw Failure.cannotVerify }
            try keychain.deleteAll()
        }
        let key = try loadKey(keychain: keychain, canCreate: !protected)
        return try open(defaults: defaults, key: key)
    }

    /// Verify every envelope before changing any stored value. An interrupted
    /// migration resumes only the remaining plaintext fields. Once complete,
    /// never accept a plaintext replacement as a legacy value.
    static func open(defaults: UserDefaults, key: SymmetricKey) throws -> Self {
        let cipher = Self(key: key)
        let migrating = defaults.object(forKey: migrationMarker) == nil
        var changes: [(AppRecordKey, [String: Data])] = []
        var legacy: [AppRecordKey] = []
        for name in AppRecordKey.allCases {
            let verified = try defaults.object(forKey: name.protectedName).map {
                try cipher.unseal($0, name: name)
            }
            guard let value = defaults.object(forKey: name.rawValue) else { continue }
            if migrating {
                if let verified {
                    // A crash can leave both copies. A later change by an
                    // older build makes the current choice unknowable.
                    guard let previous = verified as? NSObject, previous.isEqual(value) else {
                        throw Failure.cannotVerify
                    }
                } else {
                    changes.append((name, try cipher.seal(value, name: name)))
                }
            } else if !isUnusedLegacyField(name, value) {
                // A later downgrade wrote a choice or began an import. Neither
                // version can establish which settings are current. Keep both.
                throw Failure.cannotVerify
            }
            legacy.append(name)
        }
        for (name, box) in changes {
            defaults.set(box, forKey: name.protectedName)
        }
        for name in legacy { defaults.removeObject(forKey: name.rawValue) }
        if migrating { defaults.set(true, forKey: migrationMarker) }
        return cipher
    }

    /// A previous build can create an empty cursor and startup events without
    /// any user action. Never adopt its plaintext or discard a divergent setup.
    private static func isUnusedLegacyField(_ name: AppRecordKey, _ value: Any) -> Bool {
        if name == .events { return value is Data }
        guard name == .metadata, let data = value as? Data,
              let state = try? JSONDecoder().decode(SyncMetadata.self, from: data) else { return false }
        return state.lastAttemptAt == nil && state.lastSuccessfulSyncAt == nil && state.syncWatermark == nil
            && !state.hasSavedRecords && state.lastImportedCount == 0 && state.lastSampleCount == 0
            && state.lastErrorMessage == nil && state.initialImportRange == .default
    }

    private static func loadKey(keychain: SecureKeychainStore, canCreate: Bool) throws -> SymmetricKey {
        if let data = try keychain.readData(account: ProtectedAppRecords.keyAccount) {
            guard data.count == 32 else { throw Failure.cannotVerify }
            return SymmetricKey(data: data)
        }
        guard canCreate else { throw Failure.cannotVerify }
        let key = SymmetricKey(size: .bits256)
        if try keychain.insertIfAbsent(key.withUnsafeBytes({ Data($0) }), account: ProtectedAppRecords.keyAccount) {
            return key
        }
        return try loadKey(keychain: keychain, canCreate: false)
    }

    func seal(_ value: Any, name: AppRecordKey) throws -> [String: Data] {
        let data: Data
        if name.storesData {
            // Logs and history are already encoded. Avoid serializing a second
            // copy of the entire buffer for each progress checkpoint.
            guard let bytes = value as? Data else { throw Failure.cannotVerify }
            data = bytes
        } else {
            guard PropertyListSerialization.propertyList(value, isValidFor: .binary) else { throw Failure.cannotVerify }
            data = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        }
        let box = try AES.GCM.seal(data, using: key, authenticating: Data(name.protectedName.utf8))
        guard let bytes = box.combined else { throw Failure.cannotVerify }
        return [Self.envelope: bytes]
    }

    func unseal(_ value: Any, name: AppRecordKey) throws -> Any {
        guard let box = value as? [String: Data], box.count == 1,
              let sealed = box[Self.envelope] else { throw Failure.cannotVerify }
        do {
            let data = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key, authenticating: Data(name.protectedName.utf8))
            if name.storesData { return data }
            return try PropertyListSerialization.propertyList(from: data, format: nil)
        } catch {
            throw Failure.cannotVerify
        }
    }
}
