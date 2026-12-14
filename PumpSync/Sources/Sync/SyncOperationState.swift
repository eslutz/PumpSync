import Foundation

enum SyncTriggerReason: String, Equatable, Codable, Sendable {
    case appOpen
    case manual
    case background
}

enum SyncPhase: String, Equatable {
    case preparing
    case downloading
    case updatingHealth

    var message: String {
        switch self {
        case .preparing:
            return "Preparing sync…"
        case .downloading:
            return "Downloading pump data…"
        case .updatingHealth:
            return "Updating Apple Health…"
        }
    }
}

enum SyncRecovery: String, Codable {
    case retry
    case account
    case health
    case waitAndRetry
    case none
}

struct SyncProgress: Equatable {
    let phase: SyncPhase
    let trigger: SyncTriggerReason
    let startedAt: Date
}

struct SyncCompletion: Equatable {
    let received: Int
    let saved: Int
    var permissionSkipped: Int = 0
    var gapBefore: Date?
    let completedAt: Date
}

/// Names the problem in the Sync status card. Older stored failures decode as `.other`.
enum SyncFailureKind: String, Codable {
    case network
    case signIn
    case healthAccess
    case rateLimited
    case other
}

struct SyncFailure: Equatable {
    let message: String
    let recovery: SyncRecovery
    var retryAfter: Date?
    var kind: SyncFailureKind = .other

    /// Use the recovery action to identify failures that need a specific fix.
    var displayKind: SyncFailureKind {
        switch recovery {
        case .account: .signIn
        case .health: .healthAccess
        case .waitAndRetry: .rateLimited
        case .retry, .none: kind
        }
    }
}

enum SyncOperationState: Equatable {
    case idle
    case running(SyncProgress)
    case succeeded(SyncCompletion)
    case failed(SyncFailure)

    /// Keep the action in place during recovery, but never offer a retry it cannot perform.
    func permitsManualSync(at now: Date) -> Bool {
        switch self {
        case .running: false
        case .failed(let failure) where failure.recovery == .account || failure.recovery == .health: false
        case .failed(let failure): failure.retryAfter.map { $0 <= now } ?? true
        case .idle, .succeeded: true
        }
    }
}
