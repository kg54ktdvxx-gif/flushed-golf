import SwiftUI

// MARK: - UserPreferences

/// User preferences for app settings and overlay toggles
/// Uses @AppStorage for automatic persistence across app launches
@MainActor
final class UserPreferences {
    /// Shared instance for global access
    static let shared = UserPreferences()

    // MARK: - Key Constants

    /// Centralized key constants to prevent string duplication across views.
    /// Use these with @AppStorage in SwiftUI views that need reactive updates.
    enum Keys {
        static let onboardingComplete = "onboardingComplete"
        static let enableHaptics = "enableHaptics"
        /// Clips play their own sound in the review and in Compare (users' request, 5 Dec 2026)
        static let reviewSound = "reviewSoundOn"
    }

    // MARK: - Onboarding & Profile

    /// Clips play their own sound when reviewed: one setting for every swing, on until the golfer
    /// turns it off with the review's Sound tool (users' request, 5 Dec 2026)
    @AppStorage(Keys.reviewSound) var reviewSoundOn = true

    /// Whether onboarding has been completed
    @AppStorage(Keys.onboardingComplete) var onboardingComplete = false

    /// Person height in meters for 3D pose scaling (0 = not set, uses 1.75m default)
    /// Set via Settings or Fitting flow. Improves 3D skeleton accuracy.
    @AppStorage("personHeightMeters") private var _personHeightMeters: Double = 0

    /// Person height in meters, or nil if not set (defaults to 1.75m in pipeline)
    var personHeightMeters: Float? {
        get { _personHeightMeters > 0 ? Float(_personHeightMeters) : nil }
        set { _personHeightMeters = Double(newValue ?? 0) }
    }

    /// User's playing handedness (stored as string)
    @AppStorage("user_handedness") private var handednessRaw: String = "right"

    /// User's skill level (stored as string)
    @AppStorage("user_skill_level") private var skillLevelRaw: String = "intermediate"

    /// User's primary improvement goal (stored as string)
    @AppStorage("user_primary_goal") private var primaryGoalRaw: String = "general"

    /// Computed property for handedness enum
    var handedness: Handedness {
        get { Handedness(rawValue: handednessRaw) ?? .right }
        set { handednessRaw = newValue.rawValue }
    }

    /// Computed property for skill level enum
    var skillLevel: SkillLevel {
        get { SkillLevel(rawValue: skillLevelRaw) ?? .intermediate }
        set { skillLevelRaw = newValue.rawValue }
    }

    /// Computed property for primary goal enum
    var primaryGoal: PrimaryGoal {
        get { PrimaryGoal(rawValue: primaryGoalRaw) ?? .general }
        set { primaryGoalRaw = newValue.rawValue }
    }

    // MARK: - Overlay Settings

    /// Whether skeleton overlay is enabled by default (ON - primary analysis tool)
    @AppStorage("showSkeleton") var showSkeleton = true

    /// Whether the club path is shown by default (ON since 15 Nov 2026: it is what a golfer opens a swing to see)
    @AppStorage("showClubTrail") var showClubTrail = true

    /// Whether ball overlay is shown by default (OFF - user can toggle)
    @AppStorage("showBall") var showBall = false

    /// Whether ball flight trajectory overlay is enabled (OFF - user can toggle)
    @AppStorage("showBallFlight") var showBallFlight = false

    /// Whether the swing plane line is drawn. ON since 17 Nov 2026: from behind, the line from
    /// the ball through the hands at address is drawn without being asked for, as Swing Replay
    /// does. A new key, so the old default (off) stored on a phone does not keep it hidden.
    @AppStorage("showSwingPlaneLine") var showSwingPlane = true

    /// Whether spine angle reference line is enabled (OFF - user can toggle)
    @AppStorage("showSpineAngle") var showSpineAngle = false

    /// Whether shot tracer overlay is enabled (OFF - user can toggle)
    @AppStorage("showShotTracer") var showShotTracer = false

    /// Whether ghost (pro comparison) overlay is enabled (OFF - user can toggle)
    @AppStorage("showGhostOverlay") var showGhostOverlay = false

    /// Last selected club category for swing plane analysis
    @AppStorage("lastClubCategory") var lastClubCategory: String = "mid_iron"

    /// Whether to show swing plane angle labels
    @AppStorage("showSwingPlaneLabels") var showSwingPlaneLabels = false

    /// Whether to show swing plane corridor fill
    @AppStorage("showSwingPlaneCorridor") var showSwingPlaneCorridor = true

