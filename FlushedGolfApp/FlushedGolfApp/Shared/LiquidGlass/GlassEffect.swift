// MARK: - GlassEffect.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// iOS 26 Liquid Glass implementation with iOS 25 fallback
// Based on Docs/RELEASE.md

import SwiftUI

// MARK: - GlassEffectVariant

/// Glass effect variants matching iOS 26 API
@available(iOS 26, watchOS 26, *)
public enum GlassEffectVariant {
    /// Regular glass effect (default)
    case regular

    /// Clear glass effect (high transparency for media-rich backgrounds)
    case clear

    /// Identity (no effect, for conditional disable)
    case identity

    /// Regular glass with tint color
    case regularTinted(Color)

    /// Regular glass with interactive behaviors (iOS only)
    case interactive

    /// Regular glass with tint and interactive
    case interactiveTinted(Color)
}

// MARK: - Glass Effect View Extensions

extension View {
    /// Apply iOS 26 Liquid Glass effect with automatic iOS 25 fallback
    /// - Parameter variant: The glass variant to use (default: .regular)
    /// - Returns: View with glass effect applied
    @available(iOS 26, watchOS 26, *)
    @ViewBuilder
    public func liquidGlass(variant: GlassEffectVariant = .regular) -> some View {
        // Use native iOS 26 Liquid Glass API
        switch variant {
        case .regular:
            self.glassEffect()
        case .clear:
            self.glassEffect(.clear)
        case .identity:
            self.glassEffect(.identity)
        case let .regularTinted(color):
            self.glassEffect(.regular.tint(color))
        case .interactive:
            self.glassEffect(.regular.interactive())
        case let .interactiveTinted(color):
            self.glassEffect(.regular.tint(color).interactive())
        }
    }

    /// Apply glass effect with custom shape
    /// - Parameters:
    ///   - variant: The glass variant to use
    ///   - shape: The shape to apply (capsule, circle, rounded rectangle, etc.)
    /// - Returns: View with glass effect and shape
    @available(iOS 26, watchOS 26, *)
    @ViewBuilder
    public func liquidGlass(
        variant: GlassEffectVariant = .regular,
        in shape: some Shape
    ) -> some View {
        // No need for availability check - already enforced by @available
        switch variant {
        case .regular:
            self.glassEffect(.regular, in: shape)
        case .clear:
            self.glassEffect(.clear, in: shape)
        case .identity:
            self.glassEffect(.identity, in: shape)
        case let .regularTinted(color):
            self.glassEffect(.regular.tint(color), in: shape)
        case .interactive:
            self.glassEffect(.regular.interactive(), in: shape)
        case let .interactiveTinted(color):
            self.glassEffect(.regular.tint(color).interactive(), in: shape)
        }
    }

    /// Apply glass effect with ID for morphing animations
    /// - Parameters:
    ///   - id: Unique identifier for morphing
    ///   - namespace: The namespace for matched geometry effect
    /// - Returns: View with glass effect and geometry matching
    @available(iOS 26, watchOS 26, *)
    public func liquidGlassID<ID: Hashable & Sendable>(
        _ id: ID,
        in namespace: Namespace.ID,
        variant: GlassEffectVariant = .regular
    ) -> some View {
        // No need for availability check - already enforced by @available
        self.liquidGlass(variant: variant)
            .glassEffectID(id, in: namespace)
    }
}

// MARK: - LiquidGlassContainer

/// Container for grouping related glass elements (iOS 26)
/// Enables morphing transitions and prevents glass-on-glass sampling
@available(iOS 26, watchOS 26, *)
public struct LiquidGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    public init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(iOS 26, watchOS 26, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            HStack(spacing: spacing) {
                content
            }
            .padding(spacing)
            .background(Material.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.1), radius: 10, y: 5)
        }
    }
}

// MARK: - Button Styles

@available(iOS 26, watchOS 26, *)
extension ButtonStyle where Self == GlassButtonStyle {
    /// Secondary action button with glass background (translucent)
    public static var liquidGlass: GlassButtonStyle {
        GlassButtonStyle(isProminent: false)
    }

    /// Primary action button with glass background (opaque/prominent)
    public static var liquidGlassProminent: GlassButtonStyle {
        GlassButtonStyle(isProminent: true)
    }
}

// MARK: - GlassButtonStyle

@available(iOS 26, watchOS 26, *)
public struct GlassButtonStyle: ButtonStyle {
    let isProminent: Bool

    public func makeBody(configuration: Configuration) -> some View {
        // NOTE: iOS 26 will have .glass and .glassProminent button styles
        // Until then, we simulate with materials
        configuration.label
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(isProminent ? Material.ultraThinMaterial : Material.thinMaterial)
            .clipShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(.spring(response: 0.3), value: configuration.isPressed)
    }
}

// MARK: - FloatingControlBackground

/// Use for controls that float over video content
/// This is maintained for backward compatibility with existing code
struct FloatingControlBackground: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(iOS 26, watchOS 26, *) {
            content
                .liquidGlass(variant: .regular)
        } else {
            content
                .background {
                    if reduceTransparency {
                        RoundedRectangle(cornerRadius: 12)
                        #if os(iOS)
                            .fill(Color(UIColor.secondarySystemBackground))
                        #else
                            .fill(Color(white: 0.1))
                        #endif
                    } else {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Material.ultraThinMaterial)
                    }
                }
        }
    }
}

extension View {
    /// Legacy floating control background (kept for compatibility)
    public func floatingControlBackground() -> some View {
        self.modifier(FloatingControlBackground())
    }
}

// MARK: - Helper Extension

extension View {
    @ViewBuilder
    func `if`(
        _ condition: Bool,
        transform: (Self) -> some View
    ) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}

// MARK: - Preview

#if DEBUG
    @available(iOS 26, watchOS 26, *)
    #Preview("Liquid Glass Examples") {
        ZStack {
            // Background content
            LinearGradient(
                colors: [.blue, .purple],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                // Regular glass
                Text("Regular Glass")
                    .liquidGlass()

                // Interactive glass button
                Button("Interactive Button") {}
                    .liquidGlass(variant: .interactive)

                // Tinted glass
                Text("Tinted Glass")
                    .liquidGlass(variant: .regularTinted(.green))

                // Clear glass
                Text("Clear Glass")
                    .liquidGlass(variant: .clear)

                // Glass container with morphing
                LiquidGlassContainer(spacing: 12) {
                    HStack {
                        Image(systemName: "play.fill")
                        Text("Play")
                    }
                    .liquidGlass()

                    Image(systemName: "pause.fill")
                        .liquidGlass()
                }

                // Button styles
                HStack(spacing: 16) {
                    Button("Secondary") {}
                        .buttonStyle(.liquidGlass)

                    Button("Primary") {}
                        .buttonStyle(.liquidGlassProminent)
                }
            }
            .padding()
        }
    }
#endif
