// MARK: - SwingAnalysisPipeline.swift

// FlushedGolfCore
// Architecture: V2 - Centralized deterministic pipeline

import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import os
import OSLog

// MARK: - SwingAnalysisResult

/// One raw Pass 1 club head observation, exactly as the detector reported it.
///
/// `timestamp`, `confidence` and `source` are nil only for caches written before
/// Oct 2026, which stored positions alone.
public struct RawClubObservation: Sendable, Codable, Equatable {
    /// Club head centre in display space [0,1]
    public let position: CGPoint
    /// Presentation time of the frame, seconds
    public let timestamp: TimeInterval?
    /// Detector confidence, never a synthetic value
    public let confidence: Float?
    public let source: ClubDetectionSource?

    public init(position: CGPoint, timestamp: TimeInterval? = nil, confidence: Float? = nil, source: ClubDetectionSource? = nil) {
        self.position = position
        self.timestamp = timestamp
        self.confidence = confidence
        self.source = source
    }
}

/// Complete analysis result for a golf swing.
///
/// **Phase 3 Cache Versioning:**
/// - Version 1 (legacy): Coordinates in raw frame space, requires transformation during playback
/// - Version 2 (current): Coordinates already transformed to display space
public struct SwingAnalysisResult: Sendable, Codable {
    /// Cache version for coordinate space tracking.
    /// - Version 1: Raw frame space (legacy, pre-Phase 3)
    /// - Version 2: Display space (Phase 3+)
    public let version: Int

    /// Analysis results per frame index.
    public private(set) var frames: [Int: FrameData]

    /// Calculated biomechanical metrics.
    public private(set) var metrics: SwingMetrics?

    /// Ball flight analysis result.
    public let ballFlight: BallFlightResult?

    /// Shot outcome prediction (Draw/Fade/etc).
    public let shotOutcome: ShotOutcome?

    /// Frame where swing completion was detected (nil if not detected or disabled).
    public let completionFrame: Int?

    /// Analysis error, if any occurred.
    public let error: SwingAnalysisError?

    /// Detected camera view angle (DTL vs Face-On).
    public let cameraView: DetectedCameraView?

    /// Normative validation result (nil if validation service not configured).
    public let validationResult: SwingValidationResult?

    /// Pipeline performance metrics (timing, throughput, per-stage durations).
    public let pipelineMetrics: PipelineMetrics?

    /// Non-fatal warnings from the pipeline (e.g. TCN fallback, ball flight failure).
    /// Empty array when no warnings occurred. Backward compatible: old caches without
    /// this field decode to `[]`.
    public let warnings: [PipelineWarning]

    /// Raw Pass 1 club head observations BEFORE any Pass 2 processing: the detector's own
    /// position, confidence and source, untouched by the ClubTrailPostProcessor (gate,
    /// inpaint, smooth). Kept for diagnostics and the raw-trail debug overlay; the default
    /// trail draws the processed `frames` positions. Keyed by frame index.
    public let rawClubObservations: [Int: RawClubObservation]?

    /// What the club-trail stage was given, for replaying it offline. Not saved with the result.
    public var clubTrailInputs: ClubTrailInputs?

    /// The swing found from the club head's own motion: takeaway, top and impact (`SwingFinder`).
    /// When present it decides where the club path starts and ends and where the phase marks go;
    /// nil when the clip holds no full swing the club could be followed through.
    public var clubSwing: SwingFinder.Swing?

    /// Why no swing was found (nil when one was). Set by analyses from 18 Nov 2026; an older
    /// analysis with no swing has neither this nor `clubSwing`.
    public var swingMiss: SwingFinder.Miss?

    /// Raw Pass 1 club head centres in display space [0,1], keyed by frame index.
    public var rawClubPositions: [Int: CGPoint]? {
        rawClubObservations?.mapValues(\.position)
    }

    public init(
        version: Int = 2, // Default to version 2 (display space)
        frames: [Int: FrameData],
        metrics: SwingMetrics? = nil,
        ballFlight: BallFlightResult? = nil,
        shotOutcome: ShotOutcome? = nil,
        completionFrame: Int? = nil,
        error: SwingAnalysisError? = nil,
        cameraView: DetectedCameraView? = nil,
        validationResult: SwingValidationResult? = nil,
        pipelineMetrics: PipelineMetrics? = nil,
        warnings: [PipelineWarning] = [],
        rawClubObservations: [Int: RawClubObservation]? = nil
    ) {
        self.version = version
        self.frames = frames
        self.metrics = metrics
        self.ballFlight = ballFlight
        self.shotOutcome = shotOutcome
        self.completionFrame = completionFrame
        self.error = error
        self.cameraView = cameraView
        self.validationResult = validationResult
        self.rawClubObservations = rawClubObservations
        self.pipelineMetrics = pipelineMetrics
        self.warnings = warnings
    }

    // MARK: - Codable (Backward Compatibility)

    private enum CodingKeys: String, CodingKey {
        case version
        case frames
        case metrics
        case ballFlight
        case shotOutcome
        case completionFrame
        case error
        case cameraView
        case validationResult
        case pipelineMetrics
        case warnings
        case rawClubObservations
        case clubSwing
        case swingMiss
        /// Caches written before Oct 2026 hold positions only
        case rawClubPositions
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        // Backward compatibility: If version is missing, assume version 1 (legacy)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1

        self.frames = try container.decode([Int: FrameData].self, forKey: .frames)
        self.metrics = try container.decodeIfPresent(SwingMetrics.self, forKey: .metrics)
        self.ballFlight = try container.decodeIfPresent(BallFlightResult.self, forKey: .ballFlight)
        self.shotOutcome = try container.decodeIfPresent(ShotOutcome.self, forKey: .shotOutcome)
        self.completionFrame = try container.decodeIfPresent(Int.self, forKey: .completionFrame)
        self.error = try container.decodeIfPresent(SwingAnalysisError.self, forKey: .error)
        self.cameraView = try container.decodeIfPresent(DetectedCameraView.self, forKey: .cameraView)
        self.clubSwing = try container.decodeIfPresent(SwingFinder.Swing.self, forKey: .clubSwing)
        // A reason this version doesn't know (from a newer one) reads as no reason
        self.swingMiss = try? container.decodeIfPresent(SwingFinder.Miss.self, forKey: .swingMiss)
        self.validationResult = try container.decodeIfPresent(SwingValidationResult.self, forKey: .validationResult)
        self.pipelineMetrics = try container.decodeIfPresent(PipelineMetrics.self, forKey: .pipelineMetrics)
        self.warnings = try container.decodeIfPresent([PipelineWarning].self, forKey: .warnings) ?? []
        if let observations = try container.decodeIfPresent([Int: RawClubObservation].self, forKey: .rawClubObservations) {
            self.rawClubObservations = observations
        } else {
            // Legacy cache: positions only, so confidence, source and timestamp are unknown
            self.rawClubObservations = try container.decodeIfPresent([Int: CGPoint].self, forKey: .rawClubPositions)?
                .mapValues { RawClubObservation(position: $0) }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(version, forKey: .version)
        try container.encode(frames, forKey: .frames)
        try container.encodeIfPresent(metrics, forKey: .metrics)
        try container.encodeIfPresent(ballFlight, forKey: .ballFlight)
        try container.encodeIfPresent(shotOutcome, forKey: .shotOutcome)
        try container.encodeIfPresent(completionFrame, forKey: .completionFrame)
        try container.encodeIfPresent(error, forKey: .error)
        try container.encodeIfPresent(cameraView, forKey: .cameraView)
        try container.encodeIfPresent(validationResult, forKey: .validationResult)
        try container.encodeIfPresent(pipelineMetrics, forKey: .pipelineMetrics)
        if !warnings.isEmpty {
            try container.encode(warnings, forKey: .warnings)
        }
        try container.encodeIfPresent(rawClubObservations, forKey: .rawClubObservations)
        try container.encodeIfPresent(clubSwing, forKey: .clubSwing)
        try container.encodeIfPresent(swingMiss, forKey: .swingMiss)
    }

    // MARK: - Quality Tier

    /// Computed quality tier based on what data the pipeline produced.
    /// Derived from result contents — no additional tracking needed.
    public var qualityTier: AnalysisQualityTier {
        let has3D = frames.values.contains { $0.pose3D != nil }
        let hasPhases = frames.values.contains { $0.phase != nil }
        let hasPoses = frames.values.contains { $0.pose != nil }

        if has3D, let m = metrics, m.has3DMetrics {
            return .full3D
        }
        if has3D {
            return .partial3D
        }
        if hasPoses || frames.values.contains(where: { $0.club != nil }) {
            return hasPhases ? .twoDOnly : .minimal
        }
        if hasPhases {
            return .phasesOnly
        }
        return .minimal
    }

    // MARK: - Club Trajectory Export

    /// Lightweight club trajectory point for Python evaluation.
    public struct ClubTrajectoryPoint: Codable, Sendable {
        public let frameIndex: Int
        public let x: Float
        public let y: Float
        public let confidence: Float
        public let phase: String?
        /// When the frame was, seconds (version 3 on)
        public var time: Double?
        /// Where the head came from: the detector, the picture's change, or filled in (version 3 on)
        public var source: String?
        /// The box the detector drew round the whole club, x, y, width, height (version 3 on;
        /// only where the head is the detector's own)
        public var club: [Float]?
    }

    /// Export club head trajectory as JSON data for Python evaluation.
    ///
    /// Produces a compact array of per-frame club head positions (normalized 0-1),
    /// suitable for comparison against ground truth annotations.
    ///
    /// - Parameter config: Optional detection config to include as metadata (tracking mode, frame skip, etc.)
    public func exportClubTrajectory(config: AdaptiveDetectionConfig? = nil) -> Data? {
        var points: [ClubTrajectoryPoint] = []

        for frameIndex in frames.keys.sorted() {
            guard let frameData = frames[frameIndex],
                  let club = frameData.club,
                  let head = club.clubHead else {
                continue
            }

            let center = head.center
            let whole = club.source == .yolo ? club.wholeClub?.boundingBox : nil
            points.append(ClubTrajectoryPoint(
                frameIndex: frameIndex,
                x: Float(center.x),
                y: Float(center.y),
                confidence: head.confidence,
                phase: frameData.phase?.phase.displayName,
                time: frameData.timestamp,
                source: club.source.rawValue,
                club: whole.map { [Float($0.minX), Float($0.minY), Float($0.width), Float($0.height)] }
            ))
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        struct TrajectoryExport: Codable, Sendable {
            let version: Int
            let totalFrames: Int
            let clubHeadFrames: Int
            let coverage: Float
            let cameraView: String?
            let trackingMode: String?
            let frameRate: Float?
            let frameSkipInterval: Int?
            let effectiveDetectionRate: Float?
            let points: [ClubTrajectoryPoint]
        }

        let totalFrames = frames.count
        let export = TrajectoryExport(
            version: 3,
            totalFrames: totalFrames,
            clubHeadFrames: points.count,
            coverage: totalFrames > 0 ? Float(points.count) / Float(totalFrames) : 0,
            cameraView: cameraView?.rawValue,
            trackingMode: config?.clubTrackingMode.rawValue,
            frameRate: config.map { Float($0.frameRate) },
            frameSkipInterval: config?.frameSkipInterval,
            effectiveDetectionRate: config.map { Float($0.actualDetectionRate) },
            points: points
        )

        return try? encoder.encode(export)
    }
}

// MARK: - SwingAnalysisError

/// Structured error for swing analysis failures
// MARK: - No swing found

public extension SwingAnalysisResult {
    /// What the app shows: with no swing found from the club, no phase labels on the frames and no
    /// swing timing. The labels and the tempo then come from the phase models, which are wrong on
    /// three of five clips; analyses from 18 Nov 2026 already carry no timing, and this also covers
    /// the ones saved before. Unchanged when a swing was found.
    func withoutGuessedPhases() -> SwingAnalysisResult {
        guard clubSwing == nil else { return self }
        var copy = self
        copy.frames = frames.mapValues { frame in
            var frame = frame
            frame.phase = nil
            return frame
        }
        copy.metrics = metrics?.withoutSwingTiming()
        return copy
    }
}

public struct SwingAnalysisError: Sendable, Codable {
    public let code: String
    public let message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

// MARK: - SwingAnalysisPipeline

/// A centralized pipeline for orchestrating multi-service swing analysis.
///
/// This pipeline is responsible for processing a stream of video frames
/// and producing a deterministic cache of analysis results.
/// It maintains absolute decoupling from playback.
public final class SwingAnalysisPipeline: Sendable {
    private let poseService: any Pose2DService
    private let clubService: any ClubDetectionService
    private let ballFlightService: any BallFlightService
    /// The per-frame phase model. Nil since 23 Nov 2026 in the app's own pipeline: the phases come
    /// from the swing found from the club, and the phase models (trained on GolfDB, whose terms are
    /// non-commercial) do not ship.
    private let phaseService: (any SwingPhaseService)?
    private let pose3DService: any Pose3DService
    private let biomechanicsService: any BiomechanicsService
    private let outcomeService: ShotOutcomeService // Concrete type is actor
    private let handPoseService: HandPoseService?

    // MARK: - Thermal Degradation

    /// Determines which pipeline stages to skip based on device thermal state.
    ///
    /// Under heavy thermal pressure, the device throttles CPU/GPU/ANE clocks,
    /// which paradoxically makes the full pipeline SLOWER than skipping expensive
    /// stages. Graceful degradation provides faster, partial results instead of
    /// a throttled full analysis that takes 2-3x longer.
    public enum ThermalDegradationLevel: Sendable {
        /// Normal or fair thermal state — run full pipeline.
        case none

        /// Serious thermal state — skip 3D pose lifting (Stage 3).
        /// Saves ~48% of Pass 2 time. 2D metrics and phases still available.
        case skip3DLifting

        /// Critical thermal state — skip 3D lifting AND TCN refinement.
        /// Provides Pass 1 results only (CNN phases, no biomechanics).
        case minimal
    }

    /// Maps the current device thermal state to a pipeline degradation level.
    static func thermalDegradationLevel() -> ThermalDegradationLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal, .fair:
            return .none
        case .serious:
            return .skip3DLifting
        case .critical:
            return .minimal
        @unknown default:
            return .none
        }
    }

    /// Configuration for swing completion detection
    public struct CompletionConfig: Sendable {
        /// Whether to enable early exit when swing completes
        public let enableEarlyExit: Bool

        /// Number of extra frames to process after completion (for safety)
        public let bufferFrames: Int

        /// Completion detector configuration
        public let detectorConfig: SwingCompletionDetector.Configuration

        public init(
            enableEarlyExit: Bool = true,
            bufferFrames: Int = 10,
            detectorConfig: SwingCompletionDetector.Configuration = .default
        ) {
            self.enableEarlyExit = enableEarlyExit
            self.bufferFrames = bufferFrames
            self.detectorConfig = detectorConfig
        }

        public static let `default` = CompletionConfig()
        public static let disabled = CompletionConfig(enableEarlyExit: false)
    }

    public init(
        poseService: any Pose2DService,
        clubService: any ClubDetectionService,
        ballFlightService: any BallFlightService,
        phaseService: (any SwingPhaseService)?,
        pose3DService: any Pose3DService,
        biomechanicsService: any BiomechanicsService,
        outcomeService: ShotOutcomeService = ShotOutcomeService(),
        handPoseService: HandPoseService? = nil
    ) {
        self.poseService = poseService
        self.clubService = clubService
        self.ballFlightService = ballFlightService
        self.phaseService = phaseService
        self.pose3DService = pose3DService
        self.biomechanicsService = biomechanicsService
        self.outcomeService = outcomeService
        self.handPoseService = handPoseService
    }

    // MARK: - Production Factory

    /// Creates a pipeline with production service configuration.
    ///
    /// Mirrors `LiveServiceContainer`'s service wiring so that CLI tools and
    /// the app always exercise the same code path. If a service's model bundle
    /// is absent (e.g. on CI), the factory gracefully falls back.
    ///
    /// Production config (Feb 2026):
    /// - Pose: Apple Vision (VisionPose2DService)
    /// - Club: YOLO-Pose keypoints v3 blur, segmentation fallback
    /// - Phase (Pass 1): CNN (MobileNetV2)
    /// - Phase (Pass 2): TCN v9 if available, run only when no swing is found from the club
    /// - 3D Pose and biomechanics: LearnedPose3DService and StandardBiomechanicsService, run only
    ///   with `bodyIn3D`. Neither 3D model ships (MotionBERT and MotionAGFormer are lost), so the
    ///   3D body is the geometric stand-in.
    /// - Ball: no ball model ships, so ball flight does not run (`canTrackBall`)
    /// - Validation: CaddieSet normative ranges, on body metrics only
    public static func makeProductionPipeline(clubFrames: ClubFramePreparation = .standard) throws -> SwingAnalysisPipeline {
        // Pose: 17-joint Apple Vision (matches LiveServiceContainer production wiring).
        // GolfPose22 unified model has only 1.5% club detection rate — not production-ready.
        let poseService: any Pose2DService = .vision

        // Club detection: prefer v3 blur keypoints, fall back to segmentation
        let clubService: any ClubDetectionService = if YOLOPoseClubDetectionService.isKeypointModelAvailable {
            YOLOPoseClubDetectionService(confidenceThreshold: 0.20, iouThreshold: 0.45, framePreparation: clubFrames)
        } else {
            YOLOClubDetectionService(confidenceThreshold: 0.15, iouThreshold: 0.45)
        }

        return try SwingAnalysisPipeline(
            poseService: poseService,
            clubService: clubService,
            ballFlightService: DefaultBallFlightService.default,
            phaseService: nil,
            pose3DService: LearnedPose3DService(),
            biomechanicsService: StandardBiomechanicsService()
        )
    }

