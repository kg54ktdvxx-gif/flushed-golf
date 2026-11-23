// MARK: - AdaptiveDetectionConfig.swift

// FlushedGolfCore
//
// Adaptive ML detection configuration based on video frame rate and quality.
// Different detection strategies optimize for high-fps slow-motion vs standard 30fps video.

import Foundation

// MARK: - VideoQualityTier

/// Video quality tier based on frame rate and resolution
public enum VideoQualityTier: String, Sendable, Codable {
    /// 240fps slow-motion (iPhone Pro recording)
    /// - Excellent temporal resolution for swing analysis
    /// - Can skip frames for ML efficiency (process every 8th = 30fps)
    /// - Club head visible in most frames due to short exposure
    case slowMotion240

    /// 120fps slow-motion (iPhone standard slow-mo)
    /// - Good temporal resolution
    /// - Process every 4th frame = 30fps ML rate
    case slowMotion120

    /// 60fps video (common for sports)
    /// - Moderate temporal resolution
    /// - Process every 2nd frame = 30fps ML rate
    case highFrameRate60

    /// 30fps standard video (most imports)
    /// - Process every frame
    /// - May have motion blur on fast movements
    /// - Requires more aggressive smoothing
    case standard30

    /// 24fps cinematic or lower
    /// - Process every frame
    /// - Likely significant motion blur
    /// - Most aggressive smoothing needed
    case lowFrameRate

    /// Variable frame rate detected
    /// - Use timestamp-based processing, not frame counting
    case variableFrameRate

    /// Initialize from actual frame rate
    public init(frameRate: Double, isVFR: Bool = false) {
        if isVFR {
            self = .variableFrameRate
        } else if frameRate >= 200 {
            self = .slowMotion240
        } else if frameRate >= 100 {
            self = .slowMotion120
        } else if frameRate >= 50 {
            self = .highFrameRate60
        } else if frameRate >= 28 {
            self = .standard30
        } else {
            self = .lowFrameRate
        }
    }

    /// Human-readable description
    public var description: String {
        switch self {
        case .slowMotion240: "240fps Slow-Motion"
        case .slowMotion120: "120fps Slow-Motion"
        case .highFrameRate60: "60fps High Frame Rate"
        case .standard30: "30fps Standard"
        case .lowFrameRate: "24fps or Lower"
        case .variableFrameRate: "Variable Frame Rate"
        }
    }
}

// MARK: - ClubTrackingMode

/// Selects between legacy Cartesian Kalman and Polar EKF club tracking pipeline.
///
/// Use `.legacy` (default) — more accurate at all frame rates (24-240fps). Includes coordinate
/// clamping to prevent divergence during detection gaps.
/// Use `.polarEKF` for experimental arc-based tracking (retained for A/B testing only).
public enum ClubTrackingMode: String, Sendable, Codable {
    /// Legacy Cartesian Kalman filter: [x, y, vx, vy, ax, ay]
    /// Predicts parabolas — diverges from arc within 2-3 frames during downswing.
    case legacy

    /// Polar Extended Kalman Filter: [r, theta, r_dot, theta_dot]
    /// Models swing as circular arc (r ≈ constant), plus RANSAC trajectory validation.
    case polarEKF
}

// MARK: - AdaptiveDetectionConfig

/// Configuration for adaptive ML detection based on video quality
public struct AdaptiveDetectionConfig: Sendable {
    /// Video quality tier
    public let tier: VideoQualityTier

    /// Actual video frame rate
    public let frameRate: Double

    /// How many source frames to skip between ML detections.
    /// Returns `frameSkipOverride` if set, otherwise the tier-based default.
    /// - 240fps: skip 7 (process every 8th) = 30 detections/sec
    /// - 120fps: skip 3 (process every 4th) = 30 detections/sec
    /// - 60fps: skip 1 (process every 2nd) = 30 detections/sec
    /// - 30fps: skip 0 (process every frame) = 30 detections/sec
    public var frameSkipInterval: Int {
        frameSkipOverride ?? _tierBasedFrameSkipInterval
    }

