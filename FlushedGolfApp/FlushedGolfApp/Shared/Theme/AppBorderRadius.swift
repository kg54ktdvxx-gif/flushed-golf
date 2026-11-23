import SwiftUI

// MARK: - AppBorderRadius

// Standardized corner radius tokens for consistent UI elements
// Updated: January 31, 2026

/// Border radius tokens matching Design System v2.0 specifications
enum AppBorderRadius {
    // MARK: - Fixed Radius Values

    /// 4pt - Minimal rounding
    static let xs: CGFloat = 4

    /// 8pt - Small buttons, small cards
    static let sm: CGFloat = 8

    /// 12pt - Standard cards, large buttons
    static let md: CGFloat = 12

    /// 16pt - Large cards, containers
    static let lg: CGFloat = 16

    /// 24pt - Extra large containers
    static let xl: CGFloat = 24

    /// 9999pt - Pill shape (fully rounded)
    static let pill: CGFloat = 9999

    // MARK: - Component-Specific Radius

    /// Standard card corner radius (12pt)
    static let card: CGFloat = 12

    /// Primary button corner radius (12pt) - Updated from design spec
    static let buttonPrimary: CGFloat = 12

    /// Secondary button corner radius (12pt)
    static let buttonSecondary: CGFloat = 12

    /// Icon button corner radius (full circle)
    static let buttonIcon: CGFloat = pill

    /// Input field corner radius (8pt)
    static let input: CGFloat = 8

    /// Badge/pill corner radius (9999pt)
    static let badge: CGFloat = pill

    /// Modal/sheet corner radius (16pt)
    static let modal: CGFloat = 16

    /// Glass container corner radius (16pt)
    static let glass: CGFloat = 16
}

// MARK: - SwiftUI View Extension

extension View {
    /// Apply standard card corner radius with continuous style
    func cardCornerRadius() -> some View {
        self.clipShape(RoundedRectangle(cornerRadius: AppBorderRadius.card, style: .continuous))
    }

    /// Apply button corner radius with continuous style
    func buttonCornerRadius() -> some View {
        self.clipShape(RoundedRectangle(cornerRadius: AppBorderRadius.buttonPrimary, style: .continuous))
    }

    /// Apply pill shape (fully rounded)
    func pillShape() -> some View {
        self.clipShape(Capsule())
    }

    /// Apply custom corner radius from AppBorderRadius
    func cornerRadius(_ radius: CGFloat, style: RoundedCornerStyle = .continuous) -> some View {
        self.clipShape(RoundedRectangle(cornerRadius: radius, style: style))
    }
}

// MARK: - RoundedRectangle Convenience

extension RoundedRectangle {
    /// Standard card shape
    static var card: RoundedRectangle {
        RoundedRectangle(cornerRadius: AppBorderRadius.card, style: .continuous)
    }

    /// Primary button shape
    static var button: RoundedRectangle {
        RoundedRectangle(cornerRadius: AppBorderRadius.buttonPrimary, style: .continuous)
    }

    /// Modal/sheet shape
    static var modal: RoundedRectangle {
        RoundedRectangle(cornerRadius: AppBorderRadius.modal, style: .continuous)
    }

    /// Glass container shape
    static var glass: RoundedRectangle {
        RoundedRectangle(cornerRadius: AppBorderRadius.glass, style: .continuous)
    }
}