    /// Analyzes a video using Two-Pass processing for maximum stability and accuracy.
    ///
    /// **Phase 3**: All ML services now receive displayOrientation and return coordinates in display space.
    ///
    /// **Swing Completion**: Optionally enables early exit when swing completes to save processing time.
    ///
    /// - Parameters:
    ///   - source: The FrameSource to read from.
    ///   - frameRate: The video frame rate.
    ///   - clubType: The club used for the swing.
    ///   - imageOrientation: EXIF orientation from video file (for Vision framework)
    ///   - displayOrientation: Display orientation for coordinate transformation
    ///   - completionConfig: Configuration for swing completion detection
    /// - Returns: A SwingAnalysisResult containing frame-by-frame data and aggregate metrics (coordinates in display
    /// space).
    /// Analyzes a validated video asset using Two-Pass processing.
    ///
    /// - Parameters:
    ///   - asset: The ingested and validated swing asset.
    ///   - clubType: The club used for the swing.
    ///   - completionConfig: Configuration for swing completion detection
    /// - Returns: A SwingAnalysisResult containing frame-by-frame data and aggregate metrics.
    public func analyze(
        asset: IngestedSwingAsset,
        source: any FrameSource, // Still need source for frames, though asset has URL
        clubType: ClubType = .unknown,
        handedness: GolferHandedness = .rightHanded,
        knownCameraView: DetectedCameraView? = nil,
        personHeight: Float? = nil,
        completionConfig: CompletionConfig = .default,
        detectionConfig: AdaptiveDetectionConfig? = nil,
        thermalLevelOverride: ThermalDegradationLevel? = nil,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> SwingAnalysisResult {
        let estimatedFrames = Int(asset.metadata.duration * asset.metadata.frameRate)

        // Compute aspect ratio from display resolution (orientation-corrected).
        // CRITICAL: physicalResolution is raw AVAssetTrack.naturalSize which does NOT
        // account for preferredTransform rotation. For portrait-captured video with a
        // 90° transform, width/height are swapped. displayResolution applies the
        // orientation to get the actual displayed dimensions, which match the coordinate
        // space of Vision framework keypoints.
        let resolution = asset.metadata.displayResolution
        let aspectRatio: Float = (resolution.height > 0 && resolution.width > 0)
            ? Float(resolution.width / resolution.height)
            : 16.0 / 9.0 // Default to 16:9 if unknown

        return try await analyze(
            source: source,
            frameRate: asset.metadata.frameRate,
            clubType: clubType,
            handedness: handedness,
            knownCameraView: knownCameraView,
            // Tell Vision how the buffer is oriented so it can detect upright figures
            imageOrientation: asset.metadata.orientation.toCGImagePropertyOrientation,
            // Asset metadata IS the source of truth for orientation now
            displayOrientation: asset.metadata.orientation,
            videoAspectRatio: aspectRatio,
            personHeight: personHeight,
            totalFrames: estimatedFrames,
            completionConfig: completionConfig,
            detectionConfig: detectionConfig,
            thermalLevelOverride: thermalLevelOverride,
            videoURL: asset.videoURL,
            onProgress: onProgress
        )
    }

    /// Analyzes a video using Two-Pass processing for maximum stability and accuracy.
    ///
    /// **Phase 3**: All ML services now receive displayOrientation and return coordinates in display space.
    ///
    /// **Swing Completion**: Optionally enables early exit when swing completes to save processing time.
    ///
    /// - Parameters:
    ///   - source: The FrameSource to read from.
    ///   - frameRate: The video frame rate.
    ///   - clubType: The club used for the swing.
    ///   - handedness: Which way the golfer plays, as the golfer says (the app's setting). It is
    ///     not guessed from the clip: `HandednessDetector` takes the first frames for the address
    ///     and the middle frame for the backswing, and on the face-on clips of the two-camera
    ///     session of 15 Nov 2026 it called a right-handed golfer left-handed.
    ///   - imageOrientation: EXIF orientation from video file (for Vision framework)
    ///   - displayOrientation: Display orientation for coordinate transformation
    ///   - completionConfig: Configuration for swing completion detection
    ///   - bodyIn3D: Lift the 2D body to 3D, follow the club in 3D and compute the body
    ///     measurements (rotations, X-factor, spine tilt, sway) with club speed, plane deviation
    ///     and the CaddieSet check. Off since 18 Nov 2026 (stage 8 of
    ///     Docs/LONG_TERM_PLAN_2026-11-18.md): no 3D model ships, the geometric stand-in's angles
    ///     were wrong on every clip checked (spine tilt at address 7°, 59°, 136° and 39° for one
    ///     golfer, 15 Nov 2026), and nothing in the app shows them. Body angles are parked until
    ///     there is a body model to trust. The swing's timing comes from the club either way.
    /// - Returns: A SwingAnalysisResult containing frame-by-frame data and aggregate metrics (coordinates in display
    /// space).
    // swiftlint:disable:next cyclomatic_complexity
    /// Inside a swing's window, how many frames the models pass over between the ones they run
    /// on: while the club moves slowly (the backswing, the end of the follow-through), and while it
    /// is at rest (address, the held finish). Moving fast, or not seen, it is every frame
    /// (`ClubRestTracker`). The motion stage finds the head on the frames between.
    ///
    /// On every frame of the window the models were two thirds of an analysis (16 Nov 2026: 11 s of
    /// 17 on a Mac for a 5.9 s clip, 1,181 frames). With 1 and 3 they run on a median 722, the
    /// analysis takes 10–15 s, and on the 242 cut-outs of the two-camera session the same swings
    /// are found plus one more, impact moves by 0.5 ms or less on nine in ten (8.3 ms at most) and
    /// stays within 12.1 ms of each setup's usual offset from the strike sound, and the path is a
    /// median 1.2 px from the every-frame path. On every second frame all through, one swing was
    /// lost; on every fourth, or every eighth at rest, the swing finder found almost none.
    /// How far apart the analysed frames are kept, seconds: while the club moves slowly inside a
    /// swing's window, while it is at rest there, and outside the windows. At 240 frames a
    /// second these are the `default…Skip` counts below; at 120 the same times are 0, 1 and 15
    /// frames passed over, and the counts themselves left the swing finder without the closely
    /// spaced samples it measures speed from (3 of 16 swings found, 16 Nov 2026).
    public static let windowSlowInterval: TimeInterval = 1.0 / 120
    public static let windowRestInterval: TimeInterval = 1.0 / 60
    public static let outsideWindowInterval: TimeInterval = 2.0 / 15

    /// Frames passed over between analysed frames so they are about `interval` apart
    public static func skip(every interval: TimeInterval, frameRate: Double) -> Int {
        max(0, Int((interval * frameRate).rounded()) - 1)
    }

    public static let defaultWindowFrameSkip = 1
    public static let defaultWindowRestSkip = 3

    /// Outside the swings' windows, once the first look has found them: how many frames the models
    /// pass over between the ones they run on. Nothing there is the swing (the golfer walking in,
    /// standing over the ball, watching the shot), so 7 or 8 frames a second is enough for the
    /// skeleton while scrubbing. At every 8th frame, as inside a clip with no window, a 32 s clip
    /// with one swing spent 7 s of its 24.5 s on 698 such frames (16 Nov 2026, a Mac).
    public static let defaultOutsideWindowFrameSkip = 31

    public func analyze(
        source: any FrameSource,
        frameRate: Double,
        clubType: ClubType = .unknown,
        handedness: GolferHandedness = .rightHanded,
        knownCameraView: DetectedCameraView? = nil,
        imageOrientation: CGImagePropertyOrientation? = nil,
        displayOrientation: VideoOrientation,
        videoAspectRatio: Float = 16.0 / 9.0,
        personHeight: Float? = nil,
        totalFrames: Int? = nil,
        completionConfig: CompletionConfig = .default,
        detectionConfig: AdaptiveDetectionConfig? = nil,
        thermalLevelOverride: ThermalDegradationLevel? = nil,
        physicsFilterEnabled: Bool = true,
        wristGuidedCrop: Bool = false,
        motionHeads: Bool = true,
        strikeSound: Bool = true,
        trackerFallbacks: Bool = false,
        poseOnEveryFrame: Bool = false,
        bodyIn3D: Bool = false,
        windowFrameSkip: Int? = nil,
        windowRestSkip: Int? = nil,
        outsideWindowFrameSkip: Int? = nil,
        videoURL: URL? = nil,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> SwingAnalysisResult {
        // B23: Ensure progress reaches 1.0 even on throw or cancellation.
        // Without this, the progress UI stalls if the pipeline errors out.
        defer { onProgress?(1.0) }

        // The body pose has to be told which way up the stored picture is. A caller that gives
        // only the display orientation (the diagnostics tool and the tests did, the app's own
        // `analyze(asset:)` did not) used to get a pose found on the sideways picture and turned
        // afterwards, with a check in between that flips the skeleton top to bottom when the
        // shoulders read lower than the hips. Sideways, they are level: on the face-on clips of the
        // two-camera session of 15 Nov 2026 the skeleton came out upside down on 40–98% of frames.
        let imageOrientation = imageOrientation ?? displayOrientation.toCGImagePropertyOrientation

        let pipelineState = FGLog.pipelineSignpost.beginInterval("FullPipeline")
        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        var warnings: [PipelineWarning] = []

        FGLog.pipeline
            .info(
                "Pipeline start: frameRate=\(String(format: "%.1f", frameRate)), club=\(clubType.rawValue), orientation=\(String(describing: displayOrientation)), aspect=\(String(format: "%.2f", videoAspectRatio)), height=\(personHeight.map { String(format: "%.0f", $0) } ?? "nil"), totalFrames=\(totalFrames.map(String.init) ?? "unknown")"
            )

        var frameMap: [Int: FrameData] = [:]
        // The other clubs the detector proposed on a frame, beside the one in `frameMap`, until
        // the motion stage says which is the club (`MotionHeadStage`). Not part of the result.
        var clubAlternates: [Int: [ClubDetection]] = [:]
        var resultError: SwingAnalysisError?

        // --- Selective Frame Retention for Ball Flight Optimization ---
        // Retain post-impact pixel buffers during Pass 1 so Pass 2 ball flight
        // can use them directly, eliminating a 50-100ms video file re-read.
        //
        // Memory budget: Each CVPixelBuffer copy at 1080p BGRA = ~8MB.
        // At ~30fps effective (after frame skip), 1.5s = ~45 frames = ~360MB.
        // Guard: skip retention if system memory is constrained.
        //
        // Structure: frame index -> (pixelBuffer copy, timestamp seconds, CMTime)
        var retainedPostImpactFrames: [(CVPixelBuffer, Int, TimeInterval, CMTime)] = []
        // Ring buffer of recent frames BEFORE impact detection, so we can capture
        // a few pre-impact frames for ball flight context
        let preImpactBufferSize = 5
        var recentFrameRing: [(CVPixelBuffer, Int, TimeInterval, CMTime)] = []
        var impactDetectedInPass1 = false
        var retainedImpactFrameIndex: Int?
        // Memory guard: check available memory before retaining frames.
        // os_proc_available_memory() returns actual jetsam headroom — more accurate
        // than mach_task_basic_info which only reports the app's own footprint.
        var retentionEnabled: Bool = {
            // Frames are kept only for the ball-flight stage; without a ball model it doesn't run
            guard ballFlightService.canTrackBall else { return false }
            #if os(iOS) || os(watchOS) || os(tvOS)
                let availableBytes = os_proc_available_memory()
                // Require at least 500MB free to retain frames (~360MB budget + 140MB headroom)
                let minimumFreeBytes: UInt64 = 500 * 1024 * 1024
                if availableBytes < minimumFreeBytes {
                    FGLog.pipeline.info(
                        "Frame retention disabled: only \(availableBytes / 1024 / 1024)MB available (need \(minimumFreeBytes / 1024 / 1024)MB)"
                    )
                    return false
                }
                return true
            #else
                return true // macOS has ample memory; no jetsam risk
            #endif
        }()
        // Maximum frames to retain to cap memory usage (~45 frames = ~360MB at 1080p)
        let maxRetainedFrames = 45

        // Initialize swing completion detector if enabled
        var completionDetector: SwingCompletionDetector?
        var swingCompletionFrame: Int?
        var framesAfterCompletion = 0

        if completionConfig.enableEarlyExit {
            completionDetector = SwingCompletionDetector(configuration: completionConfig.detectorConfig)
        }

        // Pass 1: Extraction & Initial Analysis
        let pass1State = FGLog.pipelineSignpost.beginInterval("Pass1-Extraction")
        timing.markPass1Start()
        var frameCount = 0
        var frameSeconds = FrameSeconds()
        var poseSchedule = PoseSchedule()
        // Vision tracker: fills club head gaps between YOLO detections
        let visionClubTracker = VisionClubTracker()
        // Optical flow tracker: third fallback for fast motion when both YOLO and Vision fail.
        // Uses VTFrameProcessor (hardware-accelerated ML) when available, falls back to Vision.
        let flowService: any OpticalFlowService = {
            #if !targetEnvironment(simulator)
            if #available(macOS 15.4, iOS 26.0, *), VTOpticalFlowService.isSupported {
                return VTOpticalFlowService()
            }
            #endif
            return LegacyOpticalFlowService()
        }()
        // maxConsecutivePredictions=8: VT flow is hardware-accelerated and can chain
        // further than the old VN flow (which was limited to 3). This fills more gap
        // frames with flow-predicted positions during fast downswing.
        let opticalFlowTracker = OpticalFlowTracker(
            flowService: flowService,
            maxConsecutivePredictions: 8
        )
        // Last known club head position for optical flow prediction
        var lastKnownClubHeadPosition: CGPoint?
        // Last known wrist midpoint in DISPLAY space for wrist-guided crop.
        // Uses previous frame's wrist to guide current frame's YOLO crop region,
        // increasing club head resolution ~3-4× without changing execution order.
        var lastWristMidpoint: CGPoint?
        var fullFrameRetryCount = 0
        var fullFrameRetryHitCount = 0
        // Principle: Process and immediately DROP the CVPixelBuffer to save memory.

        // Frame skipping: Use AdaptiveDetectionConfig to process only ~30 frames/sec
        // regardless of input frame rate. This is the single biggest performance optimization.
        // 240fps → skip 7 (process every 8th) = 30 detections/sec
        // 120fps → skip 3 (process every 4th) = 30 detections/sec
        // 60fps  → skip 1 (process every 2nd) = 30 detections/sec
        // 30fps  → skip 0 (process every frame)
        // On slow-motion clips every frame is processed inside `denseWindows`, the few seconds
        // around each swing, found by a quick look at the club alone below.
        // Frames passed over inside and outside the swings' windows: counts when the caller gives
        // them, else whatever keeps the analysed frames the same time apart as on a 240 frames a
        // second clip (1/120 s while the club moves slowly, 1/60 s at rest, 2/15 s outside)
        let windowFrameSkip = windowFrameSkip ?? Self.skip(every: Self.windowSlowInterval, frameRate: frameRate)
        let windowRestSkip = windowRestSkip ?? Self.skip(every: Self.windowRestInterval, frameRate: frameRate)
        let outsideWindowFrameSkip = outsideWindowFrameSkip ?? Self.skip(every: Self.outsideWindowInterval, frameRate: frameRate)
        let frameSkipConfig = detectionConfig ?? AdaptiveDetectionConfig(frameRate: frameRate)
        let skipInterval = frameSkipConfig.frameSkipInterval
        let reducedSkipInterval = frameSkipConfig.reducedSkipInterval

        var denseWindows: [ClosedRange<TimeInterval>] = []
        var locatorSamples: [SwingLocator.Sample]?
        var locatorBodyHeight: CGFloat?
        var firstLookSeconds: Double?
        let firstLookStart = CFAbsoluteTimeGetCurrent()
        if frameSkipConfig.analysesSwingsOnEveryFrame, skipInterval > 0 {
            defer { firstLookSeconds = CFAbsoluteTimeGetCurrent() - firstLookStart }
            (denseWindows, locatorSamples, locatorBodyHeight) = try await locateSwings(
                source: source,
                skipInterval: skipInterval,
                minConfidence: frameSkipConfig.clubHeadConfidenceThreshold,
                frameRate: frameRate,
                imageOrientation: imageOrientation,
                displayOrientation: displayOrientation,
                aspect: CGFloat(videoAspectRatio),
                totalFrames: totalFrames,
                onProgress: onProgress
            )
        }
        let denseFrameEstimate = Int(denseWindows.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) } * frameRate)

        var sourceFrameIndex = 0
        // Phase-adaptive frame skipping: track previous frame's phase to increase
        // temporal density during fast-motion phases (midDownswing, impact, followThrough).
        // Note: inherent one-frame lag — the first frame of a fast-motion phase is processed
        // at the old skip rate because we need to see the frame to classify its phase.
        var lastDetectedPhase: SwingPhase?
        // Counter-based skip (not modulo) so cadence adapts cleanly at phase transitions.
        // After processing a frame, reset to 0. Increment for each source frame. Skip while
        // counter <= activeSkipInterval. This guarantees exactly `activeSkipInterval` frames
        // are skipped between processed frames regardless of when the interval changes.
        var framesSinceLastProcessed = 0
        // Inside a swing's window: whether the club is at rest (address, the held finish), when
        // the models need run on only every few frames (`windowRestSkip`)
        var clubRest = ClubRestTracker(
            golferHeight: locatorBodyHeight ?? SwingFinder.Configuration().assumedGolferHeight, aspect: CGFloat(videoAspectRatio)
        )
        var wasInDenseWindow = false