    /// Whether to show shaft line in club trail overlay
    @AppStorage("showClubShaft") var showClubShaft = true

    /// Whether to auto-open swings after processing completes
    @AppStorage("autoOpenProcessedSwing") var autoOpenProcessedSwing = false

    /// Default playback speed (0.25, 0.5, 0.75, 1.0)
    @AppStorage("defaultPlaybackSpeed") var defaultPlaybackSpeed: Double = 0.5

    /// Whether to enable haptic feedback
    @AppStorage(Keys.enableHaptics) var enableHaptics = true

    /// Whether AI Voice Coach is enabled
    @AppStorage("isVoiceCoachEnabled") var isVoiceCoachEnabled = false

    /// Whether to auto-detect swing faults
    @AppStorage("autoDetectFaults") var autoDetectFaults = true

    /// Whether to show kinematic sequence chart
    @AppStorage("showKinematicSequence") var showKinematicSequence = false

    /// Whether to show shot prediction
    @AppStorage("showShotPrediction") var showShotPrediction = true

    /// Whether golfer is left-handed (affects body tracking interpretation)
    /// Default: false (right-handed)
    @AppStorage("isLeftHanded") var isLeftHanded = false

    // MARK: - Units & Display

    /// Temperature unit preference (true = Celsius, false = Fahrenheit)
    @AppStorage("useCelsius") var useCelsius = false

    /// Handedness detection mode
    /// - auto: Detect from swing analysis (experimental)
    /// - manual: Use isLeftHanded setting
    @AppStorage("handednessMode") var handednessMode: HandednessMode = .manual

    // MARK: - Developer Settings

    /// Enable verbose debug logging (DEBUG builds only)
    /// Shows detailed logs for camera, playback, processing
    @AppStorage("verboseLogging") var verboseLogging = false

    /// Developer: draw the raw Pass 1 club detections instead of the processed trail
    @AppStorage("showRawClubTrail") var showRawClubTrail = false

    private init() {}
}

// MARK: - HandednessMode

enum HandednessMode: String, CaseIterable {
    case auto
    case manual

    var displayName: String {
        switch self {
        case .auto: "Auto-detect"
        case .manual: "Manual"
        }
    }
}

// MARK: - UserPreferences.Handedness

extension UserPreferences {
    enum Handedness: String, CaseIterable, Identifiable {
        case right
        case left

        var id: String {
            rawValue
        }

        var displayName: String {
            switch self {
            case .right: "Right-Handed"
            case .left: "Left-Handed"
            }
        }

        var icon: String {
            switch self {
            case .right: "hand.point.right.fill"
            case .left: "hand.point.left.fill"
            }
        }
    }
}

// MARK: - UserPreferences.SkillLevel

extension UserPreferences {
    enum SkillLevel: String, CaseIterable, Identifiable {
        case beginner
        case intermediate
        case advanced
        case pro

        var id: String {
            rawValue
        }

        var displayName: String {
            switch self {
            case .beginner: "Beginner"
            case .intermediate: "Intermediate"
            case .advanced: "Advanced"
            case .pro: "Pro/Scratch"
            }
        }

        var description: String {
            switch self {
            case .beginner: "New to golf or high handicap (25+)"
            case .intermediate: "Consistent swing, mid handicap (15-24)"
            case .advanced: "Low handicap, competitive (5-14)"
            case .pro: "Scratch or professional (0-4)"
            }
        }

        var icon: String {
            switch self {
            case .beginner: "1.circle.fill"
            case .intermediate: "2.circle.fill"
            case .advanced: "3.circle.fill"
            case .pro: "star.circle.fill"
            }
        }
    }
}

// MARK: - UserPreferences.PrimaryGoal

extension UserPreferences {
    enum PrimaryGoal: String, CaseIterable, Identifiable {
        case fixSlice = "fix_slice"
        case addDistance = "add_distance"
        case consistency
        case tempo
        case general

        var id: String {
            rawValue
        }

        var displayName: String {
            switch self {
            case .fixSlice: "Fix My Slice/Hook"
            case .addDistance: "Add Distance"
            case .consistency: "More Consistency"
            case .tempo: "Better Tempo"
            case .general: "General Improvement"
            }
        }

        var icon: String {
            switch self {
            case .fixSlice: "arrow.turn.up.right"
            case .addDistance: "arrow.up.forward"
            case .consistency: "target"
            case .tempo: "metronome"
            case .general: "chart.line.uptrend.xyaxis"
            }
        }
    }
}
