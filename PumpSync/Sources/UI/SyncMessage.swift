import Foundation

/// Badges the Sync tab only when there is an action to take.
enum SyncMessage: Equatable {
  case failed
  case healthAccess

  init?(for state: SyncOperationState) {
    switch state {
    case .failed(let failure) where failure.recovery != .none: self = .failed
    case .succeeded(let result) where result.permissionSkipped > 0: self = .healthAccess
    default: return nil
    }
  }
}