        let frames = try await source.frames()
        for try await frame in frames {
            if Task.isCancelled { break }
            sourceFrameIndex += 1

            // Skip frames based on adaptive config (but always process first frame).
            // Use reducedSkipInterval during fast-motion phases for higher temporal density.
            if sourceFrameIndex > 1 {
                framesSinceLastProcessed += 1
                let inDenseWindow = denseWindows.contains { $0.contains(frame.seconds) }
                // Inside the swing's window the models run on every frame, or with
                // `windowFrameSkip` frames passed over between: the motion stage finds the head on
                // every frame of the fast part from the pictures themselves
                if inDenseWindow != wasInDenseWindow {
                    clubRest.reset()
                    wasInDenseWindow = inDenseWindow
                }
                // At rest: `windowRestSkip`. Moving slowly (the backswing, the end of the
                // follow-through): `windowFrameSkip`. Moving fast or not seen: every frame.
                let windowSkip = clubRest.isAtRest
                    ? max(windowRestSkip, windowFrameSkip)
                    : (clubRest.isFastOrLost ? 0 : windowFrameSkip)
                // Outside the windows of a clip that has them, nothing is a swing: sparse. With
                // no window (the first look was not taken) the phase decides, as before.
                let outsideSkip = denseWindows.isEmpty
                    ? ((lastDetectedPhase?.isFastMotion == true) ? reducedSkipInterval : skipInterval)
                    : max(skipInterval, outsideWindowFrameSkip)
                let activeSkipInterval = inDenseWindow ? max(0, windowSkip) : outsideSkip
                if framesSinceLastProcessed <= activeSkipInterval {
                    // As in `locateSwings`: let the skipped frame's picture go before the next
                    await Task.yield()
                    continue
                }
                framesSinceLastProcessed = 0
            }

            // B22: Check cancellation inside the hot loop — not just at stage boundaries.
            // Without this, cancellation during Pass 1 extraction waits until all frames are processed.
            try Task.checkCancellation()

            frameCount += 1

            // Report progress (Phase 1: 10% -> 80%)
            if let total = totalFrames, let onProgress, frameCount % 5 == 0 {
                // Adjust total for frame skipping (use normal skipInterval as conservative estimate)
                let effectiveTotal = skipInterval > 0 ? total / (skipInterval + 1) + denseFrameEstimate : total
                let extractionProgress = Double(frameCount) / Double(max(1, effectiveTotal))
                // Normalize to 0.1 -> 0.8 range (leaving room for setup and finalization)
                let overallProgress = 0.1 + (extractionProgress * 0.7)
                onProgress(min(overallProgress, 0.8))
            }

            // Execute 2D services concurrently — services are Sendable with no shared
            // mutable state. Neural Engine serializes internally, but CPU/GPU pre/post-
            // processing overlaps, yielding ~1.5-2× throughput on multi-core devices.
            let frameInferenceStart = CFAbsoluteTimeGetCurrent()
            let frameInferenceState = FGLog.mlSignpost.beginInterval("FrameInference", id: .exclusive)

            // Phase 3: Pass both imageOrientation (for Vision) and displayOrientation (for coordinate transform)
            // The body pose only as often as the hands need it (`PoseSchedule`); the frames
            // between get a pose drawn from their neighbours once the pass is over
            let poseDue = poseOnEveryFrame || poseSchedule.isDue(at: frame.seconds)
            async let poseTask: (FrameKeypoints?, Double) = { [poseService] in
                let started = CFAbsoluteTimeGetCurrent()
                guard poseDue else { return (nil, 0) }
                let found = try await poseService.inferKeypoints(
                    frame: FrameData(
                        frameIndex: frame.id,
                        timestamp: frame.seconds,
                        presentationTime: frame.timestamp,
                        pixelBuffer: frame.pixelBuffer,
                        frameRate: frameRate
                    ),
                    options: PoseEstimationOptions.default,
                    imageOrientation: imageOrientation,
                    displayOrientation: displayOrientation
                )
                return (found, CFAbsoluteTimeGetCurrent() - started)
            }()

            // Capture wrist position in local let for concurrency safety (Swift 6).
            // This is the PREVIOUS frame's wrist — used to guide the crop region.
            // Off by default since 15 Nov 2026 (`wristGuidedCrop`): the club is detected on the
            // whole picture. The crop around the wrists (0.55 × 0.55 of the frame) leaves the head
            // outside it through the middle of the backswing, and the detector then reports a point
            // part-way down the shaft at confidence up to 0.85. On the five range clips the whole
            // picture gave the same top and impact frames and 14 points over 0.03 off their
            // neighbours where the crop gave 71; read by eye on seven frames of IMG_0066, the crop
            // was on the shaft on all seven (Docs/REEVALUATION_2026-11-15.md). Not tested: a
            // golfer small in the frame, which is what the crop was for.
            let wristForCrop = wristGuidedCrop ? lastWristMidpoint : nil

            // Every club the detector proposes, the most confident first: the first is the
            // frame's detection as before, the rest wait for the motion stage (`MotionHeadStage`)
            async let clubTask: ([ClubDetection], Double) = { [wristForCrop] in
                let started = CFAbsoluteTimeGetCurrent()
                let found = try await clubService.detectClubProposals(
                    in: frame.pixelBuffer,
                    frameIndex: frame.id,
                    timestamp: frame.seconds,
                    displayOrientation: displayOrientation,
                    wristPosition: wristForCrop
                )
                return (found, CFAbsoluteTimeGetCurrent() - started)
            }()

            async let phaseTask: (SwingPhaseDetection?, Double) = { [phaseService] in
                guard let phaseService else { return (nil, 0) }
                let started = CFAbsoluteTimeGetCurrent()
                let found = try await phaseService.detectPhase(
                    in: frame.pixelBuffer,
                    frameIndex: frame.id,
                    timestamp: frame.seconds,
                    displayOrientation: displayOrientation
                )
                return (found, CFAbsoluteTimeGetCurrent() - started)
            }()

            // Task 4: Hand pose (21 joints per hand, more precise grip anchor)
            // Skip during fast phases — grip doesn't change meaningfully in a 0.3s downswing,
            // and hand pose adds ~12ms per frame that compounds at 120fps fast-phase rate.
            // Run every 4th processed frame during fast phases, every frame otherwise.
            //
            // Not run at all while the wrist crop is off (`wristGuidedCrop`, off since 15 Nov
            // 2026): steering that crop is the grip anchor's only use, and nothing reads the
            // one stored on the frame. Until 16 Nov 2026 the app still ran it on every analysed
            // frame (the Mac tool never did, so its timings did not show it).
            let shouldRunHandPose: Bool = {
                if handPoseService == nil || !wristGuidedCrop { return false }
                if let phase = lastDetectedPhase, phase.isFastMotion {
                    return frameCount % 4 == 0
                }
                return true
            }()
            async let handTask: GripAnchor? = {
                guard shouldRunHandPose, let service = handPoseService else { return nil }
                let hands = try await service.detectHands(
                    pixelBuffer: frame.pixelBuffer,
                    orientation: imageOrientation ?? .up
                )
                guard !hands.isEmpty else { return nil }
                return GripAnchorCalculator.calculateGripAnchor(hands: hands)
            }()

            // Await all results concurrently
            let pose: FrameKeypoints?
            var club: ClubDetection?
            var phase: SwingPhaseDetection?

            do {
                let (found, seconds) = try await poseTask
                pose = found
                frameSeconds.pose += seconds
                if poseDue {
                    frameSeconds.poses += 1
                    let wrists = [found?.leftWrist, found?.rightWrist].compactMap { wrist in
                        wrist.flatMap { $0.confidence >= 0.3 ? CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) : nil }
                    }
                    let hands = wrists.isEmpty ? nil : CGPoint(
                        x: wrists.map(\.x).reduce(0, +) / CGFloat(wrists.count), y: wrists.map(\.y).reduce(0, +) / CGFloat(wrists.count)
                    )
                    poseSchedule.ran(at: frame.seconds, hands: hands)
                }
            } catch {
                FGLog.pipeline.warning("Pose inference failed for frame \(frame.id): \(error.localizedDescription)")
                timing.recordFrameError(service: .pose)
                pose = nil
            }

            // Await hand pose result (non-blocking — already running concurrently)
            let gripAnchor: GripAnchor?
            do {
                gripAnchor = try await handTask
            } catch {
                gripAnchor = nil
            }

            // Update wrist midpoint for NEXT frame's crop.
            // PRIORITY: Hand-pose grip center > body-pose wrist midpoint.
            // Hand-pose MCP joints (knuckles) are more stable than body-pose wrist
            // estimates and are positioned ~3-5cm closer to the club shaft junction.
            //
            // BOUNDARY GUARD: If the anchor is near the screen edge, clear to trigger
            // full-frame detection (crop would snap to corner, producing garbage).
            let edgeMargin: CGFloat = 0.15
            if let anchor = gripAnchor, anchor.confidence > 0.3 {
                // Use hand-pose grip center (more precise)
                let gx = CGFloat(anchor.position.x)
                let gy = CGFloat(anchor.position.y)
                if gx > edgeMargin, gx < (1.0 - edgeMargin),
                   gy > edgeMargin, gy < (1.0 - edgeMargin) {
                    lastWristMidpoint = CGPoint(x: gx, y: gy)
                } else {
                    lastWristMidpoint = nil
                }
            } else if let poseData = pose, let midHand = poseData.midHand,
                      let lw = poseData.leftWrist, let rw = poseData.rightWrist,
                      lw.confidence > 0.1 || rw.confidence > 0.1 {
                // Fallback: body-pose wrist midpoint
                let wx = CGFloat(midHand.x)
                let wy = CGFloat(midHand.y)
                if wx > edgeMargin, wx < (1.0 - edgeMargin),
                   wy > edgeMargin, wy < (1.0 - edgeMargin) {
                    lastWristMidpoint = CGPoint(x: wx, y: wy)
                } else {
                    lastWristMidpoint = nil
                }
            }

            // Extract club data from separate club detection task.
            // If wrist-guided crop yields no club head, retry with full-frame.
            // This handles DTL mid-backswing where the club head is far from the wrist
            // (0.35-0.45 normalized units — outside the 0.55 crop half-width of 0.275).
            do {
                let (found, seconds) = try await clubTask
                club = found.first
                if found.count > 1 { clubAlternates[frame.id] = Array(found.dropFirst()) }
                frameSeconds.club += seconds
                if club?.clubHead == nil, wristForCrop != nil {
                    clubAlternates[frame.id] = nil
                    // Wrist crop missed the club head — retry without crop
                    fullFrameRetryCount += 1
                    club = try await clubService.detectClub(
                        in: frame.pixelBuffer,
                        frameIndex: frame.id,
                        timestamp: frame.seconds,
                        displayOrientation: displayOrientation,
                        wristPosition: nil
                    )
                    if club?.clubHead != nil {
                        fullFrameRetryHitCount += 1
                        FGLog.club.debug("🔄 Frame[\(frame.id)] full-frame retry found club head (crop missed)")
                    }
                }
            } catch {
                FGLog.pipeline.warning("Club detection failed for frame \(frame.id): \(String(describing: error))")
                timing.recordFrameError(service: .club)
                club = nil
            }

            do {
                let (found, seconds) = try await phaseTask
                phase = found
                frameSeconds.phase += seconds
            } catch {
                FGLog.pipeline.warning("Phase detection failed for frame \(frame.id): \(error.localizedDescription)")
                timing.recordFrameError(service: .phase)
                phase = nil
            }

            frameSeconds.frames += 1
            frameSeconds.models += CFAbsoluteTimeGetCurrent() - frameInferenceStart
            let trackersStart = CFAbsoluteTimeGetCurrent()
            // Three-tier club tracking fallback:
            // Tier 1: YOLO keypoint detection (primary, ~87.6% rate)
            // Tier 2: Vision object tracking (seeds from YOLO, tracks appearance)
            // Tier 3: Optical flow prediction (samples flow at last known position)
            //
            // Tiers 2 and 3 are off unless asked for (`trackerFallbacks`). Since 15 Nov 2026 their
            // heads are not measurements: the trail stage, the swing finder, the rest tracker and
            // the motion stage all take the detector's heads only, and a frame without one is
            // filled from the path either way. They were still run on every frame the detector
            // missed and their reference pictures kept on every frame: 0.6–1.7 s of an 11 s
            // analysis on a Mac (16 Nov 2026).
            if !trackerFallbacks {
                if let clubHead = club?.clubHead { lastKnownClubHeadPosition = clubHead.center }
            } else if let clubHead = club?.clubHead {
                // Tier 1 hit: seed trackers and record position
                // YOLO output is in display space (transformed by ClubDetectionService).
                // Vision tracker operates on raw pixel buffers (storage space) with bottom-left origin,
                // so we must: (1) inverse-transform display→storage, (2) Y-flip top-left→bottom-left.
                let storageBBox = displayOrientation.inverseTransformRect(clubHead.boundingBox)
                let visionBBox = CGRect(
                    x: storageBBox.minX,
                    y: 1.0 - storageBBox.minY - storageBBox.height,
                    width: storageBBox.width,
                    height: storageBBox.height
                )
                visionClubTracker.updateWithDetection(visionBBox, confidence: clubHead.confidence)
                opticalFlowTracker.updateReference(frame.pixelBuffer)
                lastKnownClubHeadPosition = clubHead.center
            } else {
                // YOLO missed — try Tier 2 (Vision tracker) then Tier 3 (optical flow)
                var tier2Succeeded = false

                if !visionClubTracker.needsRedetection {
                    // Tier 2: Vision object tracking
                    // autoreleasepool drains VNTrackObjectRequest intermediates per frame
                    if let trackedPos = autoreleasepool(invoking: { visionClubTracker.track(in: frame.pixelBuffer) }) {
                        // Vision tracker returns bottom-left origin coordinates in storage space.
                        // Convert: (1) Y-flip bottom-left→top-left, (2) transform storage→display.
                        let visionBBox = visionClubTracker.currentBoundingBox
                            ?? CGRect(x: trackedPos.x - 0.02, y: trackedPos.y - 0.02, width: 0.04, height: 0.04)
                        let storageBBox = CGRect(
                            x: visionBBox.minX,
                            y: 1.0 - visionBBox.minY - visionBBox.height,
                            width: visionBBox.width,
                            height: visionBBox.height
                        )
                        let storagePos = CGPoint(x: trackedPos.x, y: 1.0 - trackedPos.y)
                        let displayBBox = displayOrientation.transformRect(storageBBox)
                        let displayPos = displayOrientation.transformPoint(storagePos)
                        let trackedHead = ClubComponent(
                            type: .clubHead,
                            boundingBox: displayBBox,
                            mask: nil,
                            confidence: visionClubTracker.currentConfidence * 0.7
                        )
                        var components: [ClubComponent] = [trackedHead]
                        if let grip = club?.grip { components.append(grip) }
                        if let shaft = club?.shaft { components.append(shaft) }
                        club = ClubDetection(
                            frameIndex: frame.id,
                            timestamp: frame.seconds,
                            components: components,
                            source: .visionTracker
                        )
                        opticalFlowTracker.updateReference(frame.pixelBuffer)
                        lastKnownClubHeadPosition = displayPos
                        tier2Succeeded = true
                    }
                }

                // Tier 3: Optical flow prediction
                // Runs when: Vision tracker failed, needs redetection, or returned nil
                if !tier2Succeeded,
                   let lastPos = lastKnownClubHeadPosition,
                   let flowResult = await opticalFlowTracker.predictPosition(
                       in: frame.pixelBuffer,
                       // Optical flow operates in STORAGE space.
                       // Inverse-transform display→storage for correct flow sampling.
                       lastKnownPosition: displayOrientation.inverseTransformPoint(lastPos)
                   ) {
                    let displayFlowPos = displayOrientation.transformPoint(flowResult.position)
                    let flowBBox = CGRect(
                        x: displayFlowPos.x - 0.02,
                        y: displayFlowPos.y - 0.02,
                        width: 0.04,
                        height: 0.04
                    )
                    let flowHead = ClubComponent(
                        type: .clubHead,
                        boundingBox: flowBBox,
                        mask: nil,
                        confidence: flowResult.confidence
                    )
                    var components: [ClubComponent] = [flowHead]
                    if let grip = club?.grip { components.append(grip) }
                    if let shaft = club?.shaft { components.append(shaft) }
                    club = ClubDetection(
                        frameIndex: frame.id,
                        timestamp: frame.seconds,
                        components: components,
                        source: .opticalFlow
                    )
                    lastKnownClubHeadPosition = displayFlowPos
                }
            }

            // Always keep the flow tracker's reference frame fresh, even on complete misses.
            // Without this, the reference goes stale during detection gaps, causing larger
            // displacements that exceed the flow model's search radius. Use updateReferenceOnly
            // (doesn't reset prediction counter) so the flow chain continues through gaps.
            if trackerFallbacks, club?.source != .yolo, club?.source != .visionTracker {
                opticalFlowTracker.updateReferenceOnly(frame.pixelBuffer)
            }

            frameSeconds.trackers += CFAbsoluteTimeGetCurrent() - trackersStart

            // Record tracking source for diagnostics
            timing.recordClubDetection(
                source: club?.source,
                phase: phase?.phase,
                confidence: club?.clubHead?.confidence
            )

