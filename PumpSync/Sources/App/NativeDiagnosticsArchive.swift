import Foundation

/// All file access, JSON validation and report normalization run away from the
/// main actor. The caller applies the resulting preferences change in order.
struct NativeDiagnosticsArchive: Sendable {
    enum Change: Sendable {
        case restore, retry, clear
        case record(NativeDiagnosticEntry)
    }

    enum PreferencesChange: Sendable {
        case none, removeLegacy, store(Data)
    }

    enum Recovery: Sendable { case restore, save }

    private static let maxEntries = 50
    let directory: URL?
    private(set) var entries: [NativeDiagnosticEntry] = []
    private(set) var visibleEntries: [NativeDiagnosticEntry] = []
    private(set) var recovery: Recovery?

    init(directory: URL?) {
        self.directory = directory
    }

    @concurrent
    func applying(_ change: Change, legacy: Data?) async -> (Self, PreferencesChange) {
        var next = self
        let preferences = next.apply(change, legacy: legacy)
        return (next, preferences)
    }

    private mutating func apply(_ change: Change, legacy: Data?) -> PreferencesChange {
        switch change {
        case .restore:
            return restore(legacy: legacy)
        case .retry:
            guard let pending = recovery else { return .none }
            recovery = nil
            return pending == .restore ? restore(legacy: legacy) : save()
        case .record(let entry):
            guard recovery == nil else { return .none }
            let safe = Self.sanitized(entry)
            guard safe.shouldShowInPerformanceLog else { return .none }
            entries.insert(safe, at: 0)
            visibleEntries.insert(safe, at: 0)
            if entries.count > Self.maxEntries {
                let expired = entries.removeLast()
                if expired.shouldShowInPerformanceLog { visibleEntries.removeLast() }
            }
            return save()
        case .clear:
            guard recovery == nil else { return .none }
            let previous = entries
            entries.removeAll()
            let change = save()
            if recovery == nil { visibleEntries.removeAll() } else { entries = previous }
            return change
        }
    }

    /// Migrate legacy preferences only when the protected file is absent.
    /// An inaccessible or corrupt file must never be replaced by a stale copy.
    private mutating func restore(legacy: Data?) -> PreferencesChange {
        do {
            if let directory {
                let file = directory.appendingPathComponent("reports.json")
                if let data = try Self.readIfPresent(file) {
                    let changed = try decode(data)
                    let protected = try Self.hasExpectedProtection(file)
                    let excluded = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
                    if changed || !protected || excluded != true { return save() }
                    return legacy == nil ? .none : .removeLegacy
                }
            }
            guard let legacy else { return .none }
            let changed = try decode(legacy)
            return directory != nil || changed ? save() : .none
        } catch {
            recovery = .restore
            return .none
        }
    }

    private static func readIfPresent(_ file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private mutating func decode(_ data: Data) throws -> Bool {
        let loaded = try JSONDecoder().decode([NativeDiagnosticEntry].self, from: data)
        entries = loaded.prefix(Self.maxEntries).map(Self.sanitized)
        visibleEntries = entries.filter(\.shouldShowInPerformanceLog)
        return entries != loaded
    }

    private static func hasExpectedProtection(_ file: URL) throws -> Bool {
        let protection = try file.resourceValues(forKeys: [.fileProtectionKey]).fileProtection
#if targetEnvironment(simulator)
        // Simulator can omit data protection metadata even for a protected write.
        if protection == nil { return true }
#endif
        return protection == .completeUntilFirstUserAuthentication
    }

    private static func sanitized(_ entry: NativeDiagnosticEntry) -> NativeDiagnosticEntry {
        let report = entry.report.flatMap { report in
            (try? JSONSerialization.jsonObject(with: Data(report.json.utf8))).map { NativeDiagnosticReport.make(from: $0) }
        }
        return NativeDiagnosticEntry(id: entry.id, timestamp: entry.timestamp, kind: entry.kind,
            title: entry.title, summary: entry.summary, appVersion: entry.appVersion, buildNumber: entry.buildNumber, report: report)
    }

    private mutating func save() -> PreferencesChange {
        do {
            let data = try JSONEncoder().encode(entries)
            guard var directory else { return .store(data) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try data.write(to: directory.appendingPathComponent("reports.json"),
                           options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return .removeLegacy
        } catch {
            recovery = .save
            return .none
        }
    }

#if DEBUG
    mutating func applyScreenshotEntries(_ entries: [NativeDiagnosticEntry]) {
        self.entries = entries
        visibleEntries = entries.filter(\.shouldShowInPerformanceLog)
    }
#endif
}