    /// Whether the few seconds around each swing are analysed on every frame, on top of the sparse
    /// frames `frameSkipInterval` gives. True for slow-motion clips unless an override fixes the
    /// sampling: the swing finder needs the head every 8 ms or so, and only those clips have it.
    public var analysesSwingsOnEveryFrame: Bool {
        frameSkipOverride == nil && (tier == .slowMotion240 || tier == .slowMotion120 || tier == .highFrameRate60)
    }

    /// Optional override for frame skip interval.
    /// Set to 0 to process every frame (useful for evaluation at native frame rate).
    public let frameSkipOverride: Int?

    /// Tier-based frame skip interval (the default when no override is set).
    private let _tierBasedFrameSkipInterval: Int

    /// Target ML detection rate in fps
    public let targetDetectionRate: Double

    /// Actual ML detection rate after skipping
    public var actualDetectionRate: Double {
        frameRate / Double(frameSkipInterval + 1)
    }

    /// Reduced skip interval used during fast-motion swing phases (midDownswing, impact, followThrough).
    /// Increases temporal density to ~120fps during the critical downswing window while keeping
    /// the normal `frameSkipInterval` for slow-motion phases like address and backswing.
    /// - 240fps: 1 (process every 2nd frame = 120fps effective)
    /// - 120fps: 0 (process every frame = 120fps)
    /// - 60fps/30fps: 0 (already at or below 120fps target)
    public let reducedSkipInterval: Int

    /// Minimum confidence threshold for club head detection
    /// Lower fps means more motion blur, which reduces confidence on VALID detections.
    /// Use LOWER thresholds at lower fps to retain blur-affected but legitimate detections.
    public let clubHeadConfidenceThreshold: Float

    /// Maximum gap (in frames) to interpolate club positions
    public let maxInterpolationGap: Int

    /// Club tracking pipeline mode (default: .legacy)
    public let clubTrackingMode: ClubTrackingMode

    /// Whether to use ML frame interpolation to upsample low-fps video before analysis.
    ///
    /// When enabled, videos below 200fps are upsampled to ~240fps effective rate using
    /// VTFrameProcessor frame rate conversion. Synthetic frames are tagged with
    /// `isSynthetic = true` and receive a confidence penalty in the pipeline.
    ///
    /// Default: `true` for lowFrameRate, standard30, highFrameRate60.
    /// Default: `false` for slowMotion120, slowMotion240 (already high fps).
    ///
    /// FIXME(phase5-revisit): currently dead — `InterpolatingFrameSource` is never
    /// instantiated (VideoProcessingService.swift:164). Re-enabling requires frame-index
    /// normalization across trail rendering, gap filler, export compositor, progressive reveal.
    public let enableFrameInterpolation: Bool

    // MARK: - Initialization

