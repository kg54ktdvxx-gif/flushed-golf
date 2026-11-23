// MARK: - ButtonStyles.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Shared button styles for consistent press feedback

import SwiftUI

// MARK: - PressableButtonStyle

/// A button style that provides tactile press feedback with a subtle scale effect.
/// Use this for primary action buttons throughout the app.
struct PressableButtonStyle: ButtonStyle {
    /// Scale factor when pressed (0.98 = 2% smaller)
    var pressedScale: CGFloat = 0.98

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .animation(.spring(response: 0.3), value: configuration.isPressed)
    }
}

// MARK: - Convenience Extensions

extension ButtonStyle where Self == PressableButtonStyle {
    /// Default pressable button style with standard scale effect
    static var pressable: PressableButtonStyle {
        PressableButtonStyle()
    }

    /// Pressable button style with custom scale factor
    static func pressable(scale: CGFloat) -> PressableButtonStyle {
        PressableButtonStyle(pressedScale: scale)
    }
}
