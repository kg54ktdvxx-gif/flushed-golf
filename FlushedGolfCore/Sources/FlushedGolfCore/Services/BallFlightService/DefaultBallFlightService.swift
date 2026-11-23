// MARK: - DefaultBallFlightService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Production implementation of BallFlightService combining:
// - Apple Vision VNDetectTrajectoriesRequest for trajectory detection
// - YOLO ball detection as fallback
// - Kalman filtering for smooth tracking
// - Physics-based trajectory estimation

import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import Vision

// MARK: - DefaultBallFlightService

/// Production implementation of ball flight detection and trajectory estimation.
///
/// # Architecture
/// This service combines multiple detection strategies:
/// 1. **Vision Trajectory** - Apple's VNDetectTrajectoriesRequest (primary)
/// 2. **YOLO Detection** - Fallback using GolfBallDetection model
/// 3. **Kalman Smoothing** - Fills gaps and reduces noise
///
/// # iOS 26 / Swift 6.2 Compliance
/// - Service is Sendable for safe cross-actor usage
/// - Uses actor-based state management
/// - Follows project patterns from Docs/RELEASE.md
@available(iOS 18, macOS 14, *)
public final class DefaultBallFlightService: BallFlightService, Sendable {
    // MARK: - Properties

    /// Vision trajectory service for parabolic detection
    private let visionService: VisionTrajectoryService

    /// YOLO ball detection service for fallback
    private let ballDetectionService: YOLOBallDetectionService

    /// Configuration options
    public let options: BallFlightServiceOptions

    // MARK: - Configuration

    /// Configuration options for ball flight service
    public struct BallFlightServiceOptions: Sendable {
        /// Whether to use Vision trajectory detection (recommended)
        public let useVisionTrajectory: Bool

        /// Whether to use Kalman smoothing
        public let useKalmanSmoothing: Bool

        /// Minimum confidence for trajectory detection
        public let minimumConfidence: Float

        /// Frame rate of the video (for Kalman filter)
        public let frameRate: Float

        /// Number of frames to analyze after impact
        public let postImpactFrameCount: Int

        public init(
            useVisionTrajectory: Bool = true,
            useKalmanSmoothing: Bool = true,
            minimumConfidence: Float = 0.5,
            frameRate: Float = 240,
            postImpactFrameCount: Int = 60
        ) {
            self.useVisionTrajectory = useVisionTrajectory
            self.useKalmanSmoothing = useKalmanSmoothing
            self.minimumConfidence = minimumConfidence
            self.frameRate = frameRate
            self.postImpactFrameCount = postImpactFrameCount
        }

        public static let `default` = Self()
    }

    // MARK: - Initialization

    /// Create a new ball flight service.
    ///
    /// - Parameter options: Configuration options
    /// Only when a ball detection model ships. None has since the models were lost (Oct 2026),
    /// and every face-on swing used to run the stage, copy frames for it, and fail
    public var canTrackBall: Bool {
        YOLOBallDetectionService.isModelBundled
    }

    public init(options: BallFlightServiceOptions = .default) {
        self.options = options
        self.visionService = VisionTrajectoryService()
        self.ballDetectionService = YOLOBallDetectionService(confidenceThreshold: 0.3)
    }

    // MARK: - Public Methods

