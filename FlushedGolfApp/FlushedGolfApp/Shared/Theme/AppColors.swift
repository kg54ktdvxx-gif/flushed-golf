import SwiftUI

// MARK: - AppColors

// Updated: January 23, 2026
// See: Docs/DESIGN.md
//
// November 2026: the app runs dark (FlushedGolfApp.swift). The light tokens below carry a dark
// variant from the Studio palette, so the older cream-and-white screens go dark with everything else
// and the light look is one switch away.

enum AppColors {
    // MARK: - Primary Brand Colors

    /// Primary - Main brand color, CTAs, highlights. Lighter when dark so it reads as text and icons on
    /// the graphite ground (4.6:1) while white text on it still reads (4.3:1).
    static let flushedPrimary = Color(light: Color(hex: Brand.config.primaryColor), dark: Color(hex: 0x2E8B57))

    /// Primary Dark - Pressed/active states
    static let flushedPrimaryDark = Color(hex: Brand.config.primaryDarkColor)

    // MARK: - Background Colors

    /// Background Dark - Main screen background (cream in the light look, despite the name)
    static let backgroundDark = Color(light: Color(hex: Brand.config.backgroundDarkColor), dark: Studio.ground)

    /// Background Light - Main light mode background
    static let backgroundLight = Color(light: Color(hex: Brand.config.backgroundLightColor), dark: Studio.ground)

    // MARK: - Semantic Colors

    /// Success indicator
    static let success = Color(light: Color(hex: Brand.config.successColor), dark: Studio.accent)

    /// Warning indicator
    static let warning = Color(hex: 0xB7791F)

    /// Error indicator
    static let error = Color(hex: 0xC53030)

    /// Info/links
    static let info = Color(hex: 0x3B82F6)

    // MARK: - Text Colors

    /// Primary text - Dark on light
    static let textPrimary = Color(light: Color(hex: 0x1A1A1A), dark: Studio.textPrimary)

    /// Secondary text - 50% dark
    static let textSecondary = Color(light: Color(hex: 0x1A1A1A).opacity(0.50), dark: Studio.textSecondary)

    /// Tertiary text - 35% dark
    static let textTertiary = Color(light: Color(hex: 0x1A1A1A).opacity(0.35), dark: Studio.textTertiary)

    /// Muted text - 25% dark
    static let textMuted = Color(light: Color(hex: 0x1A1A1A).opacity(0.25), dark: Color(hex: 0x5E676C))

    // MARK: - Surface Colors

    /// Card background - Solid white
    static let surfaceCard = Color(light: .white, dark: Studio.surface)

    /// Card hover state - Slight warm tint
    static let surfaceCardHover = Color(light: Color(hex: 0xF7F4EF), dark: Studio.surfaceRaised)

    /// Default border - 6% black
    static let surfaceBorder = Color(light: Color.black.opacity(0.06), dark: Studio.hairline)

    /// Card shadow - 6% black
    static let cardShadow = Color(light: Color.black.opacity(0.06), dark: Color.black.opacity(0.35))

    /// Tab bar top border - 8% black
    static let tabBarBorder = Color(light: Color.black.opacity(0.08), dark: Studio.hairline)

    /// Active/highlighted border - 20% primary
    static let surfaceBorderActive = Color(hex: Brand.config.primaryColor).opacity(0.20)

    /// Input field background - Slightly lighter than background
    static let surfaceInput = Color(light: Color(hex: Brand.config.surfaceInputColor), dark: Studio.surfaceRaised)

    /// Golf course gradient start
    static let placeholderGradientStart = Color(hex: Brand.config.gradientStartColor)

    /// Golf course gradient end
    static let placeholderGradientEnd = Color(hex: Brand.config.gradientEndColor)

    // MARK: - Phase Colors (Timeline Markers)

    static let phaseAddress = Color(hex: 0x3B82F6) // Blue - Starting position
    static let phaseToeUp = Color(hex: 0x8B5CF6) // Purple - Early backswing
    static let phaseMidBack = Color(hex: 0xA855F7) // Violet - Halfway back
    static let phaseTop = Color(hex: 0xF97316) // Orange - Top of backswing (KEY)
    static let phaseMidDown = Color(hex: 0xEAB308) // Yellow - Transition
    static let phaseImpact = Color(hex: 0xEF4444) // Red - Ball contact (KEY)
    static let phaseFollow = Color(hex: 0x10B981) // Green - Post-impact
    static let phaseFinish = Color(hex: 0x06B6D4) // Cyan - Final position (KEY)

    // MARK: - Overlay Colors

    /// Skeleton pose visualization - Primary color
    static let skeletonOverlay = Color(hex: Brand.config.primaryColor)

    /// Club head trail - Primary color
    static let clubTrail = Color(hex: Brand.config.primaryColor)

    /// Current position marker - Red
    static let currentPosition = Color(hex: 0xEF4444)

    /// Swing plane visualization - 30% blue
    static let swingPlane = Color(hex: 0x3B82F6).opacity(0.3)

    /// Impact glow effect
    static let impactGlow = Color(hex: Brand.config.primaryColor).opacity(0.60)

