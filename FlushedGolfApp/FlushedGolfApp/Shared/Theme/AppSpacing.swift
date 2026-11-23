import SwiftUI

// MARK: - AppSpacing

// Standardized spacing tokens based on 8pt grid system
// Updated: January 31, 2026

/// Spacing tokens for consistent layout throughout the app
/// Based on 8pt grid system for visual rhythm
enum AppSpacing {
    // MARK: - Fixed Spacing Values

    /// 4pt - Minimum spacing, used for very tight layouts
    static let xs: CGFloat = 4

    /// 8pt - Small spacing, used between related elements
    static let sm: CGFloat = 8

    /// 12pt - Compact spacing, used in dense layouts
    static let md: CGFloat = 12

    /// 16pt - Default spacing, used for most layouts
    static let lg: CGFloat = 16

    /// 24pt - Large spacing, used for section separation
    static let xl: CGFloat = 24

    /// 32pt - Extra large spacing, used for major sections
    static let xxl: CGFloat = 32

    /// 48pt - Huge spacing, used for page-level separation
    static let xxxl: CGFloat = 48

    // MARK: - Semantic Spacing

    /// Standard card padding (16pt)
    static let cardPadding: CGFloat = 16

    /// Standard screen padding (24pt)
    static let screenPadding: CGFloat = 24

    /// Standard grid gap (12pt)
    static let gridGap: CGFloat = 12

    /// Standard list spacing (8pt)
    static let listSpacing: CGFloat = 8

    /// Button horizontal padding (20pt)
    static let buttonHorizontalPadding: CGFloat = 20

    /// Button vertical padding (16pt)
    static let buttonVerticalPadding: CGFloat = 16

    // MARK: - Component-Specific Spacing

    /// Icon and text spacing in buttons (8pt)
    static let iconTextGap: CGFloat = 8

    /// Stack spacing for vertical layouts (16pt)
    static let stackSpacing: CGFloat = 16

    /// Compact stack spacing (12pt)
    static let stackSpacingCompact: CGFloat = 12

    /// Tab bar padding (16pt)
    static let tabBarPadding: CGFloat = 16
}

// MARK: - SwiftUI View Extension

extension View {
    /// Apply standard card padding (16pt)
    func cardPadding() -> some View {
        self.padding(AppSpacing.cardPadding)
    }

    /// Apply standard screen padding (24pt)
    func screenPadding() -> some View {
        self.padding(AppSpacing.screenPadding)
    }

    /// Apply custom spacing from AppSpacing
    func spacing(_ spacing: CGFloat) -> some View {
        self.padding(spacing)
    }
}

// MARK: - Edge Insets Extension

extension EdgeInsets {
    /// Standard card padding
    static var card: EdgeInsets {
        EdgeInsets(
            top: AppSpacing.cardPadding,
            leading: AppSpacing.cardPadding,
            bottom: AppSpacing.cardPadding,
            trailing: AppSpacing.cardPadding
        )
    }

    /// Standard screen padding
    static var screen: EdgeInsets {
        EdgeInsets(
            top: AppSpacing.screenPadding,
            leading: AppSpacing.screenPadding,
            bottom: AppSpacing.screenPadding,
            trailing: AppSpacing.screenPadding
        )
    }

    /// Button padding
    static var button: EdgeInsets {
        EdgeInsets(
            top: AppSpacing.buttonVerticalPadding,
            leading: AppSpacing.buttonHorizontalPadding,
            bottom: AppSpacing.buttonVerticalPadding,
            trailing: AppSpacing.buttonHorizontalPadding
        )
    }
}