    public init(
        frameRate: Double,
        isVFR: Bool = false,
        clubTrackingMode: ClubTrackingMode = .legacy,
        frameSkipOverride: Int? = nil
    ) {
        self.clubTrackingMode = clubTrackingMode
        self.frameRate = frameRate
        self.frameSkipOverride = frameSkipOverride
        self.tier = VideoQualityTier(frameRate: frameRate, isVFR: isVFR)
        self.targetDetectionRate = 30.0 // Target ~30 ML detections per second

        switch tier {
        case .slowMotion240:
            // 240fps: every 8th frame (30 detections/sec) across the clip, and every frame in the
            // few seconds around each swing (`analysesSwingsOnEveryFrame`, `SwingLocator`).
            // `SwingFinder` finds no swing at every 8th frame (`SwingSetTests.sampling`). Every
            // frame of the whole clip was tried on 15 Nov 2026: right, but 120 s for a 25 s clip
            // on an iPhone 17 Pro Max and a Serious thermal state.
            self._tierBasedFrameSkipInterval = 7
            self.reducedSkipInterval = 1 // Every 2nd frame in fast pose phases outside those windows
            self.clubHeadConfidenceThreshold = 0.3 // Can be lenient, lots of data
            self.maxInterpolationGap = 16 // Can interpolate across more frames

        case .slowMotion120:
            // 120fps: every 4th frame = 30 detections/sec, and every frame around each swing.
            // Every frame at 120fps is the spacing of every 2nd frame at 240fps, which still
            // finds each swing.
            self._tierBasedFrameSkipInterval = 3
            self.reducedSkipInterval = 0 // Every frame = 120fps during fast motion
            self.clubHeadConfidenceThreshold = 0.35
            self.maxInterpolationGap = 8

        case .highFrameRate60:
            // 60fps: Skip 1 frame (process every 2nd) = 30 detections/sec
            self._tierBasedFrameSkipInterval = 1
            self.reducedSkipInterval = 0 // Every frame = 60fps during fast motion
            self.clubHeadConfidenceThreshold = 0.4
            self.maxInterpolationGap = 4

        case .standard30:
            // 30fps: Process every frame = 30 detections/sec
            // Motion blur likely on fast movements, but confidence threshold must be LOW enough
            // to capture motion-blur detections (typically 0.30-0.45 confidence).
            // Previous 0.55 threshold caused invisible trails on 30fps uploads.
            self._tierBasedFrameSkipInterval = 0
            self.reducedSkipInterval = 0 // Already processing every frame
            self.clubHeadConfidenceThreshold = 0.35 // P0 FIX: was 0.55, rejected all blur detections
            self.maxInterpolationGap = 3

        case .lowFrameRate:
            // 24fps or lower: Process every frame, accept low-confidence detections
            // Motion blur is severe at 24fps — valid detections often have 0.25-0.45 confidence.
            // Same P0 fix as standard30: aggressive threshold kills the trail.
            self._tierBasedFrameSkipInterval = 0
            self.reducedSkipInterval = 0 // Already processing every frame
            self.clubHeadConfidenceThreshold = 0.25 // P0 FIX: was 0.50, rejected all blur detections
            self.maxInterpolationGap = 2

        case .variableFrameRate:
            // VFR: Use timestamp-based processing, moderate settings
            self._tierBasedFrameSkipInterval = 0 // Process all frames, use timestamps
            self.reducedSkipInterval = 0 // Already processing every frame
            self.clubHeadConfidenceThreshold = 0.4
            self.maxInterpolationGap = 3
        }

        // VTFrameProcessor features — gated at call sites by isSupported checks

        // Frame interpolation: useful for low-fps video, wasteful for high-fps
        switch tier {
        case .slowMotion240, .slowMotion120:
            self.enableFrameInterpolation = false
        case .highFrameRate60, .standard30, .lowFrameRate, .variableFrameRate:
            self.enableFrameInterpolation = true
        }
    }

    /// Log the configuration for debugging
    public func logConfiguration() {
        let skipInfo = if let override = frameSkipOverride {
            "Skip=\(override) (override, tier default=\(_tierBasedFrameSkipInterval))"
        } else {
            "Skip=\(frameSkipInterval)"
        }
        FGLog.pipeline
            .info(
                "🎬 AdaptiveDetectionConfig: Tier=\(tier.description), FPS=\(String(format: "%.1f", frameRate)), \(skipInfo), ReducedSkip=\(reducedSkipInterval), DetRate=\(String(format: "%.1f", actualDetectionRate))/s, ClubConf=\(String(format: "%.2f", clubHeadConfidenceThreshold)), MaxInterpGap=\(maxInterpolationGap), Mode=\(clubTrackingMode.rawValue)"
            )
    }
}

// MARK: - Convenience Extension

extension AdaptiveDetectionConfig {
    /// Create config from video metadata
    public static func from(frameRate: Double, isVFR: Bool = false) -> AdaptiveDetectionConfig {
        AdaptiveDetectionConfig(frameRate: frameRate, isVFR: isVFR)
    }

    /// Default config for 240fps (most common recording mode)
    public static let highQuality = AdaptiveDetectionConfig(frameRate: 240.0)

    /// Default config for 30fps imports
    public static let standardQuality = AdaptiveDetectionConfig(frameRate: 30.0)

    /// Evaluation config: processes every frame (frameSkipOverride = 0) for maximum
    /// temporal resolution during ground truth comparison.
    public static func evaluation(
        frameRate: Double,
        clubTrackingMode: ClubTrackingMode = .legacy
    ) -> AdaptiveDetectionConfig {
        AdaptiveDetectionConfig(
            frameRate: frameRate,
            clubTrackingMode: clubTrackingMode,
            frameSkipOverride: 0
        )
    }
}
