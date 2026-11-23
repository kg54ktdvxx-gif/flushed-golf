import SwiftUI

extension SwiftUI.View {
    /// Helper to avoid 'ambiguous use of opacity'.
    func safeOpacity(_ amount: Double) -> some SwiftUI.View {
        self.opacity(amount)
    }
}