    // MARK: - Pro Theme (XView Style)

    /// Deep Navy Background - High contrast for 3D
    static let proBackground = Color(hex: 0x050810)

    /// Dark Glass Surface - For overlays
    static let proSurface = Color(hex: 0x151A28).opacity(0.9)

    /// Accent Yellow/Gold - Pro highlights
    static let proAccent = Color(hex: Brand.config.accentGoldColor)

    // MARK: - Studio (dark review workspace, Nov 2026)

    /// Graphite palette for the swing review workspace. Overlays are the content, so the chrome stays
    /// neutral and dark; colour is reserved for data (club path speed, phases, drawings).
    enum Studio {
        /// Page ground behind the video and controls
        static let ground = Color(hex: 0x0B0D0F)
        /// Buttons, rails and cards
        static let surface = Color(hex: 0x15181B)
        /// Raised surface inside a card or sheet
        static let surfaceRaised = Color(hex: 0x1D2125)
        /// Hairline border on surfaces
        static let hairline = Color.white.opacity(0.08)
        static let textPrimary = Color(hex: 0xF2F4F5)
        static let textSecondary = Color(hex: 0xA3ABB1)
        static let textTertiary = Color(hex: 0x7C858B)
        /// Positive values and active switches
        static let accent = Color(hex: 0x5BC48A)
        /// Top of the backswing and the playhead
        static let gold = Color(hex: 0xD4B26A)
        /// Impact
        static let impact = Color(hex: 0xFF8A3D)
        /// Club path, slow → fast
        static let pathSlow = Color(hex: 0x64B5F6)
        static let pathMid = Color(hex: 0xFFE082)
        static let pathFast = Color(hex: 0xFF8A3D)
        /// Selected state on a rail button
        static let selection = Color.white.opacity(0.14)
    }

    // MARK: - Skeleton 3D Colors (Biomechanics Convention: Left=Blue, Right=Pink, Spine=Gold)

    /// Spine & Torso - Gold/Yellow
    static let skeletonTorso = Color(hex: 0xE8C840)

    /// Left Arm - Blue
    static let skeletonLeftArm = Color(hex: 0x5CACEE)

    /// Right Arm - Pink/Salmon
    static let skeletonRightArm = Color(hex: 0xFF6B8A)

    /// Left Leg - Blue
    static let skeletonLeftLeg = Color(hex: 0x5CACEE)

    /// Right Leg - Pink/Salmon
    static let skeletonRightLeg = Color(hex: 0xFF6B8A)

    /// Head - Orange (distinctive landmark)
    static let skeletonHead = Color(hex: 0xFFA500)

    /// Torso fill polygon - Gold with transparency
    static let skeletonTorsoFill = Color(hex: 0xE8C840).opacity(0.25)

    /// Legacy aliases for any callers still using the old names
    @available(*, deprecated, renamed: "skeletonLeftArm")
    static let skeletonArms = skeletonLeftArm

    @available(*, deprecated, renamed: "skeletonLeftLeg")
    static let skeletonLegs = skeletonLeftLeg

    // MARK: - Analysis Overlays

    /// Center of Mass Dot - Yellow
    static let comDot = Color(hex: 0xFFD700)

    /// Center of Mass Drop Line - White (Opacity)
    static let comLine = Color.white.opacity(0.5)

    // MARK: - Legacy Compatibility (deprecated)

    @available(*, deprecated, renamed: "flushedPrimary")
    static let fairwayGreen = flushedPrimary

    @available(*, deprecated, renamed: "info")
    static let skyBlue = info

    @available(*, deprecated, renamed: "warning")
    static let impactOrange = warning

    @available(*, deprecated, renamed: "error")
    static let impactRed = error
}

// MARK: - Color Extension for Hex

extension Color {
    /// One value in the light look, another in the dark
    init(light: Color, dark: Color) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }

    init(hex: UInt, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    /// Initialize from hex string (e.g., "#13EC5B" or "13EC5B")
    init(hex string: String) {
        var hexString = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if hexString.hasPrefix("#") {
            hexString.removeFirst()
        }

        guard let hexValue = UInt(hexString, radix: 16) else {
            self = .clear
            return
        }

        self.init(hex: hexValue)
    }
}

// MARK: - Semantic Color Aliases

extension AppColors {
    /// Primary action button color
    static var primary: Color {
        flushedPrimary
    }

    /// Secondary action button color
    static var secondary: Color {
        info
    }

    /// Call-to-action color
    static var cta: Color {
        flushedPrimary
    }

    /// Recording indicator color
    static var recording: Color {
        error
    }
}

// MARK: - Phase Color Helper

extension AppColors {
    /// Get color for a swing phase by name
    /// Use this when you have a phase string rather than SwingPhase type
    static func phaseColor(for phaseName: String) -> Color {
        switch phaseName.lowercased() {
        case "address": phaseAddress
        case "toeup", "toe up": phaseToeUp
        case "midback", "mid back": phaseMidBack
        case "top": phaseTop
        case "middown", "mid down": phaseMidDown
        case "impact": phaseImpact
        case "follow": phaseFollow
        case "finish": phaseFinish
        default: textTertiary
        }
    }
}
