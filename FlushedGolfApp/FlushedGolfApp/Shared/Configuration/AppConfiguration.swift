import Foundation

// MARK: - AppConfiguration

/// Centralized configuration for all app settings
/// Eliminates hardcoded values scattered across the codebase
enum AppConfiguration {
    // MARK: - Environment Detection

    enum Environment {
        case debug
        case testFlight
        case appStore

        static var current: Environment {
            #if DEBUG
                return .debug
            #else
                if Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" {
                    return .testFlight
                }
                return .appStore
            #endif
        }

        var isProduction: Bool {
            self == .appStore
        }

        var allowsDebugFeatures: Bool {
            self == .debug
        }
    }

    // MARK: - ML Configuration

    enum ML {
        /// Confidence threshold for pose detection
        static let poseConfidenceThreshold: Float = 0.3

        /// Confidence threshold for club detection
        static let clubConfidenceThreshold: Float = 0.20

        /// Confidence threshold for ball detection
        static let ballConfidenceThreshold: Float = 0.5

        /// Confidence threshold for phase detection
        static let phaseConfidenceThreshold: Float = 0.6

        /// IOU threshold for non-maximum suppression
        static let iouThreshold: Float = 0.45

        /// Keypoint model name
        static let keypointModelName = "yolo26_club_keypoints_v1"

        /// Segmentation model name (fallback)
        static let segmentationModelName = "yolo26_club_v2"

        // MARK: Live Overlay Thresholds

        /// Confidence threshold for live pose overlay display
        static let liveOverlayPoseConfidence: Float = 0.4

        /// Confidence threshold for live club overlay display
        static let liveOverlayClubConfidence: Float = 0.3

        /// Minimum confidence for Vision-enhanced club tracking
        static let visionEnhancedClubConfidence: Float = 0.5

        /// Score threshold for hand detection
        static let handDetectionThreshold: Float = 0.5

        // MARK: Biomechanics Thresholds

        /// Minimum shoulder angle for valid pose
        static let minShoulderAngle: Float = 10.0

        /// Maximum shoulder angle for valid pose
        static let maxShoulderAngle: Float = 170.0

        /// Minimum hip rotation for swing start
        static let minHipRotation: Float = 5.0

        /// Maximum valid hip rotation
        static let maxHipRotation: Float = 90.0

        // MARK: Ball Flight Physics

        /// Gravity constant (m/s²)
        static let gravity: Float = 9.81

        /// Air density at sea level (kg/m³)
        static let airDensity: Float = 1.225

        /// Golf ball mass (kg)
        static let ballMass: Float = 0.04593

        /// Golf ball diameter (m)
        static let ballDiameter: Float = 0.04267
    }

    // MARK: - Capture Configuration

    enum Capture {
        /// Default camera frame rate for recording
        static let defaultFrameRate: Double = 240

        /// Maximum frame rate for analysis operations
        static let maxAnalysisFrameRate: Double = 60

        // MARK: Thermal Adaptation Frame Rates

        // The owner, 29 Nov 2026: "I never want to reduce what we capture and prefer not to drop
        // fps when possible". 240 holds at iOS's first heat level; the camera steps down only at
        // the serious level. On 25 Nov in the sun 240 held while warm dropped frames; the film log
        // counts the missing frames of each swing, so that is measured, not assumed.

        /// Frame rate for fair thermal state: the full rate
        static let thermalFairFrameRate: Double = 240

        /// Frame rate for serious thermal state
        static let thermalSeriousFrameRate: Double = 120

        /// Frame rate for critical thermal state (filming is blocked there)
        static let thermalCriticalFrameRate: Double = 60

        /// Interval between frames sent to remote devices
        static let streamInterval: TimeInterval = 0.05

        /// Pre-roll duration before swing detection trigger
        static let preRollDuration: TimeInterval = 2.0

        /// Post-roll duration after swing completion
        static let postRollDuration: TimeInterval = 3.0

        /// Minimum recording duration
        static let minimumRecordingDuration: TimeInterval = 1.0

        /// Maximum recording duration
        static let maximumRecordingDuration: TimeInterval = 30.0

        // MARK: Hand Signal Detection

        /// Duration hand must be held steady to confirm signal (seconds)
        static let handSignalHoldDuration: TimeInterval = 1.5

        /// Countdown duration after hand signal confirmed (seconds)
        static let handSignalCountdownSeconds: Int = 3

        /// Interval between countdown ticks (seconds)
        static let countdownTickInterval: TimeInterval = 1.0

        /// Delay before audio feedback (seconds)
        static let audioFeedbackDelay: TimeInterval = 0.1

        // MARK: Auto Swing Detection

        /// Motion velocity threshold to detect swing start (normalized)
        static let swingMotionVelocityThreshold: Float = 0.15

        /// Minimum frames of stillness before swing detection
        static let minStillnessFrames: Int = 10

        /// Frame skip count for live detection (process every Nth frame)
        static let liveDetectionFrameSkip: Int = 4

        /// Maximum trail points retained for club tracking
        static let maxClubTrailPoints: Int = 50

        // MARK: Camera Setup

        /// Delay for camera session configuration (seconds)
        static let sessionConfigurationDelay: TimeInterval = 0.1

        /// Video stabilization settling time (seconds)
        static let stabilizationSettleTime: TimeInterval = 0.5

        /// Camera zoom factor for golf capture
        static let defaultZoomFactor: CGFloat = 1.0

        /// Maximum zoom factor allowed
        static let maxZoomFactor: CGFloat = 3.0
    }

    // MARK: - Playback Configuration

    enum Playback {
        /// Default playback speed
        static let defaultSpeed: Double = 0.5

        /// Available playback speeds
        static let availableSpeeds: [Double] = [0.1, 0.25, 0.5, 0.75, 1.0]

        /// Frame step size for scrubbing
        static let frameStepSize: Int = 1
    }

    // MARK: - Performance Configuration

    enum Performance {
        /// Maximum concurrent ML tasks
        static let maxConcurrentMLTasks: Int = 4

        /// Frame throttle interval (seconds)
        static let frameThrottleInterval: TimeInterval = 1.0 / 60.0

        /// Buffer pool size for CVPixelBuffer reuse
        static let bufferPoolSize: Int = 10

        /// Cache expiration time (seconds)
        static let cacheExpirationTime: TimeInterval = 3600 // 1 hour
    }

    // MARK: - API Configuration (Future)

    enum API {
        /// Base URL for API requests
        static var baseURL: URL? {
            switch Environment.current {
            case .debug:
                URL(string: "https://api-dev.flushedgolf.com")
            case .testFlight:
                URL(string: "https://api-staging.flushedgolf.com")
            case .appStore:
                URL(string: "https://api.flushedgolf.com")
            }
        }

        /// API request timeout
        static let requestTimeout: TimeInterval = 30.0
    }

    // MARK: - Storage Configuration

    enum Storage {
        /// Maximum number of cached swings
        static let maxCachedSwings: Int = 100

        /// Export file retention period (seconds)
        static let exportRetentionPeriod: TimeInterval = 86400 // 24 hours

        /// Thumbnail cache size limit (bytes)
        static let thumbnailCacheSizeLimit: Int = 50_000_000 // 50 MB
    }

    // MARK: - UI Configuration

    enum UI {
        /// Auto-hide delay for UI controls
        static let autoHideDelay: TimeInterval = 3.0

        /// Animation duration for standard transitions
        static let standardAnimationDuration: TimeInterval = 0.3

        /// Haptic feedback intensity (0-1)
        static let hapticIntensity: Float = 0.8

        /// Quick animation duration (fast feedback)
        static let quickAnimationDuration: TimeInterval = 0.15

        /// Slow animation duration (emphasis)
        static let slowAnimationDuration: TimeInterval = 0.5

        /// Spring animation damping
        static let springDamping: Double = 0.7

        /// Spring animation response
        static let springResponse: Double = 0.3

        // MARK: Overlay Rendering

        /// Skeleton joint radius (points)
        static let skeletonJointRadius: CGFloat = 6.0

        /// Skeleton bone line width (points)
        static let skeletonBoneWidth: CGFloat = 3.0

        /// Club trail line width (points)
        static let clubTrailWidth: CGFloat = 4.0

        /// Club trail glow radius (points)
        static let clubTrailGlowRadius: CGFloat = 8.0

        /// Phase marker height (points)
        static let phaseMarkerHeight: CGFloat = 24.0

        /// Phase marker width (points)
        static let phaseMarkerWidth: CGFloat = 2.0

        /// Ball flight tracer width (points)
        static let ballTracerWidth: CGFloat = 3.0

        /// Ball flight tracer glow radius (points)
        static let ballTracerGlowRadius: CGFloat = 6.0

        // MARK: Gesture Recognition

        /// Minimum drag distance to trigger seek (points)
        static let seekDragThreshold: CGFloat = 10.0

        /// Double-tap timeout (seconds)
        static let doubleTapTimeout: TimeInterval = 0.3

        /// Long press duration (seconds)
        static let longPressDuration: TimeInterval = 0.5

        /// Pinch zoom sensitivity
        static let pinchZoomSensitivity: CGFloat = 1.0
    }

    // MARK: - Haptics Configuration

    enum Haptics {
        /// Phase transition haptic intensity (0-1)
        static let phaseTransitionIntensity: Float = 0.6

        /// Impact phase haptic intensity (0-1)
        static let impactIntensity: Float = 1.0

        /// Scrub tick haptic intensity (0-1)
        static let scrubTickIntensity: Float = 0.3

        /// Recording start haptic intensity (0-1)
        static let recordingStartIntensity: Float = 0.8

        /// Recording stop haptic intensity (0-1)
        static let recordingStopIntensity: Float = 0.5

        /// Countdown tick haptic intensity (0-1)
        static let countdownTickIntensity: Float = 0.4

        /// Error haptic intensity (0-1)
        static let errorIntensity: Float = 0.9

        /// Success haptic intensity (0-1)
        static let successIntensity: Float = 0.7

        /// Haptic sharpness for soft feedback (0-1)
        static let softSharpness: Float = 0.3

        /// Haptic sharpness for sharp feedback (0-1)
        static let sharpSharpness: Float = 0.8

        /// Haptic decay for transient events (seconds)
        static let transientDecay: Float = 0.1

        /// Haptic attack for continuous events (seconds)
        static let continuousAttack: Float = 0.05
    }

}

// MARK: - Convenience Extensions

extension AppConfiguration {
    /// Check if running in debug mode
    static var isDebug: Bool {
        Environment.current == .debug
    }

    /// Check if running in production
    static var isProduction: Bool {
        Environment.current == .appStore
    }

    /// App version string
    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
    }

    /// Build number
    static var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
    }

    /// Full version string (e.g., "1.0.0 (42)")
    static var fullVersionString: String {
        "\(appVersion) (\(buildNumber))"
    }
}
