import SwiftUI

// MARK: - Accessibility Animation Helper

extension View {
    /// Apply animation only if Reduce Motion is disabled
    /// - Parameters:
    ///   - animation: The animation to apply
    ///   - value: The value to observe for changes
    /// - Returns: View with conditional animation
    func accessibleAnimation(
        _ animation: Animation?,
        value: some Equatable
    ) -> some View {
        self.modifier(AccessibleAnimationModifier(animation: animation, value: value))
    }
}

// MARK: - AccessibleAnimationModifier

struct AccessibleAnimationModifier<V: Equatable>: ViewModifier {
    let animation: Animation?
    let value: V

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .none : animation, value: value)
    }
}

// MARK: - Accessibility Touch Target Helper

extension View {
    /// Ensure minimum 44x44pt touch target for accessibility
    /// - Parameter minSize: Minimum size (default: 44pt)
    /// - Returns: View with minimum touch target
    func accessibleTouchTarget(minSize: CGFloat = 44) -> some View {
        self
            .frame(minWidth: minSize, minHeight: minSize)
            .contentShape(Rectangle())
    }
}

// MARK: - Accessibility Scale Effect Helper

extension View {
    /// Scale effect that respects Reduce Motion
    /// - Parameters:
    ///   - scale: The scale factor when active
    ///   - isActive: Whether the scale is active
    /// - Returns: View with conditional scale
    func accessibleScaleEffect(_ scale: CGFloat, isActive: Bool) -> some View {
        self.modifier(AccessibleScaleModifier(scale: scale, isActive: isActive))
    }
}

// MARK: - AccessibleScaleModifier

struct AccessibleScaleModifier: ViewModifier {
    let scale: CGFloat
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    func body(content: Content) -> some View {
        content.scaleEffect(reduceMotion ? 1.0 : (isActive ? scale : 1.0))
    }
}