    /// Analyze ball flight from post-impact video frames.
    ///
    /// This is the main entry point for ball flight analysis. It:
    /// 1. Attempts Vision trajectory detection first
    /// 2. Falls back to YOLO detection + Kalman smoothing
    /// 3. Returns comprehensive flight analysis result
    ///
    /// - Parameters:
    ///   - frames: Post-impact video frames (CVPixelBuffer, frameIndex, timestamp)
    ///   - impactFrameIndex: Index of the impact frame
    ///   - clubType: Club used (affects trajectory estimation)
    /// - Returns: Ball flight analysis result
    public func analyzeFlightFromImpact(
        frames: [(CVPixelBuffer, Int, TimeInterval)],
        impactFrameIndex: Int,
        clubType: ClubType = .unknown,
        displayOrientation: VideoOrientation = .portrait
    ) async throws -> BallFlightAnalysisResult {
        // Try Vision trajectory detection first (most accurate for parabolic paths)
        if options.useVisionTrajectory {
            do {
                let visionResult = try await detectWithVision(
                    frames: frames,
                    orientation: displayOrientation.toCGImagePropertyOrientation
                )
                if visionResult.isValid {
                    return BallFlightAnalysisResult(
                        trajectoryPoints: visionResult.detectedPoints,
                        smoothedPoints: visionResult.projectedPoints,
                        equation: visionResult.equation,
                        confidence: visionResult.confidence,
                        detectionMethod: .visionTrajectory,
                        estimatedLaunchAngle: visionResult.estimatedLaunchAngle,
                        estimatedApex: visionResult.estimatedApex,
                        frameIndices: visionResult.frameIndices
                    )
                }
            } catch {
                FGLog.flight
                    .info("Vision trajectory detection failed: \(error.localizedDescription). Falling back to YOLO.")
            }
        }

        // Fallback to YOLO detection + Kalman smoothing
        return try await detectWithYOLOAndKalman(frames: frames, displayOrientation: displayOrientation)
    }

