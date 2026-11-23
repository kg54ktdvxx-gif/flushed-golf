import SwiftUI

// MARK: - AppTypography

// Provides Dynamic Type support while maintaining design consistency
// Updated: January 31, 2026
//
// NOTE: Design System v2.0 specifies Lexend font family (Google Fonts).
// To enable Lexend:
// 1. Download Lexend fonts from Google Fonts (https://fonts.google.com/specimen/Lexend)
// 2. Add .ttf/.otf files to the project
// 3. Add fonts to Info.plist under "Fonts provided by application"
// 4. Set useLexendFont = true below
//
// Until Lexend is added, we use system fonts with .rounded design for similar aesthetic.

/// Typography styles that support Dynamic Type accessibility
enum AppTypography {
    // MARK: - Configuration

    /// Set to true when Lexend font files are bundled with the app
    private static let useLexendFont = true

    // MARK: - Font Helpers

    /// Create a font with Lexend or fallback to system font
    private static func lexend(size: CGFloat, weight: Font.Weight) -> Font {
        if useLexendFont {
            .custom("Lexend", size: size)
                .weight(weight)
        } else {
            .system(size: size, weight: weight, design: .rounded)
        }
    }

    // MARK: - Title Styles

    /// Large title - 28pt bold (used for page headers like "Good Morning, Golfer")
    static var largeTitle: Font {
        lexend(size: 28, weight: .bold).leading(.tight)
    }

    /// Title 1 - 24pt bold (used for section headers)
    static var title1: Font {
        lexend(size: 24, weight: .bold)
    }

    /// Title 2 - 22pt bold
    static var title2: Font {
        lexend(size: 22, weight: .bold)
    }

    /// Title 3 - 20pt bold
    static var title3: Font {
        lexend(size: 20, weight: .bold)
    }

    // MARK: - Headline Styles

    /// Headline - 18pt bold (used for card titles, nav bar)
    static var headline: Font {
        lexend(size: 18, weight: .bold)
    }

    /// Subheadline - 16pt semibold
    static var subheadline: Font {
        lexend(size: 16, weight: .semibold)
    }

    // MARK: - Body Styles

    /// Body - 16pt regular
    static var body: Font {
        lexend(size: 16, weight: .regular)
    }

    /// Body bold - 16pt bold
    static var bodyBold: Font {
        lexend(size: 16, weight: .bold)
    }

    /// Callout - 14pt medium
    static var callout: Font {
        lexend(size: 14, weight: .medium)
    }

    /// Callout bold - 14pt bold
    static var calloutBold: Font {
        lexend(size: 14, weight: .bold)
    }

    // MARK: - Caption Styles

    /// Caption 1 - 12pt medium (used for timestamps, metadata)
    static var caption1: Font {
        lexend(size: 12, weight: .medium)
    }

    /// Caption 1 bold - 12pt bold
    static var caption1Bold: Font {
        lexend(size: 12, weight: .bold)
    }

    /// Caption 2 - 10pt medium (used for labels, badges)
    static var caption2: Font {
        lexend(size: 10, weight: .medium)
    }

    /// Caption 2 bold - 10pt bold (used for category labels)
    static var caption2Bold: Font {
        lexend(size: 10, weight: .bold)
    }

    // MARK: - Metric Styles (Numeric displays)

    /// Large metric - 40pt bold rounded (used for stats like "112 MPH")
    static var metricLarge: Font {
        .system(size: 40, weight: .bold, design: .rounded)
    }

    /// Medium metric - 36pt black rounded
    static var metricMedium: Font {
        .system(size: 36, weight: .black, design: .rounded)
    }

    /// Small metric - 32pt bold rounded
    static var metricSmall: Font {
        .system(size: 32, weight: .bold, design: .rounded)
    }

    /// Metric label - 11pt bold (used for "MPH", "SWINGS TODAY")
    static var metricLabel: Font {
        lexend(size: 11, weight: .bold)
    }

    // MARK: - Design System v2.0 Aliases

    /// Display - 34pt bold (Design System v2.0 spec for hero text)
    static var flushedDisplay: Font {
        lexend(size: 34, weight: .bold)
    }

    /// Title - 22pt bold (Design System v2.0 spec for section headers)
    static var flushedTitle: Font {
        lexend(size: 22, weight: .bold)
    }

