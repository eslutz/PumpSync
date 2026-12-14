import Foundation

/// A single visible operation with its retained snapshots available in details.
/// Events without an operation ID remain independent, including legacy records.
struct DiagnosticEventGroup: Identifiable {
    enum ID: Hashable {
        case operation(UUID, scope: UUID?)
        case event(UUID)

        init(_ entry: DiagnosticEntry) {
            if let attempt = entry.syncAttempt {
                self = .operation(attempt.operationID, scope: entry.historyScopeID)
            } else {
                self = .event(entry.id)
            }
        }
    }

    let id: ID
    let entries: [DiagnosticEntry]

    var latest: DiagnosticEntry { entries[0] }
    var timestamp: Date { latest.timestamp }
    var title: String { DiagnosticPresentation.title(for: latest) }
    var summary: String? { DiagnosticPresentation.summary(for: latest) }

    static func selected(_ id: ID, from visibleEntries: [DiagnosticEntry]) -> Self? {
        make(from: visibleEntries.filter { ID($0) == id }).first
    }

    static func make(from entries: [DiagnosticEntry]) -> [DiagnosticEventGroup] {
        var keys: [ID] = []
        var grouped: [ID: [DiagnosticEntry]] = [:]
        for entry in entries.sorted(by: { $0.timestamp > $1.timestamp }) {
            let key = ID(entry)
            if grouped[key] == nil { keys.append(key) }
            grouped[key, default: []].append(entry)
        }
        return keys.compactMap { key in
            guard let entries = grouped[key], !entries.isEmpty else { return nil }
            return DiagnosticEventGroup(id: key, entries: entries)
        }
    }
}

struct DiagnosticEventDay: Identifiable {
    let id: Date
    let groups: [DiagnosticEventGroup]

    static func days(from entries: [DiagnosticEntry], calendar: Calendar) -> [Self] {
        let grouped = Dictionary(grouping: DiagnosticEventGroup.make(from: entries)) {
            calendar.startOfDay(for: $0.timestamp)
        }
        return grouped.map { Self(id: $0.key, groups: $0.value) }.sorted { $0.id > $1.id }
    }
}