    /// Detect ball positions in frames using YOLO model.
    ///
    /// - Parameter frames: Video frames to analyze
    /// - Returns: Array of ball detections
    public func detectBallPositions(
        in frames: [(CVPixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation = .portrait
    ) async throws -> [BallDetection] {
        try await ballDetectionService.detectBalls(
            in: frames.map { (SendablePixelBuffer($0.0), $0.1, $0.2) },
            displayOrientation: displayOrientation
        )
    }

    // MARK: - Private Methods

    /// Detect trajectory using Vision framework
    private func detectWithVision(
        frames: [(CVPixelBuffer, Int, TimeInterval)],
        orientation: CGImagePropertyOrientation = .up
    ) async throws -> TrajectoryResult {
        let trajectoryOptions = TrajectoryDetectionOptions(
            trajectoryLength: 10,
            frameAnalysisSpacing: .zero,
            minimumObjectSize: 0.005,
            maximumObjectSize: 0.08,
            regionOfInterest: CGRect(x: 0, y: 0.3, width: 1.0, height: 0.7) // Upper 70% of frame
        )

        return try await visionService.detectTrajectory(
            from: frames,
            options: trajectoryOptions,
            orientation: orientation
        )
    }

    /// Detect using YOLO + Kalman smoothing
    private func detectWithYOLOAndKalman(
        frames: [(CVPixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation = .portrait
    ) async throws -> BallFlightAnalysisResult {
        // Get YOLO detections
        let detections = try await ballDetectionService.detectBalls(
            in: frames.map { (SendablePixelBuffer($0.0), $0.1, $0.2) },
            displayOrientation: displayOrientation
        )

        guard !detections.isEmpty else {
            throw BallFlightAnalysisError.noBallDetected
        }

        // Convert detections to format for Kalman filter
        let kalmanInput: [(CGPoint, Int, TimeInterval, Float)] = detections.map { detection in
            (detection.center, detection.frameIndex, detection.timestamp, detection.confidence)
        }

        // Apply Kalman smoothing
        let smoothedPositions: [KalmanBallTracker.SmoothedBallPosition] = if options.useKalmanSmoothing {
            KalmanBallTracker.processDetections(
                kalmanInput,
                totalFrames: frames.count,
                frameRate: options.frameRate
            )
        } else {
            // No smoothing - use raw detections
            kalmanInput.map { input in
                KalmanBallTracker.SmoothedBallPosition(
                    frameIndex: input.1,
                    timestamp: input.2,
                    position: input.0,
                    velocity: CGPoint.zero,
                    positionUncertainty: 1.0 - input.3,
                    wasDetected: true
                )
            }
        }

        // Extract trajectory points
        let trajectoryPoints = smoothedPositions.map(\.position)
        let frameIndices = smoothedPositions.map(\.frameIndex)

        // Calculate average confidence
        let avgConfidence = detections.reduce(0.0) { $0 + $1.confidence } / Float(detections.count)

        // Estimate launch angle from first few points
        var launchAngle: Float?
        if trajectoryPoints.count >= 3 {
            let p0 = trajectoryPoints[0]
            let p1 = trajectoryPoints[min(2, trajectoryPoints.count - 1)]
            let dx = Float(p1.x - p0.x)
            let dy = Float(p1.y - p0.y)
            if abs(dx) > 0.001 {
                launchAngle = atan2(dy, dx) * 180 / .pi
            }
        }

        // Find apex (highest point in trajectory)
        var apex: CGPoint?
        if let maxY = trajectoryPoints.max(by: { $0.y < $1.y }) {
            apex = maxY
        }

        return BallFlightAnalysisResult(
            trajectoryPoints: trajectoryPoints,
            smoothedPoints: trajectoryPoints, // Already smoothed by Kalman
            equation: nil, // No parabola equation from YOLO detection
            confidence: avgConfidence,
            detectionMethod: options.useKalmanSmoothing ? .yoloWithKalman : .yoloOnly,
            estimatedLaunchAngle: launchAngle,
            estimatedApex: apex,
            frameIndices: frameIndices
        )
    }

    // MARK: - BallFlightService Protocol Implementation

    public func detectBall(
        in frames: [FrameData],
        swingMetrics: SwingMetrics?,
        options: BallDetectionOptions
    ) async throws -> [BallPosition] {
        // Prepare frames for YOLO/Vision
        let framesInput: [(CVPixelBuffer, Int, TimeInterval)] = frames.compactMap { frame in
            guard let buffer = frame.pixelBuffer else { return nil }
            return (buffer, frame.frameIndex, frame.timestamp)
        }

        let detections = try await detectBallPositions(in: framesInput)

        return detections.map { d in
            BallPosition(
                frameIndex: d.frameIndex,
                timestamp: d.timestamp,
                position2D: SIMD2<Float>(Float(d.center.x), Float(d.center.y)),
                confidence: d.confidence,
                boundingBox: d.boundingBox
            )
        }
    }

    public func estimateLaunchConditions(
        from positions: [BallPosition],
        clubType: ClubType,
        swingMetrics: SwingMetrics?
    ) async throws -> LaunchConditions {
        guard positions.count >= 3 else {
            throw BallFlightServiceError.insufficientPositions(count: positions.count, required: 3)
        }

        // Simplified estimation logic
        let p0 = positions[0]
        let p2 = positions[min(2, positions.count - 1)]

        let dx = p2.position2D.x - p0.position2D.x
        let dy = p2.position2D.y - p0.position2D.y
        let dt = Float(p2.timestamp - p0.timestamp)

        // Guard against division by zero when positions have identical timestamps
        guard dt > 0.001 else {
            let spinRate = TrajectoryPhysicsEngine().estimateSpinRate(clubType: clubType, launchAngle: 0)
            return LaunchConditions(
                ballSpeed: 0, launchAngle: 0, launchDirection: 0,
                spinRate: spinRate, spinAxis: 0, smashFactor: 0,
                clubHeadSpeed: swingMetrics?.clubHeadSpeedAtImpact ?? 0,
                confidence: 0.0
            )
        }

        let speed2D = sqrt(dx * dx + dy * dy) / dt
        let launchAngle = atan2(dy, dx) * 180 / .pi

        // Ball speed estimation: prefer physics-based derivation from club speed
        let ballSpeed: Float
        let speedConfidence: Float
        let clubSpeed: Float
        let smashFactor: Float

        if let measuredClubSpeed = swingMetrics?.clubHeadSpeedAtImpact,
           measuredClubSpeed > 10 {
            // Physics-based: ballSpeed = clubSpeed × smash factor (well-established per club)
            let typicalSmash = SmashFactorTable.typical(for: clubType)
            ballSpeed = measuredClubSpeed * typicalSmash
            clubSpeed = measuredClubSpeed
            smashFactor = typicalSmash
            speedConfidence = 0.6 // Derived from measured club speed, known physics relationship
        } else {
            // Fallback: 2D heuristic (no club speed available)
            // NOT physically derived — speed2D is in normalized units/second, 100x is a rough scale.
            ballSpeed = speed2D * 100
            clubSpeed = 100.0 // Unknown
            smashFactor = ballSpeed / clubSpeed
            speedConfidence = 0.2 // Heuristic, unreliable
        }

        let spinRate = TrajectoryPhysicsEngine().estimateSpinRate(clubType: clubType, launchAngle: launchAngle)

        return LaunchConditions(
            ballSpeed: ballSpeed,
            launchAngle: launchAngle,
            launchDirection: 0,
            spinRate: spinRate,
            spinAxis: 0,
            smashFactor: smashFactor,
            clubHeadSpeed: clubSpeed,
            confidence: speedConfidence
        )
    }

    public func calculateTrajectory(
        from launch: LaunchConditions,
        environment: EnvironmentConditions,
        options: TrajectoryOptions
    ) async throws -> [SIMD3<Float>] {
        // Use full physics engine: drag, Magnus effect, spin decay, wind.
        // Engine uses its own default integration step (0.001s) for RK4 accuracy —
        // NOT options.timeStep, which is an output resolution hint from the old
        // vacuum ballistics code. sampleRate controls output density (60 for animation).
        let engine = TrajectoryPhysicsEngine(
            timeStep: 0.001,
            maxFlightTime: options.maxFlightTime
        )
        let trajectory = engine.calculateTrajectory(
            from: launch,
            environment: environment,
            sampleRate: 60
        )
        return trajectory.points
    }

    public func analyzeBallFlight(
        frames: [FrameData],
        swingMetrics: SwingMetrics?,
        clubType: ClubType,
        environment: EnvironmentConditions,
        options: BallFlightOptions,
        displayOrientation: VideoOrientation
    ) async throws -> BallFlightResult {
        // Thread displayOrientation through internal detection (protocol's detectBall doesn't carry orientation)
        let framesInput: [(CVPixelBuffer, Int, TimeInterval)] = frames.compactMap { frame in
            guard let buffer = frame.pixelBuffer else { return nil }
            return (buffer, frame.frameIndex, frame.timestamp)
        }
        let detections = try await detectBallPositions(in: framesInput, displayOrientation: displayOrientation)
        let positions: [BallPosition] = detections.map { d in
            BallPosition(
                frameIndex: d.frameIndex,
                timestamp: d.timestamp,
                position2D: SIMD2<Float>(Float(d.center.x), Float(d.center.y)),
                confidence: d.confidence,
                boundingBox: d.boundingBox
            )
        }
        let launch = try await estimateLaunchConditions(from: positions, clubType: clubType, swingMetrics: swingMetrics)

        // Use physics engine directly to get full Trajectory3D with timing data,
        // then use calculateFlightMetrics for correct time-based metrics.
        // (The protocol's calculateTrajectory returns bare [SIMD3<Float>] without timing.)
        let engine = TrajectoryPhysicsEngine(
            timeStep: 0.001,
            maxFlightTime: options.trajectory.maxFlightTime
        )
        let trajectory3D = engine.calculateTrajectory(
            from: launch,
            environment: environment,
            sampleRate: 60
        )
        let trajectory = trajectory3D.points
        let metrics = engine.calculateFlightMetrics(trajectory: trajectory3D)

        let landing = LandingZone(
            position: trajectory.last ?? .zero,
            distanceYards: metrics.totalDistance,
            lateralOffsetYards: metrics.lateralDeviation,
            dispersion: DispersionCategory.categorize(lateralDeviation: metrics.lateralDeviation),
            uncertaintyRadius: 5
        )

        let overlayPoints = positions.map(\.position2D)
        let overlayData = FlightOverlayData(
            trajectoryPoints2D: overlayPoints,
            keyPositions: [],
            displayMetrics: [],
            trailStyle: .default,
            animationDuration: 2.0
        )

        return BallFlightResult(
            detectedPositions: positions,
            trajectoryPoints: trajectory,
            launchConditions: launch,
            flightMetrics: metrics,
            landingZone: landing,
            confidence: 0.8,
            overlayData: overlayData
        )
    }

    public func generateOverlay(
        for result: BallFlightResult,
        videoSize: CGSize,
        style: TrailStyle
    ) -> FlightOverlayData {
        result.overlayData
    }

    public func exportFlightClip(
        videoURL: URL,
        result: BallFlightResult,
        options: FlightExportOptions
    ) async throws -> URL {
        videoURL
    }
}

// MARK: - BallFlightAnalysisResult

/// Result of ball flight analysis
public struct BallFlightAnalysisResult: Sendable {
    /// Unique identifier
    public let id: UUID

    /// Detected trajectory points (normalized coordinates 0-1)
    public let trajectoryPoints: [CGPoint]

    /// Smoothed/projected trajectory points
    public let smoothedPoints: [CGPoint]

    /// Parabola equation (if Vision trajectory was used)
    public let equation: ParabolaEquation?

    /// Overall confidence score (0-1)
    public let confidence: Float

    /// Detection method used
    public let detectionMethod: DetectionMethod

    /// Estimated launch angle in degrees
    public let estimatedLaunchAngle: Float?

    /// Estimated apex (highest point)
    public let estimatedApex: CGPoint?

    /// Frame indices for each trajectory point
    public let frameIndices: [Int]

    /// Detection method enumeration
    public enum DetectionMethod: String, Sendable {
        case visionTrajectory = "vision_trajectory"
        case yoloWithKalman = "yolo_kalman"
        case yoloOnly = "yolo_only"
    }

    public init(
        trajectoryPoints: [CGPoint],
        smoothedPoints: [CGPoint],
        equation: ParabolaEquation?,
        confidence: Float,
        detectionMethod: DetectionMethod,
        estimatedLaunchAngle: Float?,
        estimatedApex: CGPoint?,
        frameIndices: [Int]
    ) {
        self.id = UUID()
        self.trajectoryPoints = trajectoryPoints
        self.smoothedPoints = smoothedPoints
        self.equation = equation
        self.confidence = confidence
        self.detectionMethod = detectionMethod
        self.estimatedLaunchAngle = estimatedLaunchAngle
        self.estimatedApex = estimatedApex
        self.frameIndices = frameIndices
    }

    /// Whether the result contains valid trajectory data
    public var isValid: Bool {
        trajectoryPoints.count >= 3 && confidence >= 0.3
    }

    /// Trajectory length in normalized screen units
    public var trajectoryLength: CGFloat {
        guard trajectoryPoints.count >= 2 else { return 0 }
        var length: CGFloat = 0
        for i in 1 ..< trajectoryPoints.count {
            let dx = trajectoryPoints[i].x - trajectoryPoints[i - 1].x
            let dy = trajectoryPoints[i].y - trajectoryPoints[i - 1].y
            length += sqrt(dx * dx + dy * dy)
        }
        return length
    }

    /// Generate interpolated points for smooth rendering
    /// - Parameter count: Number of points to generate
    public func interpolatedPoints(count: Int) -> [CGPoint] {
        guard let eq = equation else {
            // No equation - just return smoothed points
            return smoothedPoints
        }

        guard let minX = trajectoryPoints.map({ Float($0.x) }).min(),
              let maxX = trajectoryPoints.map({ Float($0.x) }).max(),
              maxX > minX else {
            return smoothedPoints
        }

        var points: [CGPoint] = []
        let step = (maxX - minX) / Float(count - 1)

        for i in 0 ..< count {
            let x = minX + step * Float(i)
            let y = eq.evaluate(at: x)
            points.append(CGPoint(x: CGFloat(x), y: CGFloat(y)))
        }

        return points
    }
}

// MARK: - BallFlightAnalysisError

/// Errors that can occur during ball flight analysis
public enum BallFlightAnalysisError: Error, LocalizedError {
    case noBallDetected
    case insufficientFrames
    case analysisTimeout
    case invalidFrameData

    public var errorDescription: String? {
        switch self {
        case .noBallDetected:
            "No golf ball detected in video frames"

        case .insufficientFrames:
            "Not enough frames provided for analysis"

        case .analysisTimeout:
            "Ball flight analysis timed out"

        case .invalidFrameData:
            "Invalid frame data provided"
        }
    }
}

// MARK: - Factory Extension

extension DefaultBallFlightService {
    /// Shared singleton — avoids duplicate model compilation/loading
    private static let _shared = DefaultBallFlightService()

    /// Default ball flight service (shared instance)
    public static var `default`: DefaultBallFlightService {
        _shared
    }

    /// Create ball flight service with custom options
    public static func custom(options: BallFlightServiceOptions) -> DefaultBallFlightService {
        DefaultBallFlightService(options: options)
    }
}