            // Early-frame constraint: first 10 processed frames must be Background or Address.
            // The CNN can hallucinate mid-swing phases on the first few frames before temporal
            // context stabilizes. Override with the best valid phase from allConfidences.
            if frameCount <= 10, let detected = phase,
               detected.phase != .background, detected.phase != .address {
                let validPhases: [SwingPhase] = [.background, .address]
                let bestValid = validPhases.max(by: {
                    (detected.allConfidences[$0] ?? 0) < (detected.allConfidences[$1] ?? 0)
                }) ?? .address
                phase = SwingPhaseDetection(
                    frameIndex: detected.frameIndex,
                    timestamp: detected.timestamp,
                    phase: bestValid,
                    confidence: detected.allConfidences[bestValid] ?? detected.confidence * 0.5,
                    boundingBox: detected.boundingBox,
                    allConfidences: detected.allConfidences
                )
            }

            FGLog.mlSignpost.endInterval("FrameInference", frameInferenceState)
            timing.recordFrameInference(startTime: frameInferenceStart)

            // Record per-frame confidences for quality score
            if let poseConf = pose?.overallConfidence {
                timing.recordPoseConfidence(poseConf)
            }
            if let phaseConf = phase?.confidence {
                timing.recordPhaseConfidence(phaseConf)
            }
            // Club confidence is already tracked via timing.recordClubDetection()

            // Check for swing completion (if enabled)
            if var detector = completionDetector, swingCompletionFrame == nil {
                // Need: phase, wrist position, club position (optional), hip height
                if let currentPhase = phase?.phase,
                   let poseData = pose,
                   poseData.keypoints.count > KeypointIndex.rightHip.rawValue {
                    let rightWrist = poseData.keypoints[KeypointIndex.rightWrist.rawValue]
                    let rightHip = poseData.keypoints[KeypointIndex.rightHip.rawValue]

                    // Get club head position if available
                    let clubHeadPos: CGPoint? = {
                        if let clubHead = club?.components.first(where: { $0.type == .clubHead }) {
                            let bbox = clubHead.boundingBox
                            return CGPoint(x: bbox.midX, y: bbox.midY)
                        }
                        return nil
                    }()

                    // Update completion detector
                    let result = detector.update(
                        frameIndex: frame.id,
                        timestamp: frame.seconds,
                        phase: currentPhase,
                        wristPosition: CGPoint(x: CGFloat(rightWrist.x), y: CGFloat(rightWrist.y)),
                        clubPosition: clubHeadPos,
                        hipHeight: CGFloat(rightHip.y)
                    )

                    // Update detector state
                    completionDetector = detector

                    if result.isComplete {
                        swingCompletionFrame = result.completionFrame
                    }
                }
            }

            // Track frames after completion
            if swingCompletionFrame != nil {
                framesAfterCompletion += 1

                // Early exit if we've processed enough buffer frames
                if framesAfterCompletion >= completionConfig.bufferFrames {
                    break
                }
            }

            // --- Selective Frame Retention for Ball Flight ---
            // Once impact (or later phases) are detected by the CNN, retain
            // pixel buffers so Pass 2 ball flight can skip the video re-read.
            if retentionEnabled {
                let detectedPhase = phase?.phase ?? .background
                let isPostImpactPhase = (detectedPhase == .impact
                    || detectedPhase == .followThrough
                    || detectedPhase == .finish)

                if isPostImpactPhase, !impactDetectedInPass1 {
                    // First detection of impact — flush pre-impact ring buffer
                    impactDetectedInPass1 = true
                    retainedImpactFrameIndex = frame.id

                    // Copy pre-impact frames from ring buffer
                    for (buf, idx, ts, pts) in recentFrameRing {
                        if retainedPostImpactFrames.count < maxRetainedFrames {
                            if let copy = Self.copyPixelBuffer(buf) {
                                retainedPostImpactFrames.append((copy, idx, ts, pts))
                            }
                        }
                    }
                    recentFrameRing.removeAll()
                }

                if impactDetectedInPass1 {
                    // Retain this post-impact frame (copy to decouple from pool)
                    if retainedPostImpactFrames.count < maxRetainedFrames {
                        // Re-check memory every 10 retained frames to prevent jetsam on 4GB devices.
                        // Conditions change during processing as ML models allocate/deallocate.
                        #if os(iOS) || os(watchOS) || os(tvOS)
                            if !retainedPostImpactFrames.isEmpty,
                               retainedPostImpactFrames.count.isMultiple(of: 10) {
                                let availableBytes = os_proc_available_memory()
                                let minimumFreeBytes: UInt64 = 200 * 1024 * 1024 // 200MB safety margin
                                if availableBytes < minimumFreeBytes {
                                    FGLog.pipeline.warning(
                                        "Frame retention stopped at \(retainedPostImpactFrames.count) frames: only \(availableBytes / 1024 / 1024)MB available"
                                    )
                                    retentionEnabled = false
                                }
                            }
                        #endif
                        if retentionEnabled, let copy = Self.copyPixelBuffer(frame.pixelBuffer) {
                            retainedPostImpactFrames.append((copy, frame.id, frame.seconds, frame.timestamp))
                        }
                    }
                } else {
                    // Pre-impact: maintain ring buffer of recent frames
                    if let copy = Self.copyPixelBuffer(frame.pixelBuffer) {
                        recentFrameRing.append((copy, frame.id, frame.seconds, frame.timestamp))
                        // Evict oldest if over capacity
                        if recentFrameRing.count > preImpactBufferSize {
                            recentFrameRing.removeFirst()
                        }
                    }
                }
            }

            // Update phase for adaptive frame skipping on next iteration
            lastDetectedPhase = phase?.phase

            if wasInDenseWindow {
                clubRest.add(time: frame.seconds, head: club.flatMap { $0.source == .yolo ? $0.clubHead?.center : nil })
            }

            // Store results WITHOUT the pixel buffer to save memory
            frameMap[frame.id] = FrameData(
                frameIndex: frame.id,
                timestamp: frame.seconds,
                presentationTime: frame.timestamp,
                pixelBuffer: nil, // DROP IMMEDIATELY
                frameRate: frameRate,
                pose: pose,
                club: club,
                phase: phase,
                gripAnchor: gripAnchor,
                isSynthetic: frame.isSynthetic
            )
        }

        // Clear ring buffer — no longer needed after Pass 1
        recentFrameRing.removeAll()

        FGLog.pipelineSignpost.endInterval("Pass1-Extraction", pass1State)
        timing.markPass1End()

        // Log frame retention results
        if !retainedPostImpactFrames.isEmpty {
            FGLog.pipeline.info(
                "Frame retention: \(retainedPostImpactFrames.count) post-impact buffers retained for ball flight (impact frame: \(retainedImpactFrameIndex ?? -1))"
            )
        } else if retentionEnabled {
            FGLog.pipeline.info("Frame retention: no impact detected in Pass 1, will fall back to video re-read")
        }

        // Check for critical failures after Pass 1
        // Count frames with each type of detection to diagnose issues
        let framesWithPose = frameMap.values.count(where: { $0.pose != nil })
        let framesWithClub = frameMap.values.count(where: { $0.club != nil })
        let framesWithPhase = frameMap.values.count(where: { $0.phase != nil })

        if frameMap.isEmpty {
            FGLog.pipeline.error("No frames extracted from video — returning early")
            return SwingAnalysisResult(
                frames: [:],
                metrics: nil,
                ballFlight: nil,
                shotOutcome: nil,
                completionFrame: nil,
                error: SwingAnalysisError(
                    code: "NO_FRAMES",
                    message: "No frames could be extracted from the video."
                ),
                cameraView: nil,
                validationResult: nil,
                pipelineMetrics: nil,
                warnings: warnings
            )
        } else if framesWithPose == 0 && framesWithClub == 0 {
            resultError = SwingAnalysisError(
                code: "NO_DETECTIONS",
                message: "No person or club detected in the video. Please ensure the golfer is visible."
            )
        } else if framesWithPose < 5 {
            // Partial detection - log warning but continue
            FGLog.pipeline.warning("⚠️ Low pose detection rate: only \(framesWithPose) frames with pose data")
            warnings.append(PipelineWarning(
                code: "LOW_POSE_COUNT",
                message: "Low pose detection: \(framesWithPose)/\(frameMap.count) frames",
                stage: "pass1"
            ))
        }

        if framesWithClub == 0, frameMap.count > 10 {
            FGLog.pipeline.warning("⚠️ No club detected in any frame (\(frameMap.count) frames)")
            warnings.append(PipelineWarning(
                code: "NO_CLUB_DETECTION",
                message: "No club detected in any frame",
                stage: "pass1"
            ))
        }

        // Pass 1 error summary
        let totalErrors = timing.totalFrameErrors
        if totalErrors > 0 {
            FGLog.pipeline.warning(
                "Pass 1 errors: pose=\(timing.poseErrorCount), club=\(timing.clubErrorCount), phase=\(timing.phaseErrorCount) (total=\(totalErrors) across \(frameCount) frames)"
            )
        }

        // Check cancellation before starting Pass 2
        try Task.checkCancellation()

        // Thermal-adaptive degradation: check device thermal state before expensive Pass 2 stages.
        // Under heavy thermal pressure, CPU/GPU/ANE clocks are throttled, making full analysis
        // paradoxically slower. Skip expensive stages for faster partial results.
        let thermalLevel = thermalLevelOverride ?? Self.thermalDegradationLevel()
        if thermalLevel != .none {
            let levelName = thermalLevel == .minimal ? "CRITICAL (minimal — CNN phases only)" : "SERIOUS (skip 3D lifting)"
            FGLog.pipeline.warning("🌡️ Thermal degradation active: \(levelName). Some analysis stages will be skipped.")
            warnings.append(PipelineWarning(
                code: thermalLevel == .minimal ? "THERMAL_CRITICAL" : "THERMAL_SERIOUS",
                message: "Thermal degradation active: \(levelName)",
                stage: "pass2_init"
            ))
        }

        // Pass 2: Sequence Analysis & Refinement
        //
        // Dependency analysis (Feb 2026):
        //   0. Club Trail      — reads .club,.pose,.phase → writes .club
        //   1. Phase Refinement — reads .pose,.phase,.club (CNN fallback) → writes .phase
        //   2. Camera View      — reads .pose only → writes local (cameraViewResult)
        //   3. Biomechanics 3D  — reads .pose,.phase (refined), camera view → writes .pose3D, metrics
        //   4. Impact Refinement — reads .phase,.club,.pose → writes .phase (moves impact)
        //   5. Ball Flight      — reads source + impactTime + metrics → writes local (ballFlight)
        //   6. Shot Outcome     — reads frameMap .club + impactIdx → writes local (shotOutcome)
        //   7. Validation       — reads metrics + cameraView → writes local (validationResult)
        //
        // Stages 0→1→2→3→4 must be sequential (genuine data dependencies).
        // Stages 5+6+7 are independent and could run concurrently (~7ms savings).
        // Not parallelized: savings < 1% of total pass time; Task #16 (selective frame
        // retention) eliminates ball flight's 50-100ms video re-read entirely.
        let pass2State = FGLog.pipelineSignpost.beginInterval("Pass2-Refinement")
        timing.markPass2Start()
        // A pose for every analysed frame the pose model was not run on (`PoseSchedule`)
        let posesFilled = PoseSchedule().fill(&frameMap)
        if posesFilled > 0 {
            FGLog.pipeline.info("🧍 Body pose run on \(frameSeconds.poses) of \(frameSeconds.frames) analysed frames; \(posesFilled) drawn between their neighbours")
        }
        // The detector's other proposals, on the frames where it made more than one: each with a
        // head, the most confident first. Which of a frame's proposals is the club is decided
        // further down, once the swing is found, from what moves in the picture (`MotionHeadStage`).
        let otherProposals: [Int: [ClubDetection]] = clubAlternates.compactMapValues { others in
            let withHeads = others.filter { $0.clubHead != nil }
            return withHeads.isEmpty ? nil : withHeads
        }.filter { frameMap[$0.key]?.club?.source == .yolo && frameMap[$0.key]?.club?.clubHead != nil }
        clubAlternates.removeAll()

        // Snapshot raw Pass 1 club positions BEFORE any Pass 2 processing, for
        // diagnostics and the raw-trail debug overlay (the post-processor below
        // gates, inpaints and smooths what goes into `frames`).
        let rawClubObservations: [Int: RawClubObservation] = frameMap.reduce(into: [:]) { result, entry in
            if let club = entry.value.club, let head = club.clubHead {
                result[entry.key] = RawClubObservation(
                    position: head.center,
                    timestamp: entry.value.timestamp,
                    confidence: head.confidence,
                    source: club.source
                )
            }
        }

        // Sort frames to ensure correct temporal order
        let sortedIndices = frameMap.keys.sorted()
        FGLog.pipeline
            .info(
                "🔄 Pass 2 START: \(sortedIndices.count) frames collected from Pass 1 (poses: \(framesWithPose), clubs: \(framesWithClub), phases: \(framesWithPhase))\(fullFrameRetryCount > 0 ? ", fullFrameRetries: \(fullFrameRetryCount) tried / \(fullFrameRetryHitCount) found" : "")"
            )

        // Report progress: 80% (Pass 2 starting)
        onProgress?(0.80)

        // B22: Check cancellation before club trail processing (~200ms stage)
        try Task.checkCancellation()

        // Early camera view detection (before Stage 0) — needed to configure
        // PhysicsConstraintFilter correctly. The side constraint and angular velocity
        // checks assume face-on geometry (screen X = trail/lead). In DTL, screen X
        // is the depth axis, making these checks meaningless or harmful.
        // Also gates HandednessDetector: its swing-direction signal (50% weight)
        // gives confidently WRONG results for DTL.
        //
        // The view the golfer picked on the camera wins: the detector has only been tested on
        // synthetic poses, and its guess silently decided the plane line, the face-on stages and the
        // report while the user's choice only labelled the header (Docs/APP_STATUS_AUDIT_2026-11-18.md,
        // finding 2). Imports, which have no choice, are detected.
        let fixedView = knownCameraView.flatMap { $0 == .unknown ? nil : $0 }
        let earlyPoseFrames = sortedIndices.compactMap { frameMap[$0]?.pose }
        let earlyCameraViewResult = fixedView.map {
            CameraViewDetectionResult(view: $0, confidence: 1, dtlScore: $0 == .downTheLine ? 1 : 0, faceOnScore: $0 == .faceOn ? 1 : 0)
        } ?? CameraViewDetector().detectView(from: earlyPoseFrames)
        let isDTL = earlyCameraViewResult.view == .downTheLine
        FGLog.pipeline.info(
            "📷 Early camera view: \(earlyCameraViewResult.view.displayName) (confidence: \(String(format: "%.1f%%", earlyCameraViewResult.confidence * 100)), dtl=\(String(format: "%.2f", earlyCameraViewResult.dtlScore)), faceOn=\(String(format: "%.2f", earlyCameraViewResult.faceOnScore)))"
        )

        let clubTrailStart = CFAbsoluteTimeGetCurrent()
        // COORDINATE SPACE: the club trail operates in display-space [0,1]. All club detections
        // are in display space after Pass 1 transforms them from storage/YOLO space.
        //
        // Stage 0, Club Trail: gate → inpaint → smooth (ClubTrailPostProcessor). Every limit is in
        // seconds or normalized units, so the result does not depend on the capture frame rate.
        let adaptiveConfig = detectionConfig ?? AdaptiveDetectionConfig(frameRate: frameRate)
        adaptiveConfig.logConfiguration()

        // Handedness is the caller's, never a guess from the clip (see `analyze`)
        FGLog.pipeline.info("🤚 Handedness: \(handedness.displayName) (given, not guessed)")

        // Observations are the raw Pass 1 heads; targets are processed frames without a head.
        var observations: [ClubTrailPostProcessor.Observation] = []
        var targets: [ClubTrailPostProcessor.Target] = []
        var lastTargetPivot: CGPoint?
        var golferHeights: [CGFloat] = []
        for frameIndex in sortedIndices {
            if let pose = frameMap[frameIndex]?.pose, let height = SwingLocator.golferHeight(of: pose) { golferHeights.append(height) }
        }
        // What the club's reach and the swing's speed and rise are measured against: the golfer on
        // every analysed frame, or on the first look when the pose found no one after it
        let golferHeight = SwingLocator.bodyHeight(from: golferHeights) ?? locatorBodyHeight

