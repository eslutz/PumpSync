import SwiftUI

extension View {
    /// Keep an essential toolbar action in reach as the content scrolls.
    /// Changing the behavior leaves the view hierarchy and editing focus intact.
    @ViewBuilder
    func keepsNavigationActionsVisible(_ enabled: Bool = true) -> some View {
        if #available(iOS 27, *) {
            toolbarMinimizationBehavior(enabled ? .never : .automatic, for: .navigationBar)
        } else {
            self
        }
    }
}