    /// Headline - 17pt semibold (Design System v2.0 spec for card titles)
    static var flushedHeadline: Font {
        lexend(size: 17, weight: .semibold)
    }

    /// Body - 15pt regular (Design System v2.0 spec for descriptions)
    static var flushedBody: Font {
        lexend(size: 15, weight: .regular)
    }

    /// Caption - 13pt regular (Design System v2.0 spec for timestamps)
    static var flushedCaption: Font {
        lexend(size: 13, weight: .regular)
    }

    /// Overline - 10pt bold (Design System v2.0 spec for category labels)
    static var flushedOverline: Font {
        lexend(size: 10, weight: .bold)
    }
}

// MARK: - ScaledMetrics

/// Provides scaled metric values for Dynamic Type support
/// Use these for padding, spacing, and icon sizes that should scale with accessibility settings
struct ScaledMetrics {
    @ScaledMetric(relativeTo: .body) var iconSmall: CGFloat = 16
    @ScaledMetric(relativeTo: .body) var iconMedium: CGFloat = 20
    @ScaledMetric(relativeTo: .body) var iconLarge: CGFloat = 24
    @ScaledMetric(relativeTo: .body) var iconXLarge: CGFloat = 32

    @ScaledMetric(relativeTo: .body) var paddingSmall: CGFloat = 8
    @ScaledMetric(relativeTo: .body) var paddingMedium: CGFloat = 16
    @ScaledMetric(relativeTo: .body) var paddingLarge: CGFloat = 24

    @ScaledMetric(relativeTo: .body) var buttonHeight: CGFloat = 48
    @ScaledMetric(relativeTo: .body) var cardCornerRadius: CGFloat = 16
}

extension EnvironmentValues {
    @Entry var scaledMetrics: ScaledMetrics = .init()
}

// MARK: - Font Extension for Semantic Access

extension Font {
    /// Access app typography styles
    static var app: AppTypography.Type {
        AppTypography.self
    }
}

// MARK: - Text Style Modifiers

extension View {
    /// Apply large title style with tracking
    func largeTitleStyle() -> some View {
        self
            .font(AppTypography.largeTitle)
            .tracking(-0.5)
    }

    /// Apply headline style
    func headlineStyle() -> some View {
        self
            .font(AppTypography.headline)
    }

    /// Apply body style
    func bodyStyle() -> some View {
        self
            .font(AppTypography.body)
    }

    /// Apply caption style with tracking
    func captionStyle(bold: Bool = false) -> some View {
        self
            .font(bold ? AppTypography.caption1Bold : AppTypography.caption1)
    }

    /// Apply metric display style
    func metricStyle(size: MetricSize = .medium) -> some View {
        let font: Font = switch size {
        case .large: AppTypography.metricLarge
        case .medium: AppTypography.metricMedium
        case .small: AppTypography.metricSmall
        }
        return self
            .font(font)
            .tracking(-1)
    }

    /// Apply uppercase label style (for "MPH", "SWINGS TODAY", etc.)
    func labelStyle() -> some View {
        self
            .font(AppTypography.metricLabel)
            .tracking(0.5)
            .textCase(.uppercase)
    }
}

// MARK: - MetricSize

enum MetricSize {
    case large
    case medium
    case small
}

// MARK: - Previews

#Preview("Typography Samples") {
    ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            Group {
                Text("Large Title")
                    .font(AppTypography.largeTitle)

                Text("Title 1")
                    .font(AppTypography.title1)

                Text("Title 2")
                    .font(AppTypography.title2)

                Text("Headline")
                    .font(AppTypography.headline)

                Text("Subheadline")
                    .font(AppTypography.subheadline)

                Text("Body")
                    .font(AppTypography.body)

                Text("Callout")
                    .font(AppTypography.callout)

                Text("Caption 1")
                    .font(AppTypography.caption1)

                Text("Caption 2")
                    .font(AppTypography.caption2)
            }
            .foregroundStyle(.white)

            Divider()

            Text("112")
                .font(AppTypography.metricLarge)
                .foregroundStyle(AppColors.Studio.accent)

            Text("MPH")
                .labelStyle()
                .foregroundStyle(AppColors.textTertiary)
        }
        .padding()
    }
    .background(AppColors.backgroundDark)
}