        // Which of the pose's wrists are the hands on the club (`HandsTracker`). From behind the
        // pose puts the hidden lead wrist on one spot near the hip for much of the swing, and the
        // middle of the two wrists is then nowhere near the grip.
        func poseWrists(_ pose: FrameKeypoints?) -> HandsTracker.Wrists {
            HandsTracker.Wrists(
                left: pose?.leftWrist.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) },
                leftConfidence: pose?.leftWrist?.confidence ?? 0,
                right: pose?.rightWrist.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) },
                rightConfidence: pose?.rightWrist?.confidence ?? 0
            )
        }
        var trackedHands: [Int: HandsTracker.Wrists] = [:]
        var handsSummary: HandsTracker.Summary?
        if let golferHeight {
            // Measured poses only: a pose drawn between two others (`PoseSchedule`) would put a
            // wrist half way between a right place and a wrong one
            let handsFrames = sortedIndices.compactMap { index -> HandsTracker.Frame? in
                guard let data = frameMap[index], let measured = data.pose, !measured.isSmoothed else { return nil }
                let wrists = poseWrists(data.pose)
                let sureGrip = data.club.flatMap { club in
                    club.source == .yolo && (club.clubHead?.confidence ?? 0) >= HandsTracker.sureGrip ? club.grip?.center : nil
                }
                return HandsTracker.Frame(
                    index: index, time: data.timestamp, left: wrists.left, leftConfidence: wrists.leftConfidence,
                    right: wrists.right, rightConfidence: wrists.rightConfidence, grip: sureGrip
                )
            }
            let tracked = HandsTracker().track(handsFrames, aspect: CGFloat(videoAspectRatio), golferHeight: golferHeight)
            // and the frames between them take the hands from the tracked ones either side
            trackedHands = HandsTracker.filled(
                tracked.wrists, measured: handsFrames.map { ($0.index, $0.time) },
                frames: sortedIndices.compactMap { index in frameMap[index].map { (index, $0.timestamp) } },
                within: PoseSchedule.Configuration().maxFill
            )
            handsSummary = tracked.summary
            FGLog.pipeline.info(
                "🤲 Hands: wrists apart on \(tracked.summary.apart) of \(tracked.summary.frames) frames; \(tracked.summary.dropped) wrists dropped, \(tracked.summary.placed) placed beside the other, \(tracked.summary.skipped) frames left without hands"
            )
        }
        func hands(_ index: Int, _ pose: FrameKeypoints?) -> HandsTracker.Wrists {
            trackedHands[index] ?? (pose?.isSmoothed == true ? .none : poseWrists(pose))
        }
        /// A club the detector proposed on a frame, as a measurement for the club path
        func observation(of club: ClubDetection, on frameData: FrameData) -> ClubTrailPostProcessor.Observation? {
            guard let clubHead = club.clubHead else { return nil }
            let pose = frameData.pose
            let wrists = hands(frameData.frameIndex, pose)
            // Lead shoulder X for the side constraint (face-on only)
            let shoulderMidX: Float? = if let pose, !isDTL,
                   let left = pose.leftShoulder, let right = pose.rightShoulder {
                (left.x + right.x) / 2 // shoulder midpoint (body midline)
            } else {
                nil
            }
            return ClubTrailPostProcessor.Observation(
                frameIndex: frameData.frameIndex,
                timestamp: frameData.timestamp,
                position: clubHead.center,
                confidence: clubHead.confidence,
                source: club.source,
                headBox: clubHead.boundingBox,
                gripCenter: club.grip.map(\.center),
                leftWrist: wrists.left,
                leftWristConfidence: wrists.leftConfidence,
                rightWrist: wrists.right,
                rightWristConfidence: wrists.rightConfidence,
                shoulderMidX: shoulderMidX,
                phase: frameData.phase?.phase
            )
        }

        for frameIndex in sortedIndices {
            guard let frameData = frameMap[frameIndex] else { continue }
            let pose = frameData.pose
            let wrists = hands(frameIndex, pose)
            let leftWrist = wrists.left
            let rightWrist = wrists.right
            let leftWristConfidence = wrists.leftConfidence
            let rightWristConfidence = wrists.rightConfidence
            let gripCenter = frameData.club?.grip.map(\.center)

            if let club = frameData.club, let made = observation(of: club, on: frameData) {
                observations.append(made)
            } else {
                let pivot = PhysicsConstraintFilter.derivePivot(
                    gripCenter: gripCenter,
                    leftWrist: leftWrist,
                    leftWristConfidence: leftWristConfidence,
                    rightWrist: rightWrist,
                    rightWristConfidence: rightWristConfidence,
                    minWristConfidence: PhysicsConstraintFilter.Configuration.default.minWristConfidence,
                    fallback: lastTargetPivot
                )
                lastTargetPivot = pivot ?? lastTargetPivot
                targets.append(ClubTrailPostProcessor.Target(frameIndex: frameIndex, timestamp: frameData.timestamp, pivot: pivot))
            }
        }
        FGLog.pipeline.info("🏌️ Club Tracking: \(observations.count)/\(sortedIndices.count) processed frames have a raw club head")

        // The swing itself, from the club's own motion. It replaces the pose phase labels as the
        // anchor for the club path and the phase marks, and its backswing tells the trail stage
        // how long the club is.
        // The hands on every analysed frame of the stretches the swing is looked for in: the top
        // of the backswing is read from them whether or not a head was found on the frame
        let handsPath: [SwingFinder.HandsSample] = sortedIndices.compactMap { index in
            guard let frameData = frameMap[index],
                  denseWindows.isEmpty || denseWindows.contains(where: { $0.contains(frameData.timestamp) })
            else { return nil }
            let wrists = hands(index, frameData.pose)
            let sure = [(wrists.left, wrists.leftConfidence), (wrists.right, wrists.rightConfidence)]
                .compactMap { wrist, confidence in confidence >= SwingFinder.minWristConfidence ? wrist : nil }
            guard !sure.isEmpty else { return nil }
            return SwingFinder.HandsSample(
                time: frameData.timestamp,
                position: CGPoint(x: sure.map(\.x).reduce(0, +) / CGFloat(sure.count), y: sure.map(\.y).reduce(0, +) / CGFloat(sure.count))
            )
        }
        func findSwing(in observations: [ClubTrailPostProcessor.Observation], rough: Bool = false) -> SwingFinder.Swing? {
            SwingFinder(configuration: rough ? .rough : SwingFinder.Configuration()).findMainSwing(
                in: SwingFinder.samples(
                    from: observations,
                    minConfidence: adaptiveConfig.clubHeadConfidenceThreshold,
                    within: denseWindows.isEmpty ? nil : denseWindows
                ),
                aspect: CGFloat(videoAspectRatio),
                golferHeight: golferHeight,
                hands: handsPath
            )
        }
        var clubSwing = findSwing(in: observations)
        // Below slow motion the detector alone often cannot show the downswing (at 24 frames a
        // second it is five frames, and on the owner's clips of 16 Nov 2026 the detector was on
        // the golfer's body for all five). A rough find then says where to look for the club in
        // what moves between frames, and only a swing found again from that, by the full rules, counts.
        var roughSwing = false
        if clubSwing == nil, motionHeads, frameRate < 200 {
            clubSwing = findSwing(in: observations, rough: true)
            roughSwing = clubSwing != nil
        }

        // The club at rest before the swing: where the detector's most confident "club" is
        // something else while the club is still seen lying where it was, the proposal on the
        // club is the club, and a frame with no such proposal has no club head (`RestingClub`).
        // Settled here, before the motion stage, which looks only from 0.4 s before the top.
        var restSettled = RestingClub.Settled()
        var takenAtRest: [Int: Int] = [:]
        if let swing = clubSwing, !roughSwing {
            let atRest = sortedIndices.compactMap { index -> RestingClub.Frame? in
                guard let data = frameMap[index], let club = data.club, club.source == .yolo, let head = club.clubHead else { return nil }
                let wrists = hands(index, data.pose)
                let sure = [(wrists.left, wrists.leftConfidence), (wrists.right, wrists.rightConfidence)]
                    .compactMap { wrist, confidence in confidence >= SwingFinder.minWristConfidence ? wrist : nil }
                return RestingClub.Frame(
                    index: index, time: data.timestamp, head: head.center,
                    others: (otherProposals[index] ?? []).compactMap { $0.clubHead?.center },
                    hands: sure.isEmpty ? nil : CGPoint(
                        x: sure.map(\.x).reduce(0, +) / CGFloat(sure.count), y: sure.map(\.y).reduce(0, +) / CGFloat(sure.count)
                    )
                )
            }
            restSettled = RestingClub.settle(
                atRest, swing: swing, aspect: CGFloat(videoAspectRatio), until: swing.top.time - MotionHeadStage.before
            )
            if !restSettled.isEmpty {
                takenAtRest = Self.settleProposals(
                    taken: restSettled.taken, rejected: restSettled.rejected, others: otherProposals, in: &frameMap
                )
                for index in takenAtRest.keys {
                    guard let data = frameMap[index], let club = data.club, var made = observation(of: club, on: data),
                          let place = observations.firstIndex(where: { $0.frameIndex == index })
                    else { continue }
                    // Its place says it is the club, whatever the detector made of it
                    made.seenAtRest = true
                    observations[place] = made
                }
                observations.removeAll { restSettled.rejected.contains($0.frameIndex) }
                for index in restSettled.rejected {
                    guard let data = frameMap[index] else { continue }
                    let wrists = hands(index, data.pose)
                    let pivot = PhysicsConstraintFilter.derivePivot(
                        gripCenter: nil,
                        leftWrist: wrists.left,
                        leftWristConfidence: wrists.leftConfidence,
                        rightWrist: wrists.right,
                        rightWristConfidence: wrists.rightConfidence,
                        minWristConfidence: PhysicsConstraintFilter.Configuration.default.minWristConfidence,
                        fallback: nil
                    )
                    targets.append(ClubTrailPostProcessor.Target(frameIndex: index, timestamp: data.timestamp, pivot: pivot))
                }
                targets.sort { $0.frameIndex < $1.frameIndex }
                clubSwing = findSwing(in: observations) ?? clubSwing
                let taken = takenAtRest.count, notTheClub = restSettled.rejected.count
                FGLog.pipeline.info(
                    "🏌️ Club at rest: the proposal lying on the resting club is the club on \(taken) frames; no club head on \(notTheClub) more"
                )
            }
        }

        // The head from what moves in the picture, where the detector missed it or is on
        // something else (`MotionHeadStage`). Its heads join the detector's as measurements, the
        // detector heads it contradicts are dropped, and the swing is found again from the result.
        var motionSummary: MotionHeadSummary?
        var motionCandidates: [Int: [MotionCandidateFrame.Candidate]] = [:]
        // Frames whose detector head the motion stage dropped: nothing changing under it, and the club
        // somewhere else. They leave the result with the path stage's own rejections, further down.
        var headsDroppedByMotion: Set<Int> = []
        // Frames where another of the detector's proposals than its most confident became the
        // club (which one: 1 for its second), and what was changing under each proposal
        var proposalsTaken: [Int: Int] = takenAtRest
        var proposalSupport: [Int: [Double]] = [:]
        if motionHeads, let swing = clubSwing, let golferHeight {
            let reach = ClubTrailPostProcessor.Reach(golferHeight: golferHeight, aspect: CGFloat(videoAspectRatio))
            func sureWrists(_ index: Int, _ pose: FrameKeypoints?) -> [CGPoint] {
                let wrists = hands(index, pose)
                return [(wrists.left, wrists.leftConfidence), (wrists.right, wrists.rightConfidence)].compactMap { wrist, confidence in
                    confidence >= 0.3 ? wrist : nil
                }
            }
            // The club's length as it reads at address; the longest reach on the way back only
            // when the address was not seen (it is too long when the detector is on a net post)
            let longestReach = reach.clubLength(observations, backswing: swing.takeaway.time ... swing.top.time)
            let measuredLength = reach.addressLength(observations, takeaway: swing.takeaway.time) ?? longestReach
            if let clubLength = measuredLength {
                let stageFrames = sortedIndices.compactMap { index -> MotionHeadStage.Frame? in
                    guard let data = frameMap[index] else { return nil }
                    let head = data.club.flatMap { club in club.source == .yolo ? club.clubHead.map { ($0.center, $0.confidence) } : nil }
                    let alternates = head == nil ? [] : (otherProposals[index] ?? []).compactMap { other in
                        other.clubHead.map { (position: $0.center, confidence: $0.confidence) }
                    }
                    return MotionHeadStage.Frame(
                        index: index, timestamp: data.timestamp, wrists: sureWrists(index, data.pose), head: head, alternates: alternates,
                        body: Self.limbs(of: data.pose, golferHeight: golferHeight, aspect: CGFloat(videoAspectRatio))
                    )
                }
                let lengthInFrameHeights = clubLength * golferHeight
                let motion = try await MotionHeadStage().run(
                    source: source, frames: stageFrames, swing: swing, clubLength: lengthInFrameHeights,
                    longestReach: longestReach.map { $0 * golferHeight },
                    frameRate: frameRate, displayOrientation: displayOrientation
                )
                motionSummary = motion.summary
                motionCandidates = motion.candidates
                headsDroppedByMotion = motion.rejected
                proposalSupport = motion.support
                // Where another of the detector's proposals is the club, the frame gets that
                // proposal, and its head is the path's measurement there
                let takenByMotion = Self.settleProposals(
                    taken: motion.taken, rejected: motion.rejected, others: otherProposals, in: &frameMap
                )
                proposalsTaken.merge(takenByMotion) { _, byMotion in byMotion }
                for index in takenByMotion.keys {
                    guard let data = frameMap[index], let club = data.club, let made = observation(of: club, on: data),
                          let place = observations.firstIndex(where: { $0.frameIndex == index })
                    else { continue }
                    observations[place] = made
                }
                // The detector heads its path holds: the path stage keeps them whatever their
                // confidence or their distance from the hands
                for place in observations.indices where observations[place].source == .yolo && motion.held.contains(observations[place].frameIndex) {
                    observations[place].heldByMotionPath = true
                }
                if let reason = motion.summary.skipped {
                    FGLog.pipeline.info("🎯 Motion heads: not used (\(reason))")
                } else {
                    FGLog.pipeline.info(
                        "🎯 Motion heads: \(motion.summary.seen) seen moving, \(motion.summary.still) at rest, \(motion.summary.rejected) detector heads dropped (\(motion.summary.onTheShaft ?? 0) on the shaft), \(motion.taken.count) taken from its other proposals, \(motion.summary.sure) sure; \(String(format: "%.1f", motion.summary.changedShare * 100))% of the picture changing; \(String(format: "%.2f", motion.summary.seconds)) s"
                    )
                }
                if !motion.sightings.isEmpty || !motion.rejected.isEmpty {
                    let side = 0.08 * lengthInFrameHeights
                    var kept = observations.filter { !motion.rejected.contains($0.frameIndex) && motion.sightings[$0.frameIndex] == nil }
                    for (index, sighting) in motion.sightings {
                        // A frame the models were not run on has a time (from the second reading) and no pose
                        let data = frameMap[index]
                        guard let timestamp = data?.timestamp ?? motion.times[index] else { continue }
                        let pose = data?.pose
                        let shoulderMidX: Float? = if let pose, !isDTL,
                               let left = pose.leftShoulder, let right = pose.rightShoulder {
                            (left.x + right.x) / 2 // shoulder midpoint (body midline)
                        } else {
                            nil
                        }
                        kept.append(ClubTrailPostProcessor.Observation(
                            frameIndex: index,
                            timestamp: timestamp,
                            position: sighting.position,
                            confidence: sighting.kind == .motion ? 0.8 : 0.6,
                            source: .motion,
                            headBox: CGRect(
                                x: sighting.position.x - side / CGFloat(videoAspectRatio) / 2, y: sighting.position.y - side / 2,
                                width: side / CGFloat(videoAspectRatio), height: side
                            ),
                            gripCenter: nil,
                            leftWrist: hands(index, pose).left,
                            leftWristConfidence: hands(index, pose).leftConfidence,
                            rightWrist: hands(index, pose).right,
                            rightWristConfidence: hands(index, pose).rightConfidence,
                            shoulderMidX: shoulderMidX,
                            phase: data?.phase?.phase
                        ))
                    }
                    kept.sort { $0.frameIndex < $1.frameIndex }
                    let withHead = Set(kept.map(\.frameIndex))
                    targets.removeAll { withHead.contains($0.frameIndex) }
                    for index in motion.rejected where !withHead.contains(index) {
                        guard let data = frameMap[index] else { continue }
                        let pose = data.pose
                        let pivot = PhysicsConstraintFilter.derivePivot(
                            gripCenter: nil,
                            leftWrist: hands(index, pose).left,
                            leftWristConfidence: hands(index, pose).leftConfidence,
                            rightWrist: hands(index, pose).right,
                            rightWristConfidence: hands(index, pose).rightConfidence,
                            minWristConfidence: PhysicsConstraintFilter.Configuration.default.minWristConfidence,
                            fallback: nil
                        )
                        targets.append(ClubTrailPostProcessor.Target(frameIndex: index, timestamp: data.timestamp, pivot: pivot))
                    }
                    targets.sort { $0.frameIndex < $1.frameIndex }
                    observations = kept
                    clubSwing = findSwing(in: observations) ?? (roughSwing ? nil : clubSwing)
                    roughSwing = false
                }
            } else {
                FGLog.pipeline.info("🎯 Motion heads: not used (too little of the backswing seen to measure the club)")
            }
        }
        // A rough find the motion stage could not turn into a swing is not a swing
        if roughSwing { clubSwing = nil }

        // Near the top, a head on the golfer's trunk is not the club unless the detector is sure
        // of it (`BodyAtTheTop`; 2 Dec 2026: the shoulders turning taken for the head, and the path
        // dipped onto the golfer's back). Its frame keeps no head, as one the motion stage dropped.
        if let swing = clubSwing {
            let posed = sortedIndices.filter { frameMap[$0]?.pose != nil }
            func trunk(_ index: Int) -> [CGPoint]? {
                if let own = BodyAtTheTop.trunk(of: frameMap[index]?.pose) { return own }
                guard let nearest = posed.min(by: { abs($0 - index) < abs($1 - index) }), abs(nearest - index) <= 2 else { return nil }
                return BodyAtTheTop.trunk(of: frameMap[nearest]?.pose)
            }
            let onTheBody = BodyAtTheTop.notTheClub(observations, top: swing.top.time, trunk: trunk)
            if !onTheBody.isEmpty {
                observations.removeAll { onTheBody.contains($0.frameIndex) }
                headsDroppedByMotion.formUnion(onTheBody)
                for index in onTheBody.sorted() {
                    guard let data = frameMap[index] else { continue }
                    let wrists = hands(index, data.pose)
                    let pivot = PhysicsConstraintFilter.derivePivot(
                        gripCenter: nil,
                        leftWrist: wrists.left,
                        leftWristConfidence: wrists.leftConfidence,
                        rightWrist: wrists.right,
                        rightWristConfidence: wrists.rightConfidence,
                        minWristConfidence: PhysicsConstraintFilter.Configuration.default.minWristConfidence,
                        fallback: nil
                    )
                    targets.append(ClubTrailPostProcessor.Target(frameIndex: index, timestamp: data.timestamp, pivot: pivot))
                }
                targets.sort { $0.frameIndex < $1.frameIndex }
                clubSwing = findSwing(in: observations) ?? clubSwing
                FGLog.pipeline.info("🏌️ Body at the top: \(onTheBody.count) heads on the golfer's trunk dropped")
            }
        }

        // Impact from the strike's sound, where the clip has one where the picture says the strike
        // is (`StrikeSound`): from behind the head's place in the picture times impact 20–35 ms early
        var strikeSummary: StrikeSound.Summary?
        if strikeSound, let swing = clubSwing, let provider = source as? any SoundProviding {
            let heard = await StrikeSound().impact(
                bySight: swing.impact.time, golferHeight: golferHeight, aspect: CGFloat(videoAspectRatio),
                // Below slow motion the picture's impact is read off a line between two frames
                slack: frameRate < 200 ? 1 / frameRate : 0,
                from: provider
            )
            strikeSummary = heard
            if let time = heard.impact {
                let frames = sortedIndices.filter { frameMap[$0] != nil }
                let moment = SwingFinder.moment(at: time, times: frames.compactMap { frameMap[$0]?.timestamp }, frames: frames)
                clubSwing = swing.with(impact: moment)
                FGLog.pipeline.info(
                    "🔊 Impact from the strike sound: f\(moment.frameIndex), \(String(format: "%+.1f", (time - swing.impact.time) * 1000)) ms from the head's return to address (click \(String(format: "%.0f", heard.strength ?? 0)) times the level before it, \(String(format: "%.1f", (heard.travel ?? 0) * 1000)) ms of travel)"
                )
            } else {
                FGLog.pipeline.info("🔊 Impact from the strike sound: not used (\(heard.unused ?? "no reason given"))")
            }
        }
        if let clubSwing {
            let frames = "takeaway f\(clubSwing.takeaway.frameIndex), top f\(clubSwing.top.frameIndex), impact f\(clubSwing.impact.frameIndex)"
            let tempo = clubSwing.startUnseenUntil.map { String(format: "none (start not seen: no club head until %.2f s)", $0) }
                ?? String(format: "%.1f:1", clubSwing.tempoRatio)
            FGLog.pipeline.info("🏌️ Swing found: \(frames), tempo \(tempo)")
        }
        // Why there is no swing, for the golfer (the app words it): the reason the finder gave for
        // the fastest moment of the club path it was given
        let swingMiss: SwingFinder.Miss? = clubSwing != nil ? nil : SwingFinder().whyNoSwing(
            in: SwingFinder.samples(
                from: observations,
                minConfidence: adaptiveConfig.clubHeadConfidenceThreshold,
                within: denseWindows.isEmpty ? nil : denseWindows
            ),
            aspect: CGFloat(videoAspectRatio),
            golferHeight: golferHeight,
            hands: handsPath
        )
        if let swingMiss {
            FGLog.pipeline.info("🏌️ Swing found: none (\(swingMiss.rawValue, privacy: .public))")
        }

        let postProcessor = ClubTrailPostProcessor(
            configuration: .standard(
                minConfidence: adaptiveConfig.clubHeadConfidenceThreshold,
                gateEnabled: physicsFilterEnabled,
                aspect: CGFloat(videoAspectRatio),
                golferHeight: golferHeight,
                swing: clubSwing.map { (observations, $0) },
                faceOn: !isDTL,
                strikeHeardAt: strikeSummary?.impact
            ),
            handedness: handedness
        )
        var clubTrailInputs = ClubTrailInputs(
            frameRate: frameRate,
            isDTL: isDTL,
            handedness: handedness,
            minConfidence: adaptiveConfig.clubHeadConfidenceThreshold,
            observations: observations,
            targets: targets,
            denseWindows: denseWindows.isEmpty ? nil : denseWindows,
            locatorSamples: locatorSamples,
            locatorBodyHeight: locatorBodyHeight,
            golferHeight: golferHeight
        )
        clubTrailInputs.motionHeads = motionSummary
        clubTrailInputs.firstLookSeconds = firstLookSeconds
        clubTrailInputs.frameSeconds = frameSeconds
        // Numbers only, so the line is readable in a phone's log (text put into a log line is hidden there)
        let perFrame = 1000 / Double(max(1, frameSeconds.frames))
        FGLog.pipeline.info(
            "⏱ Main pass: first look \(firstLookSeconds ?? 0, format: .fixed(precision: 2)) s; models on \(frameSeconds.frames) frames, \(frameSeconds.models * perFrame, format: .fixed(precision: 1)) ms a frame waiting (pose \(frameSeconds.pose * perFrame, format: .fixed(precision: 1)), club \(frameSeconds.club * perFrame, format: .fixed(precision: 1)), phase \(frameSeconds.phase * perFrame, format: .fixed(precision: 1))); trackers \(frameSeconds.trackers, format: .fixed(precision: 2)) s; motion stage \(motionSummary?.seconds ?? 0, format: .fixed(precision: 2)) s; heat \(ProcessInfo.processInfo.thermalState.rawValue) (0 cool to 3)"
        )
        clubTrailInputs.hands = handsSummary
        if !motionCandidates.isEmpty {
            clubTrailInputs.motionCandidates = motionCandidates.keys.sorted().map { MotionCandidateFrame(frameIndex: $0, candidates: motionCandidates[$0] ?? []) }
        }
        clubTrailInputs.handsPath = handsPath
        clubTrailInputs.strikeSound = strikeSummary
        if !otherProposals.isEmpty {
            clubTrailInputs.proposalFrames = otherProposals.keys.sorted().compactMap { index -> ClubProposalFrame? in
                guard let raw = rawClubObservations[index], let others = otherProposals[index] else { return nil }
                let support = proposalSupport[index]
                var proposals = [ClubProposalFrame.Proposal(position: raw.position, confidence: raw.confidence ?? 0, support: support?.first)]
                for (order, other) in others.enumerated() {
                    guard let head = other.clubHead else { continue }
                    proposals.append(ClubProposalFrame.Proposal(
                        position: head.center, confidence: head.confidence,
                        support: support.flatMap { $0.indices.contains(order + 1) ? $0[order + 1] : nil }
                    ))
                }
                return ClubProposalFrame(
                    frameIndex: index, time: raw.timestamp ?? frameMap[index]?.timestamp ?? 0, proposals: proposals,
                    taken: proposalsTaken[index] ?? 0
                )
            }
            clubTrailInputs.proposals = ClubProposalSummary(
                withSeveral: otherProposals.count, changed: proposalsTaken.count,
                changedAtRest: takenAtRest.count, notTheClubAtRest: restSettled.rejected.count
            )
            FGLog.pipeline.info(
                "🎯 Proposals: more than one club on \(otherProposals.count) frames; another than the most confident is the club on \(proposalsTaken.count)"
            )
        }
        let trail = postProcessor.process(observations, targets: targets, frameRate: frameRate)

        // Write back: real confidence and source; same-frame grip/shaft only; rejected heads removed.
        var trailFrames = Set<Int>()
        // Frames the models were not run on that the path has a head for (seen in the picture's
        // change): they join the result at the end, so the later stages see only analysed frames
        var motionOnlyFrames: [Int: FrameData] = [:]
        for point in trail.points {
            trailFrames.insert(point.frameIndex)
            let size = point.headBox?.size ?? CGSize(width: postProcessor.configuration.inpaintedHeadBoxSize, height: postProcessor.configuration.inpaintedHeadBoxSize)
            let head = ClubComponent(
                type: .clubHead,
                boundingBox: CGRect(
                    x: point.position.x - size.width / 2,
                    y: point.position.y - size.height / 2,
                    width: size.width,
                    height: size.height
                ),
                mask: nil,
                confidence: point.confidence
            )
            guard let original = frameMap[point.frameIndex] else {
                motionOnlyFrames[point.frameIndex] = FrameData(
                    frameIndex: point.frameIndex,
                    timestamp: point.timestamp,
                    presentationTime: CMTime(seconds: point.timestamp, preferredTimescale: 600_000),
                    pixelBuffer: nil,
                    frameRate: frameRate,
                    club: ClubDetection(
                        frameIndex: point.frameIndex, timestamp: point.timestamp, components: [head],
                        shaftAngle: nil, source: point.source, detectedClubType: nil
                    )
                )
                continue
            }
            let others = original.club?.components.filter { $0.type != .clubHead } ?? []
            var updated = original
            updated.club = ClubDetection(
                frameIndex: point.frameIndex,
                timestamp: point.timestamp,
                components: others + [head],
                shaftAngle: original.club?.shaftAngle,
                source: point.source,
                detectedClubType: original.club?.detectedClubType
            )
            frameMap[point.frameIndex] = updated
        }
        for frameIndex in Self.framesLosingTheirHead(
            given: observations.map(\.frameIndex), droppedByMotion: headsDroppedByMotion, inTrail: trailFrames
        ) {
            _ = Self.removeClubHead(fromFrame: frameIndex, in: &frameMap)
        }

        if !trail.rejected.isEmpty {
            let breakdown = trail.rejectionBreakdown.sorted { $0.value > $1.value }
                .map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            FGLog.pipeline.info("🏌️ Gate rejections: \(breakdown)")
        }
        FGLog.pipeline.info(
            "🏌️ Club Trail Coverage: \(trail.points.count)/\(sortedIndices.count) frames (\(String(format: "%.1f", Double(trail.points.count) / Double(max(1, sortedIndices.count)) * 100))%): \(trail.measuredCount) measured + \(trail.inpainted) inpainted"
        )

        timing.recordClubTrail(startTime: clubTrailStart)
        FGLog.pipeline
            .info("Stage 0 [Club Trail] \(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - clubTrailStart))s")

        // Stage 0 validation
        let clubTrailWarnings = PipelineStageValidators.validateClubTrail(
            frameMap: frameMap,
            sortedIndices: sortedIndices
        )
        warnings.append(contentsOf: clubTrailWarnings)
        for w in clubTrailWarnings {
            FGLog.pipeline.warning("⚠️ [\(w.code)] \(w.message)")
        }

        let phaseRefinementStart = CFAbsoluteTimeGetCurrent()
        // COORDINATE SPACE: Phase refinement reads pose keypoints (display-space) for TCN features.
        // 1. Phase Sequence Refinement
        // TCN path: if temporal phase service available, use it for all phase classification
        // CNN path: existing CNN + heuristic correction code (fallback)
        var finalPhases: [SwingPhaseDetection]

        // A swing found from the club gives every frame its phase further down (`phasesFromSwing`),
        // replacing whatever the phase models said, so with one the TCN and the CNN clean-up are not
        // run (18 Nov 2026, stage 8 of Docs/LONG_TERM_PLAN_2026-11-18.md). Until then they ran and
        // were thrown away, and their "unreliable" warnings were reported for swings that had none.
        let phasesFromClub = clubSwing != nil

        if phasesFromClub {
            FGLog.pipeline.info("Phase models not run: the phases come from the swing found from the club")
            finalPhases = []
        } else {
            finalPhases = []
        }

        // CNN fallback path: only runs if TCN not available or TCN failed, and no swing was found
        if !phasesFromClub, finalPhases.isEmpty {
            var currentPhases = sortedIndices.compactMap { frameMap[$0]?.phase }

            // Log phase detection summary
            var phaseCounts = Dictionary(grouping: currentPhases, by: { $0.phase })
                .mapValues { $0.count }
            let cnnSummary = phaseCounts.sorted(by: { $0.key.rawValue < $1.key.rawValue })
                .map { "\($0.key.displayName):\($0.value)" }.joined(separator: " ")
            FGLog.pipeline.debug("Phase Detection (CNN): \(currentPhases.count) — \(cnnSummary)")

            // Check if CNN failed to detect meaningful phases
            // Fallback triggers when:
            // 1. >60% are Background/Address and no meaningful phases detected
            // 2. Any single phase dominates >50% of frames (model stuck on one prediction)
            // 3. Expected phase variety missing (no Top detected in a full swing)
            let backgroundCount = phaseCounts[.background] ?? 0
            let addressCount = phaseCounts[.address] ?? 0
            let topCount = phaseCounts[.top] ?? 0
            let impactCount = phaseCounts[.impact] ?? 0
            let totalCount = currentPhases.count

            let meaninglessPhaseRatio = Float(backgroundCount + addressCount) / Float(max(1, totalCount))

            // Detect single-phase dominance (e.g., model predicts "Impact" for 80% of frames)
            let maxSinglePhaseCount = phaseCounts.values.max() ?? 0
            let singlePhaseDominance = Float(maxSinglePhaseCount) / Float(max(1, totalCount))
            let dominantPhase = phaseCounts.max(by: { $0.value < $1.value })?.key

            // A valid swing should have at least 4 distinct phases with reasonable distribution
            let distinctPhaseCount = phaseCounts.count(where: { $0.key != .background && $0.value >= 2 })

            // A valid full swing needs both top AND impact — just one isn't enough
            let hasBothKeyPhases = topCount > 0 && impactCount > 0

            let cnnLooksUnreliable = (meaninglessPhaseRatio > 0.5 && !hasBothKeyPhases)
                ||
                (singlePhaseDominance > 0.4 && totalCount > 10 &&
                    !hasBothKeyPhases) // One phase > 40% but only if missing key phases
                || (distinctPhaseCount < 4 && totalCount > 20) // Valid swing needs 4+ distinct phases

            // Pose-only path: no phase model produced anything (models absent or every call failed).
            // Without this, a pipeline with no phase models emits no phases at all.
            let noPhaseModelOutput = totalCount == 0

            if (cnnLooksUnreliable && totalCount > 10) || noPhaseModelOutput {
                if noPhaseModelOutput {
                    FGLog.pipeline.warning("⚠️ No phase model output — estimating phases from pose only")
                    warnings.append(PipelineWarning(
                        code: "PHASES_FROM_POSE_ONLY",
                        message: "No phase model output; phases estimated from body pose",
                        stage: "phase_refinement"
                    ))
                } else if singlePhaseDominance > 0.4 {
                    FGLog.pipeline
                        .warning(
                            "⚠️ CNN phase detection unreliable (\(dominantPhase?.displayName ?? "?") dominates \(Int(singlePhaseDominance * 100))% of frames). Using pose-based fallback..."
                        )
                } else {
                    FGLog.pipeline
                        .warning(
                            "⚠️ CNN phase detection poor (\(Int(meaninglessPhaseRatio * 100))% Background/Address, \(distinctPhaseCount) distinct phases). Using pose-based fallback..."
                        )
                }
                warnings.append(PipelineWarning(
                    code: "CNN_OUTPUT_UNRELIABLE",
                    message: "CNN phase output unreliable — using pose-based fallback",
                    stage: "phase_refinement"
                ))

                // Get all poses for pose-based estimation
                let allPoses = sortedIndices.compactMap { frameMap[$0]?.pose }

                if allPoses.count >= 10 {
                    let poseEstimator = PoseBasedPhaseEstimator()
                    let poseEstimates = poseEstimator.estimateSequence(from: allPoses, smoothingWindow: 7)

                    // Convert estimates to SwingPhaseDetection
                    var poseBasedPhases: [SwingPhaseDetection] = []
                    for (pose, estimate) in zip(allPoses, poseEstimates) {
                        let detection = SwingPhaseDetection(
                            frameIndex: pose.frameIndex,
                            timestamp: pose.timestamp,
                            phase: estimate.phase,
                            confidence: estimate.confidence * 0.85, // Slightly reduce confidence
                            boundingBox: nil,
                            allConfidences: [estimate.phase: estimate.confidence]
                        )
                        poseBasedPhases.append(detection)
                    }

                    // Replace CNN phases with pose-based phases
                    currentPhases = poseBasedPhases

                    // Log pose-based phase summary
                    phaseCounts = Dictionary(grouping: currentPhases, by: { $0.phase })
                        .mapValues { $0.count }
                    let poseFallbackSummary = phaseCounts.sorted(by: { $0.key.rawValue < $1.key.rawValue })
                        .map { "\($0.key.displayName):\($0.value)" }.joined(separator: " ")
                    FGLog.pipeline.debug("Phase Detection (Pose-Based Fallback): \(currentPhases.count) — \(poseFallbackSummary)")

                    // Update frameMap with pose-based phases
                    for detection in currentPhases {
                        if let original = frameMap[detection.frameIndex] {
                            var updated = original
                            updated.phase = detection
                            frameMap[detection.frameIndex] = updated
                        }
                    }
                }
            }

            // Start with refined detections
            finalPhases = phaseService?.refineSequence(
                detections: currentPhases,
                options: .default
            ).detections ?? currentPhases

            // Update frameMap with refined phases
            for detection in finalPhases {
                if let original = frameMap[detection.frameIndex] {
                    var updated = original
                    updated.phase = detection
                    frameMap[detection.frameIndex] = updated
                }
            }
        } // end CNN fallback path

        // ============================================================================
        // Swing boundary detection + Club-head trajectory phase correction
        // ============================================================================

        // Extract club head positions for boundary detection.
        let clubPositions: [(frameIndex: Int, position: CGPoint)] = sortedIndices.compactMap { idx in
            guard let club = frameMap[idx]?.club,
                  let head = club.clubHead else { return nil }
            let pos = CGPoint(x: head.boundingBox.midX, y: head.boundingBox.midY)
            // Reject positions at the frame edges: clamped keypoints, not real club heads
            guard pos.x > 0.02, pos.x < 0.98, pos.y > 0.02, pos.y < 0.98 else {
                return nil
            }
            return (idx, pos)
        }

        FGLog.pipeline.info("🏌️ Club-head correction: \(clubPositions.count) frames with club head detections")

        if let clubSwing {
            // The swing found from the club (`SwingFinder`, impact from the strike sound when the
            // clip has it) decides every frame's phase, in swing order. Until 17 Nov 2026 the
            // labels came from `SwingBoundaryDetector` and kept confident model labels, while the
            // timing came from the finder: on the owner's 15 Nov face-on driver the finder had top
            // f768 and impact f838 (right by the frames) and the labels top 870 and impact 940,
            // in the order Address → Finish → Address → … → Impact → Finish → Impact.
            // Every frame in the map gets a phase, including frames the phase models never saw
            // (they kept their Pass 1 label: "Mid Backswing" after the finish on 15 Nov's clip)
            let labelled = Dictionary(finalPhases.map { ($0.frameIndex, $0) }, uniquingKeysWith: { first, _ in first })
            let everyFrame: [SwingPhaseDetection] = frameMap.keys.sorted().compactMap { index in
                if let detection = labelled[index] { return detection }
                guard let frame = frameMap[index] else { return nil }
                return SwingPhaseDetection(frameIndex: index, timestamp: frame.timestamp, phase: .background,
                                           confidence: 0, boundingBox: nil, allConfidences: [:])
            }
            finalPhases = Self.phasesFromSwing(clubSwing, detections: everyFrame, frameRate: frameRate)
            for detection in finalPhases {
                if let original = frameMap[detection.frameIndex] {
                    var updated = original
                    updated.phase = detection
                    frameMap[detection.frameIndex] = updated
                }
            }
            FGLog.pipeline.info(
                "🏌️ Phases from the found swing: takeaway f\(clubSwing.takeaway.frameIndex, privacy: .public), top f\(clubSwing.top.frameIndex, privacy: .public), impact f\(clubSwing.impact.frameIndex, privacy: .public)"
            )
        } else if clubPositions.count >= 20 {
            // No swing found from the club: the older boundary correction of the model labels.
            // Detect swing boundaries directly from club head trajectory.
            // The club head positions ARE the swing — no pose velocity heuristics needed.
            let boundaries = SwingBoundaryDetector.detect(
                positions: clubPositions,
                isDTL: isDTL,
                frameRate: frameRate
            )

            if let boundaries {
                let topFrame = boundaries.topFrame
                let takeawayFrame: Int? = boundaries.takeawayFrame
                let impactFrame: Int? = boundaries.impactFrame
                let addressRegionEnd: Int? = boundaries.takeawayFrame

                FGLog.pipeline.info(
                    "🏌️ Swing boundaries (club trajectory): takeaway=\(boundaries.takeawayFrame), top=\(boundaries.topFrame), impact=\(boundaries.impactFrame), isDTL=\(isDTL)"
                )

                // Phase override: use boundaries to correct CNN/TCN phase labels.
                // DTL: always override (CNN/TCN trained on face-on, wrong for DTL).
                // Face-on: only override low-confidence predictions.
                let geometryOverrideThreshold: Float = isDTL ? 1.01 : 0.70

                // Compute temporal windows for top and impact phases.
                // With frame skip, indices step by >1, so use time-based windows.
                let topWindowSec = 0.05 // ±50ms around top (typically 3-5 frames)
                let impactWindowSec = 0.05 // ±50ms around impact
                let followThroughDurationSec = 0.5 // 500ms of follow-through after impact

                var correctedPhases: [SwingPhaseDetection] = []
                var geometryCorrectionCount = 0
                var geometrySkippedHighConf = 0

                // Pre-compute time references ONCE (avoid O(n²) lookups inside loop)
                let topTimeSec = finalPhases.first(where: { $0.frameIndex == topFrame })?.timestamp ?? Double(topFrame) / Double(frameRate)
                let impactTimeSec: Double? = impactFrame.flatMap { imp in
                    finalPhases.first(where: { $0.frameIndex == imp })?.timestamp ?? Double(imp) / Double(frameRate)
                }
                let addrEndTime = finalPhases.first(where: { $0.frameIndex == (addressRegionEnd ?? 0) })?.timestamp ?? 0

                if isDTL {
                    FGLog.pipeline.info("🏌️ DTL mode: club trajectory overrides all CNN/TCN phases")
                }
                for phaseDetection in finalPhases {
                    let fi = phaseDetection.frameIndex
                    var corrected = phaseDetection
                    let canOverride = phaseDetection.confidence < geometryOverrideThreshold
                    let timeSec = phaseDetection.timestamp

                    // Address region: frames before actual takeaway (significant club movement)
                    // Force address phase for frames before takeaway when model confidence is low.
                    // This handles long pre-shot routines where pose-based fallback incorrectly says "Toe Up"
                    if let addrEnd = addressRegionEnd, fi < addrEnd, canOverride {
                        corrected = SwingPhaseDetection(
                            frameIndex: fi,
                            timestamp: phaseDetection.timestamp,
                            phase: .address,
                            confidence: 0.6,
                            boundingBox: phaseDetection.boundingBox,
                            allConfidences: phaseDetection.allConfidences
                        )
                        geometryCorrectionCount += 1
                    } else if let addrEnd = addressRegionEnd, fi < addrEnd, !canOverride {
                        geometrySkippedHighConf += 1
                    }

                    // Backswing: frames between address end and top window start
                    let isBeforeTopWindow = timeSec < (topTimeSec - topWindowSec)
                    let isAfterAddress = addressRegionEnd.map { fi >= $0 } ?? (topFrame - fi < 50)

                    if isBeforeTopWindow, isAfterAddress, canOverride {
                        // Split backswing into toeUp (early) and midBackswing (late)
                        let backswingMidTime = addrEndTime + (topTimeSec - addrEndTime) * 0.6
                        let newPhase: SwingPhase = timeSec < backswingMidTime ? .toeUp : .midBackswing

                        corrected = SwingPhaseDetection(
                            frameIndex: fi,
                            timestamp: phaseDetection.timestamp,
                            phase: newPhase,
                            confidence: 0.6,
                            boundingBox: phaseDetection.boundingBox,
                            allConfidences: phaseDetection.allConfidences
                        )
                        geometryCorrectionCount += 1
                    } else if isBeforeTopWindow, isAfterAddress, !canOverride {
                        geometrySkippedHighConf += 1
                    }

                    // Top: temporal window around the peak frame (±topWindowSec)
                    let isInTopWindow = abs(timeSec - topTimeSec) <= topWindowSec
                    if isInTopWindow, canOverride {
                        corrected = SwingPhaseDetection(
                            frameIndex: fi,
                            timestamp: phaseDetection.timestamp,
                            phase: .top,
                            confidence: 0.7,
                            boundingBox: phaseDetection.boundingBox,
                            allConfidences: phaseDetection.allConfidences
                        )
                        geometryCorrectionCount += 1
                    }

                    // Downswing: frames between top window end and impact window start
                    if let impTimeSec = impactTimeSec {
                        let isAfterTopWindow = timeSec > (topTimeSec + topWindowSec)
                        let isBeforeImpactWindow = timeSec < (impTimeSec - impactWindowSec)
                        if isAfterTopWindow, isBeforeImpactWindow, canOverride {
                            corrected = SwingPhaseDetection(
                                frameIndex: fi,
                                timestamp: phaseDetection.timestamp,
                                phase: .midDownswing,
                                confidence: 0.6,
                                boundingBox: phaseDetection.boundingBox,
                                allConfidences: phaseDetection.allConfidences
                            )
                            geometryCorrectionCount += 1
                        } else if isAfterTopWindow, isBeforeImpactWindow, !canOverride {
                            geometrySkippedHighConf += 1
                        }
                    } else {
                        // No impact frame — use time-based heuristic from top
                        let timeAfterTop = timeSec - topTimeSec
                        if timeAfterTop > topWindowSec, timeAfterTop < 0.5, canOverride {
                            corrected = SwingPhaseDetection(
                                frameIndex: fi,
                                timestamp: phaseDetection.timestamp,
                                phase: .midDownswing,
                                confidence: 0.6,
                                boundingBox: phaseDetection.boundingBox,
                                allConfidences: phaseDetection.allConfidences
                            )
                            geometryCorrectionCount += 1
                        }
                    }

                    // Impact: temporal window around impact frame (±impactWindowSec)
                    if let impTimeSec = impactTimeSec {
                        let isInImpactWindow = abs(timeSec - impTimeSec) <= impactWindowSec
                        if isInImpactWindow, canOverride {
                            corrected = SwingPhaseDetection(
                                frameIndex: fi,
                                timestamp: phaseDetection.timestamp,
                                phase: .impact,
                                confidence: 0.7,
                                boundingBox: phaseDetection.boundingBox,
                                allConfidences: phaseDetection.allConfidences
                            )
                            geometryCorrectionCount += 1
                        }
                    }

                    // Post-impact: followThrough and finish
                    // CNN/TCN trained on face-on give confidently wrong phases after impact for DTL.
                    // Use time-based heuristic from impact.
                    if let impTimeSec = impactTimeSec, timeSec > (impTimeSec + impactWindowSec), canOverride,
                       isDTL {
                        let timeAfterImpact = timeSec - impTimeSec
                        let postImpactPhase: SwingPhase = timeAfterImpact <= followThroughDurationSec
                            ? .followThrough
                            : .finish
                        corrected = SwingPhaseDetection(
                            frameIndex: fi,
                            timestamp: phaseDetection.timestamp,
                            phase: postImpactPhase,
                            confidence: 0.5,
                            boundingBox: phaseDetection.boundingBox,
                            allConfidences: phaseDetection.allConfidences
                        )
                        geometryCorrectionCount += 1
                    }

                    correctedPhases.append(corrected)
                }

                finalPhases = correctedPhases

                // Update frameMap with club-corrected phases
                for detection in finalPhases {
                    if let original = frameMap[detection.frameIndex] {
                        var updated = original
                        updated.phase = detection
                        frameMap[detection.frameIndex] = updated
                    }
                }

                FGLog.pipeline
                    .info(
                        "🏌️ Club trajectory correction applied: takeaway=\(takeawayFrame.map { String($0) } ?? "?"), top=\(topFrame), impact=\(impactFrame.map { String($0) } ?? "?")\(true /* SwingBoundaryDetector uses euclidean distance */ ? "(Y-based)" : ""), corrected=\(geometryCorrectionCount), skipped(high-conf)=\(geometrySkippedHighConf)"
                    )
            } else {
                FGLog.pipeline.warning("⚠️ SwingBoundaryDetector: no swing detected (insufficient displacement from address)")
            }
        } else {
            FGLog.pipeline
                .warning(
                    "⚠️ Club-head correction skipped: only \(clubPositions.count) frames with club heads (need 20+)"
                )
        }

        // Log final phase distribution
        let refinedPhaseCounts = Dictionary(grouping: finalPhases, by: { $0.phase })
            .mapValues { $0.count }
        FGLog.pipeline.info("📍 Phase Detection Summary (Final Refined): \(finalPhases.count) total")
        for (phase, count) in refinedPhaseCounts.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            FGLog.pipeline.info("   - \(phase.displayName): \(count) frames")
        }
        timing.recordPhaseRefinement(startTime: phaseRefinementStart)
        FGLog.pipeline
            .info(
                "Stage 1 [Phase Refinement] \(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - phaseRefinementStart))s"
            )

        // Stage 1 validation
        let phaseWarnings = PipelineStageValidators.validatePhaseRefinement(
            finalPhases: finalPhases
        )
        warnings.append(contentsOf: phaseWarnings)
        for w in phaseWarnings {
            FGLog.pipeline.warning("⚠️ [\(w.code)] \(w.message)")
        }

        // Re-fetch sorted poses now that map is updated (though poses didn't change, we want to be clean)
        let sorted2DPoses = sortedIndices.compactMap { frameMap[$0]?.pose }

        let isRightHanded = handedness == .rightHanded

        // Report progress: 83% (Phase refinement complete)
        onProgress?(0.83)

        // Check cancellation before expensive 3D lifting
        try Task.checkCancellation()

        // --- Stages 2+3: Camera View + Biomechanics 3D (PipelineStageBiomechanics) ---
        let stageContext = PipelineStageContext(
            sortedIndices: sortedIndices,
            frameRate: frameRate,
            videoAspectRatio: videoAspectRatio,
            displayOrientation: displayOrientation,
            clubType: clubType,
            isRightHanded: isRightHanded,
            detectionConfig: adaptiveConfig,
            personHeight: personHeight,
            clubSwing: clubSwing,
            knownCameraView: fixedView
        )

        let (bioResult, bioError) = try await PipelineStageBiomechanics.run(
            frameMap: &frameMap,
            context: stageContext,
            sorted2DPoses: sorted2DPoses,
            finalPhases: finalPhases,
            pose3DService: pose3DService,
            biomechanicsService: biomechanicsService,
            timing: &timing,
            bodyIn3D: bodyIn3D,
            skip3DLifting: thermalLevel != .none,
            onProgress: onProgress
        )

        // Only set bio error if no earlier, more specific error (e.g. NO_FRAMES, NO_DETECTIONS)
        if resultError == nil {
            resultError = bioError
        }

        // Stages 2+3 validation
        let bioWarnings = PipelineStageValidators.validateBiomechanics(
            bioResult: bioResult,
            frameMap: frameMap,
            sortedIndices: sortedIndices
        )
        warnings.append(contentsOf: bioWarnings)
        for w in bioWarnings {
            FGLog.pipeline.warning("⚠️ [\(w.code)] \(w.message)")
        }

        // Body metrics outside the plausible ranges are not shown (`SwingMetrics.supportsBodyReport`);
        // say which, so the logs and the diagnostics explain the gap
        if let implausible = bioResult.metrics?.implausibleBodyMetrics(), !implausible.isEmpty {
            let list = implausible.map { "\($0.name)=\(String(format: "%.1f", $0.value))" }.joined(separator: ", ")
            let warning = PipelineWarning(
                code: "BIO_IMPLAUSIBLE",
                message: "Body metrics not shown (implausible: \(list))",
                stage: "biomechanics_validation"
            )
            warnings.append(warning)
            FGLog.pipeline.warning("⚠️ [\(warning.code, privacy: .public)] \(warning.message, privacy: .public)")
        }

        // Report progress: 87% (3D poses + biomechanics complete)
        onProgress?(0.87)

        // --- Stages 4-7: Post-Impact (PipelineStagePostImpact) ---
        let postResult = try await PipelineStagePostImpact.run(
            frameMap: &frameMap,
            context: stageContext,
            bioResult: bioResult,
            finalPhases: finalPhases,
            bioMetrics: bioResult.metrics,
            ballFlightService: ballFlightService,
            outcomeService: outcomeService,
            source: source,
            retainedPostImpactFrames: &retainedPostImpactFrames,
            timing: &timing
        )

        // The swing's timing comes from the club when a swing was found there, whatever the body
        // measurements made of the pose labels. With no body measurements at all the timing still
        // goes out, in the minimal form (`has3DMetrics` false), so tempo is never blank for a
        // swing that was found.
        var metrics = postResult.metrics
        if let clubSwing {
            let base = metrics ?? SwingMetrics(
                phases: SwingPhases(
                    address: clubSwing.takeaway.frameIndex,
                    top: clubSwing.top.frameIndex,
                    impact: clubSwing.impact.frameIndex
                ),
                totalDuration: 0
            )
            metrics = base.withSwingTiming(from: clubSwing)
        } else {
            // No swing: no timing. What the phase labels gave was wrong on three of five clips
            metrics = metrics?.withoutSwingTiming()
        }
        let ballFlight = postResult.ballFlight
        warnings.append(contentsOf: postResult.warnings)

        // Report progress: 90-96%
        onProgress?(0.96)

        // Final Step: Clear pixel buffers to minimize memory/storage footprint
        var finalFrames = frameMap.mapValues { data in
            var updated = data
            updated.pixelBuffer = nil
            return updated
        }
        // The path's heads on frames the models were not run on, each with the phase of the
        // analysed frame nearest it
        if !motionOnlyFrames.isEmpty {
            let analysed = finalFrames.keys.sorted()
            for (index, frame) in motionOnlyFrames where finalFrames[index] == nil {
                var added = frame
                let after = analysed.firstIndex { $0 > index } ?? analysed.count
                let nearest = [after - 1, after].filter { analysed.indices.contains($0) }.map { analysed[$0] }.min { abs($0 - index) < abs($1 - index) }
                if let nearest, let phase = finalFrames[nearest]?.phase {
                    added.phase = SwingPhaseDetection(
                        frameIndex: index, timestamp: frame.timestamp, phase: phase.phase, confidence: phase.confidence,
                        boundingBox: nil, allConfidences: phase.allConfidences
                    )
                }
                finalFrames[index] = added
            }
        }

        // Report final completion: 100%
        onProgress?(1.0)

        FGLog.pipelineSignpost.endInterval("Pass2-Refinement", pass2State)
        FGLog.pipelineSignpost.endInterval("FullPipeline", pipelineState)

        let pipelineMetrics = timing.build(
            frameCount: frameCount,
            framesWithPose: framesWithPose,
            framesWithClub: framesWithClub,
            framesWithPhase: framesWithPhase
        )
        FGLog.pipeline.info(
            "📊 Pipeline Complete: total=\(String(format: "%.2f", pipelineMetrics.totalDurationSeconds))s, pass1=\(String(format: "%.2f", pipelineMetrics.pass1DurationSeconds))s (\(pipelineMetrics.frameCount) frames, p50=\(String(format: "%.1f", pipelineMetrics.p50FrameInferenceMs))ms, p95=\(String(format: "%.1f", pipelineMetrics.p95FrameInferenceMs))ms), pass2=\(String(format: "%.2f", pipelineMetrics.pass2DurationSeconds))s, retainedFrames=\(pipelineMetrics.usedRetainedFrames)"
        )
        FGLog.pipeline.info("Pass 2 stage breakdown:\n\(pipelineMetrics.pass2StageBreakdown)")
        if pipelineMetrics.poseFailureCount > 0 || pipelineMetrics.clubFailureCount > 0 || pipelineMetrics
            .phaseFailureCount > 0 {
            FGLog.pipeline.warning(
                "Pass 1 frame errors: pose=\(pipelineMetrics.poseFailureCount), club=\(pipelineMetrics.clubFailureCount), phase=\(pipelineMetrics.phaseFailureCount)"
            )
        }

        if let diag = pipelineMetrics.clubTrackingDiagnostics {
            FGLog.pipeline.info(
                "🎯 Club Tracking: YOLO=\(diag.yoloDetections) Vision=\(diag.visionTrackerDetections) Flow=\(diag.opticalFlowDetections) Missed=\(diag.missedFrames) | YOLO rate=\(String(format: "%.1f", diag.yoloRate))% Coverage=\(String(format: "%.1f", diag.totalCoverage))% | Max YOLO gap=\(diag.maxConsecutiveYoloMisses) Avg gap=\(String(format: "%.1f", diag.averageGapLength))"
            )
            for phase in SwingPhase.allCases {
                if let stats = diag.perPhaseYoloRate[phase.rawValue], stats.total > 0 {
                    FGLog.pipeline.info(
                        "  \(phase.displayName): YOLO \(String(format: "%.0f", stats.yoloRate))% (\(stats.yoloHits)/\(stats.total))"
                    )
                }
            }
        }

        var result = SwingAnalysisResult(
            frames: finalFrames,
            metrics: metrics,
            ballFlight: ballFlight,
            shotOutcome: postResult.shotOutcome,
            completionFrame: swingCompletionFrame,
            error: resultError,
            cameraView: bioResult.cameraView,
            validationResult: postResult.validationResult,
            pipelineMetrics: pipelineMetrics,
            warnings: warnings,
            rawClubObservations: rawClubObservations
        )
        result.clubTrailInputs = clubTrailInputs
        result.clubSwing = clubSwing
        result.swingMiss = swingMiss
        return result
    }

    // MARK: - Pixel Buffer Utilities

    /// Creates an independent copy of a CVPixelBuffer.
    ///
    /// Pool-managed pixel buffers (from CMSampleBuffer / AVAssetReader) may be
    /// recycled once the sample buffer is released. This method allocates a new
    /// buffer and copies the pixel data, ensuring the retained buffer survives
    /// beyond the original sample buffer's lifetime.
    ///
    /// - Parameter source: The pixel buffer to copy.
    /// - Returns: A new CVPixelBuffer with the same format and pixel data, or nil on failure.
    static func copyPixelBuffer(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        let pixelFormat = CVPixelBufferGetPixelFormatType(source)

        // IOSurface backing enables zero-copy sharing with GPU/ANE.
        // When ball flight models process these retained buffers, the hardware
        // can access the pixels directly without a CPU-mediated copy.
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ]

        var destBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            pixelFormat,
            attrs as CFDictionary,
            &destBuffer
        )

        guard status == kCVReturnSuccess, let dest = destBuffer else {
            return nil
        }

        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(dest, [])
        defer {
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
            CVPixelBufferUnlockBaseAddress(dest, [])
        }

        // Copy each plane (handles both planar YCbCr and interleaved BGRA)
        let planeCount = CVPixelBufferGetPlaneCount(source)
        if planeCount > 0 {
            for plane in 0 ..< planeCount {
                guard let srcAddr = CVPixelBufferGetBaseAddressOfPlane(source, plane),
                      let dstAddr = CVPixelBufferGetBaseAddressOfPlane(dest, plane) else {
                    return nil
                }
                let srcStride = CVPixelBufferGetBytesPerRowOfPlane(source, plane)
                let dstStride = CVPixelBufferGetBytesPerRowOfPlane(dest, plane)
                let planeHeight = CVPixelBufferGetHeightOfPlane(source, plane)
                let copyBytes = min(srcStride, dstStride)
                for row in 0 ..< planeHeight {
                    memcpy(
                        dstAddr.advanced(by: row * dstStride),
                        srcAddr.advanced(by: row * srcStride),
                        copyBytes
                    )
                }
            }
        } else {
            // Non-planar format (e.g. BGRA)
            guard let srcAddr = CVPixelBufferGetBaseAddress(source),
                  let dstAddr = CVPixelBufferGetBaseAddress(dest) else {
                return nil
            }
            let srcStride = CVPixelBufferGetBytesPerRow(source)
            let dstStride = CVPixelBufferGetBytesPerRow(dest)
            let copyBytes = min(srcStride, dstStride)
            for row in 0 ..< height {
                memcpy(
                    dstAddr.advanced(by: row * dstStride),
                    srcAddr.advanced(by: row * srcStride),
                    copyBytes
                )
            }
        }

        return dest
    }

    // MARK: - Pose-Based Swing Boundary Detection (REMOVED)
    // Replaced by SwingBoundaryDetector which uses club head positions directly.
    // The pose-based approach failed for DTL (2D wrist velocity is compressed in depth axis)
    // and actively produced wrong results (e.g., picking finish settling at frame 516-528
    // instead of the actual swing at frames 155-220).

    // MARK: - Refinement Helpers

    // detectSwingFromPose body removed (was 230 lines of pose velocity heuristics).
    // Replaced by SwingBoundaryDetector.detect() — 100 lines, club positions only.

    // MARK: - Refinement Helpers

    // Impact refinement, swing plane deviation, and club head Y helpers
    // have been moved to PipelineStagePostImpact.

    /// Strips the club head component from a frame's club detection, keeping grip/shaft.
    /// Returns `true` if a club head was present and removed.
    @discardableResult
    /// Phases for every processed frame from the found swing, in swing order:
    /// address → toe up → mid backswing → top → mid downswing → impact → follow through → finish.
    ///
    /// Top and impact are ±`window` around their frames (shrunk to meet halfway when the downswing
    /// is shorter than two windows). The backswing splits into toe up and mid backswing at 60% of
    /// takeaway → top (labelled swings: 49–62%). The finish starts 0.6 s after impact (labelled
    /// swings: 0.54–0.70 s).
    ///
    /// Key frames: the processed frame nearest the takeaway (for address), top, impact and finish
    /// gets confidence 1.0, the rest 0.8. Whatever needs "the" top or impact frame (biomechanics,
    /// shot outcome, the app) takes the most confident frame of that phase, so it lands on the
    /// swing's own moment rather than a window edge.
    static func phasesFromSwing(
        _ swing: SwingFinder.Swing,
        detections: [SwingPhaseDetection],
        frameRate: Double
    ) -> [SwingPhaseDetection] {
        let window = 0.05 * frameRate
        let takeaway = Double(swing.takeaway.frameIndex)
        let top = Double(swing.top.frameIndex)
        let impact = Double(swing.impact.frameIndex)
        let finish = impact + 0.6 * frameRate
        let midDownswing = (top + impact) / 2
        let topStart = top - window
        let topEnd = min(top + window, midDownswing)
        let impactStart = max(impact - window, midDownswing)
        let impactEnd = impact + window
        let toeUpEnd = takeaway + 0.6 * (topStart - takeaway)

        let assigned: [(detection: SwingPhaseDetection, phase: SwingPhase)] = detections.map { detection in
            let frame = Double(detection.frameIndex)
            let phase: SwingPhase = switch frame {
            case ...takeaway: .address
            case ..<toeUpEnd: .toeUp
            case ..<topStart: .midBackswing
            case ...topEnd: .top
            case ..<impactStart: .midDownswing
            case ...impactEnd: .impact
            case ..<finish: .followThrough
            default: .finish
            }
            return (detection, phase)
        }

        let keyFrames: [SwingPhase: Double] = [.address: takeaway, .top: top, .impact: impact, .finish: finish]
        var keyFrameIndices = Set<Int>()
        for (phase, moment) in keyFrames {
            if let nearest = assigned.filter({ $0.phase == phase })
                .min(by: { abs(Double($0.detection.frameIndex) - moment) < abs(Double($1.detection.frameIndex) - moment) }) {
                keyFrameIndices.insert(nearest.detection.frameIndex)
            }
        }

        return assigned.map { detection, phase in
            SwingPhaseDetection(
                frameIndex: detection.frameIndex,
                timestamp: detection.timestamp,
                phase: phase,
                confidence: keyFrameIndices.contains(detection.frameIndex) ? 1.0 : 0.8,
                boundingBox: detection.boundingBox,
                allConfidences: detection.allConfidences
            )
        }
    }

    /// The key frame of a phase: the most confident frame labelled with it, earliest on a tie
    static func keyFrame(of phase: SwingPhase, in frameMap: [Int: FrameData]) -> FrameData? {
        frameMap.values
            .filter { $0.phase?.phase == phase }
            .max { a, b in
                let ca = a.phase?.confidence ?? 0
                let cb = b.phase?.confidence ?? 0
                return ca == cb ? a.frameIndex > b.frameIndex : ca < cb
            }
    }

    /// The frames whose club head leaves the result once the path is made: every head the path
    /// stage was given and did not keep, and every detector head the motion stage dropped before
    /// it, unless the path has a point for the frame.
    ///
    /// Until 22 Nov 2026 the second kind stayed in the result as the detector's own (they are not
    /// among the heads the path stage is given), and the drawn path ran out to them: on the range
    /// clips of 17 Nov a lamp behind the golfer, for 13 frames at the top of a driver swing from
    /// behind, after the motion stage had rightly dropped it (Docs/AUDIT_2026-11-22.md).
    static func framesLosingTheirHead(given: [Int], droppedByMotion: Set<Int>, inTrail: Set<Int>) -> Set<Int> {
        Set(given).union(droppedByMotion).subtracting(inTrail)
    }

    /// Puts what the motion stage decided about the detector's proposals into the frames.
    ///
    /// A frame where another proposal than the most confident is the club gets that proposal:
    /// its head, and its grip and shaft with it. A frame whose head is not the club loses the
    /// whole detection: a proposal on a lamp is not the club's grip or shaft either (until
    /// 22 Nov 2026 those stayed on the frame beside whatever head the path gave it).
    ///
    /// - Parameters:
    ///   - taken: For each such frame, which of its other proposals (0 for its second)
    ///   - others: Each frame's other proposals, the most confident first
    /// - Returns: The frames that got another proposal, and which: 1 for its second
    static func settleProposals(
        taken: [Int: Int], rejected: Set<Int>, others: [Int: [ClubDetection]], in frameMap: inout [Int: FrameData]
    ) -> [Int: Int] {
        var settled: [Int: Int] = [:]
        for (index, which) in taken {
            guard let proposals = others[index], proposals.indices.contains(which), frameMap[index] != nil else { continue }
            frameMap[index]?.club = proposals[which]
            settled[index] = which + 1
        }
        for index in rejected where settled[index] == nil {
            frameMap[index]?.club = nil
        }
        return settled
    }

    private static func removeClubHead(fromFrame frameIndex: Int, in frameMap: inout [Int: FrameData]) -> Bool {
        guard let original = frameMap[frameIndex], let club = original.club else { return false }
        let filteredComponents = club.components.filter { $0.type != .clubHead }
        let filteredClub: ClubDetection? = filteredComponents.isEmpty ? nil : ClubDetection(
            frameIndex: club.frameIndex,
            timestamp: club.timestamp,
            components: filteredComponents
        )
        var updated = original
        updated.club = filteredClub
        frameMap[frameIndex] = updated
        return true
    }
}

