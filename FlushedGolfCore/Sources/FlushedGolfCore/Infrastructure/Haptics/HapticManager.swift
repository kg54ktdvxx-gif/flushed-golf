#if canImport(UIKit)
    import UIKit
#endif

// MARK: - HapticManager

/// Manages haptic feedback for user interactions.
/// Only available on iOS/iPadOS/tvOS platforms with UIKit.
@MainActor
public final class HapticManager {
    public static let shared = HapticManager()

    private init() {}

    /// Trigger a light impact feedback (e.g., button usage).
    public func lightImpact() {
        #if canImport(UIKit) && !os(macOS)
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.prepare()
            generator.impactOccurred()
        #endif
    }

    /// Trigger a medium impact feedback (e.g., toggle change).
    public func mediumImpact() {
        #if canImport(UIKit) && !os(macOS)
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.prepare()
            generator.impactOccurred()
        #endif
    }

    /// Trigger a heavy impact feedback (e.g., long press).
    public func heavyImpact() {
        #if canImport(UIKit) && !os(macOS)
            let generator = UIImpactFeedbackGenerator(style: .heavy)
            generator.prepare()
            generator.impactOccurred()
        #endif
    }

    /// Trigger a success notification feedback.
    public func success() {
        #if canImport(UIKit) && !os(macOS)
            let generator = UINotificationFeedbackGenerator()
            generator.prepare()
            generator.notificationOccurred(.success)
        #endif
    }

    /// Trigger an error notification feedback.
    public func error() {
        #if canImport(UIKit) && !os(macOS)
            let generator = UINotificationFeedbackGenerator()
            generator.prepare()
            generator.notificationOccurred(.error)
        #endif
    }
}