// MARK: - The body, for the motion stage

extension SwingAnalysisPipeline {
    /// The trunk, thighs and head of a pose as thick lines (`MotionHeadStage.Limb`): the parts of
    /// the golfer a club head is never seen in front of, so anything head-like on them is the body
    static func limbs(of pose: FrameKeypoints?, golferHeight: CGFloat, aspect: CGFloat) -> [MotionHeadStage.Limb] {
        guard let pose else { return [] }
        func point(_ joint: Keypoint2D?) -> CGPoint? {
            joint.flatMap { $0.confidence >= 0.3 ? CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) : nil }
        }
        func middle(_ a: CGPoint?, _ b: CGPoint?) -> CGPoint? {
            switch (a, b) {
            case let (a?, b?): CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            case let (a?, nil): a
            case let (nil, b?): b
            case (nil, nil): nil
            }
        }
        func apart(_ a: CGPoint?, _ b: CGPoint?) -> CGFloat {
            guard let a, let b else { return 0 }
            return hypot((a.x - b.x) * aspect, a.y - b.y)
        }
        let leftShoulder = point(pose.leftShoulder), rightShoulder = point(pose.rightShoulder)
        let leftHip = point(pose.leftHip), rightHip = point(pose.rightHip)
        var limbs: [MotionHeadStage.Limb] = []
        // The trunk: as wide as the shoulders or hips look, and never thinner than a body seen side on
        if let shoulders = middle(leftShoulder, rightShoulder), let hips = middle(leftHip, rightHip) {
            let half = max(0.09 * golferHeight, 0.55 * max(apart(leftShoulder, rightShoulder), apart(leftHip, rightHip)))
            limbs.append(.init(from: shoulders, to: hips, radius: half))
        }
        for (hip, knee) in [(leftHip, point(pose.keypoint(at: .leftKnee))), (rightHip, point(pose.keypoint(at: .rightKnee)))] {
            if let hip, let knee { limbs.append(.init(from: hip, to: knee, radius: 0.06 * golferHeight)) }
        }
        if let nose = point(pose.keypoint(at: .nose)) { limbs.append(.init(from: nose, to: nose, radius: 0.07 * golferHeight)) }
        return limbs
    }
}

// MARK: - Locating the swings

extension SwingAnalysisPipeline {
    /// A quick first look through the clip: the club detector, on the whole picture, on every
    /// (`skipInterval` + 1)th frame, and the body pose on every eighth of those for the golfer's
    /// height in the picture, which is what the head's travel is measured against. Returns the
    /// stretches `SwingLocator` wants analysed on every frame, empty when it saw no full swing.
    ///
    /// This reads the video once more than the main pass does. Decoding is cheap next to the pose,
    /// phase and tracking work the main pass does per frame, and knowing the windows before that
    /// pass starts keeps it a single run in frame order.
    fileprivate func locateSwings(
        source: any FrameSource,
        skipInterval: Int,
        minConfidence: Float,
        frameRate: Double,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation,
        aspect: CGFloat,
        totalFrames: Int?,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (windows: [ClosedRange<TimeInterval>], samples: [SwingLocator.Sample], bodyHeight: CGFloat?) {
        let start = CFAbsoluteTimeGetCurrent()
        var samples: [SwingLocator.Sample] = []
        var bodyHeights: [CGFloat] = []
        var index = 0
        var looked = 0
        for try await frame in try await source.frames() {
            try Task.checkCancellation()
            defer { index += 1 }
            guard index % (skipInterval + 1) == 0 else {
                // Give up the thread between skipped frames so each one's picture is let go before
                // the next is decoded. Without this the iPhone ended the app for memory three
                // seconds into this loop (15 Nov 2026); with it the headroom stays flat.
                await Task.yield()
                continue
            }
            looked += 1
            // The first tenth of the progress bar belongs to this look
            if let totalFrames, totalFrames > 0, looked % 10 == 0 {
                onProgress?(min(0.1, 0.1 * Double(index) / Double(totalFrames)))
            }
            let club = try? await clubService.detectClub(
                in: frame.pixelBuffer,
                frameIndex: frame.id,
                timestamp: frame.seconds,
                displayOrientation: displayOrientation,
                wristPosition: nil
            )
            if let head = club?.clubHead, head.confidence >= minConfidence {
                samples.append(SwingLocator.Sample(time: frame.seconds, position: head.center))
            }
            // The golfer's size, about four times a second: enough for a steady median, and a
            // small fraction of what the club detector costs on this look
            if looked % 8 == 1 {
                let pose = try? await poseService.inferKeypoints(
                    frame: FrameData(
                        frameIndex: frame.id,
                        timestamp: frame.seconds,
                        presentationTime: frame.timestamp,
                        pixelBuffer: frame.pixelBuffer,
                        frameRate: frameRate
                    ),
                    options: PoseEstimationOptions.default,
                    imageOrientation: imageOrientation,
                    displayOrientation: displayOrientation
                )
                if let pose, let height = SwingLocator.golferHeight(of: pose) {
                    bodyHeights.append(height)
                }
            }
        }
        let bodyHeight = SwingLocator.bodyHeight(from: bodyHeights)
        let windows = SwingLocator().windows(in: samples, aspect: aspect, bodyHeight: bodyHeight)
        let described = windows
            .map { String(format: "%.2f–%.2f s", $0.lowerBound, $0.upperBound) }
            .joined(separator: ", ")
        FGLog.pipeline.info(
            "🔎 Swing locator: \(looked) frames looked at, \(samples.count) with a club head, golfer \(bodyHeight.map { String(format: "%.2f", Double($0)) } ?? "not seen", privacy: .public) of the height, \(String(format: "%.1f", CFAbsoluteTimeGetCurrent() - start)) s; every frame in \(windows.isEmpty ? "nothing (no full swing seen)" : described, privacy: .public)"
        )
        return (windows, samples, bodyHeight)
    }
}

