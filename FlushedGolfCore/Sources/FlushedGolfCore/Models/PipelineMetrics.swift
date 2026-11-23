// MARK: - PipelineMetrics.swift

// FlushedGolfCore
// Pipeline performance telemetry for swing analysis.

import Foundation

// MARK: - PipelineMetrics

/// Captures timing and throughput metrics for a single pipeline execution.
///
/// Stored alongside `SwingAnalysisResult` and persisted to `RecordedSwing.pipelineMetricsData`
/// for debugging, performance dashboards, and regression detection.
public struct PipelineMetrics: Sendable, Codable {
    /// Wall-clock seconds for the full pipeline (Pass 1 + Pass 2).
    public let totalDurationSeconds: Double

    /// Wall-clock seconds for Pass 1 (frame extraction + per-frame inference).
    public let pass1DurationSeconds: Double

    /// Wall-clock seconds for Pass 2 (sequential refinement stages).
    public let pass2DurationSeconds: Double

    /// Total frames processed in Pass 1.
    public let frameCount: Int

    /// Frames with successful pose detection.
    public let framesWithPose: Int

    /// Frames with successful club detection.
    public let framesWithClub: Int

    /// Frames with successful phase detection.
    public let framesWithPhase: Int

    /// Per-frame inference durations in seconds (wall-clock, all 4 models concurrent).
    /// Index corresponds to sequential frame processing order.
    public let frameInferenceDurations: [Double]

    /// Durations for each Pass 2 stage.
    public let pass2Stages: Pass2StageDurations

    /// Whether ball flight analysis used retained pixel buffers from Pass 1
    /// instead of re-reading the source video file. When true, the 50-100ms
    /// I/O overhead of video re-read was eliminated.
    public let usedRetainedFrames: Bool

    /// Frames where pose detection failed (threw an error) during Pass 1.
    public let poseFailureCount: Int

    /// Frames where club detection failed (threw an error) during Pass 1.
    public let clubFailureCount: Int

    /// Frames where phase detection failed (threw an error) during Pass 1.
    public let phaseFailureCount: Int

    /// Per-tier club detection diagnostics (nil for old cached results).
    public let clubTrackingDiagnostics: ClubTrackingDiagnostics?

    /// Average pose detection confidence across all frames with a pose (0-1).
    public let averagePoseConfidence: Float

    /// Average club detection confidence across all frames with a club (0-1).
    public let averageClubConfidence: Float

    /// Average phase classification confidence across all frames with a phase (0-1).
    public let averagePhaseConfidence: Float

    /// Overall detection quality score (0-1).
    /// Weighted combination: 40% pose, 40% club, 20% phase.
    /// Each component = detectionRate × averageConfidence.
    public var qualityScore: Float {
        guard frameCount > 0 else { return 0 }
        let poseRate = Float(framesWithPose) / Float(frameCount)
        let clubRate = Float(framesWithClub) / Float(frameCount)
        let phaseRate = Float(framesWithPhase) / Float(frameCount)

        let poseScore = poseRate * averagePoseConfidence
        let clubScore = clubRate * averageClubConfidence
        let phaseScore = phaseRate * averagePhaseConfidence

        return poseScore * 0.4 + clubScore * 0.4 + phaseScore * 0.2
    }

    public init(
        totalDurationSeconds: Double,
        pass1DurationSeconds: Double,
        pass2DurationSeconds: Double,
        frameCount: Int,
        framesWithPose: Int,
        framesWithClub: Int,
        framesWithPhase: Int,
        frameInferenceDurations: [Double],
        pass2Stages: Pass2StageDurations,
        usedRetainedFrames: Bool = false,
        poseFailureCount: Int = 0,
        clubFailureCount: Int = 0,
        phaseFailureCount: Int = 0,
        clubTrackingDiagnostics: ClubTrackingDiagnostics? = nil,
        averagePoseConfidence: Float = 0,
        averageClubConfidence: Float = 0,
        averagePhaseConfidence: Float = 0
    ) {
        self.totalDurationSeconds = totalDurationSeconds
        self.pass1DurationSeconds = pass1DurationSeconds
        self.pass2DurationSeconds = pass2DurationSeconds
        self.frameCount = frameCount
        self.framesWithPose = framesWithPose
        self.framesWithClub = framesWithClub
        self.framesWithPhase = framesWithPhase
        self.frameInferenceDurations = frameInferenceDurations
        self.pass2Stages = pass2Stages
        self.usedRetainedFrames = usedRetainedFrames
        self.poseFailureCount = poseFailureCount
        self.clubFailureCount = clubFailureCount
        self.phaseFailureCount = phaseFailureCount
        self.clubTrackingDiagnostics = clubTrackingDiagnostics
        self.averagePoseConfidence = averagePoseConfidence
        self.averageClubConfidence = averageClubConfidence
        self.averagePhaseConfidence = averagePhaseConfidence
    }

    // MARK: - Codable (Backward Compatibility)

    private enum CodingKeys: String, CodingKey {
        case totalDurationSeconds
        case pass1DurationSeconds
        case pass2DurationSeconds
        case frameCount
        case framesWithPose
        case framesWithClub
        case framesWithPhase
        case frameInferenceDurations
        case pass2Stages
        case usedRetainedFrames
        case poseFailureCount
        case clubFailureCount
        case phaseFailureCount
        case clubTrackingDiagnostics
        case averagePoseConfidence
        case averageClubConfidence
        case averagePhaseConfidence
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        totalDurationSeconds = try container.decode(Double.self, forKey: .totalDurationSeconds)
        pass1DurationSeconds = try container.decode(Double.self, forKey: .pass1DurationSeconds)
        pass2DurationSeconds = try container.decode(Double.self, forKey: .pass2DurationSeconds)
        frameCount = try container.decode(Int.self, forKey: .frameCount)
        framesWithPose = try container.decode(Int.self, forKey: .framesWithPose)
        framesWithClub = try container.decode(Int.self, forKey: .framesWithClub)
        framesWithPhase = try container.decode(Int.self, forKey: .framesWithPhase)
        frameInferenceDurations = try container.decode([Double].self, forKey: .frameInferenceDurations)
        pass2Stages = try container.decode(Pass2StageDurations.self, forKey: .pass2Stages)
        // Backward compatibility: missing in pre-retention caches → defaults to false
        usedRetainedFrames = try container.decodeIfPresent(Bool.self, forKey: .usedRetainedFrames) ?? false
        // Backward compatibility: missing in pre-observability caches → defaults to 0
        poseFailureCount = try container.decodeIfPresent(Int.self, forKey: .poseFailureCount) ?? 0
        clubFailureCount = try container.decodeIfPresent(Int.self, forKey: .clubFailureCount) ?? 0
        phaseFailureCount = try container.decodeIfPresent(Int.self, forKey: .phaseFailureCount) ?? 0
        clubTrackingDiagnostics = try container.decodeIfPresent(
            ClubTrackingDiagnostics.self, forKey: .clubTrackingDiagnostics
        )
        // Backward compatibility: missing in pre-quality-score caches → defaults to 0
        averagePoseConfidence = try container.decodeIfPresent(Float.self, forKey: .averagePoseConfidence) ?? 0
        averageClubConfidence = try container.decodeIfPresent(Float.self, forKey: .averageClubConfidence) ?? 0
        averagePhaseConfidence = try container.decodeIfPresent(Float.self, forKey: .averagePhaseConfidence) ?? 0
    }

    // MARK: - Computed Statistics

    /// Average per-frame inference time in milliseconds.
    public var averageFrameInferenceMs: Double {
        guard !frameInferenceDurations.isEmpty else { return 0 }
        return (frameInferenceDurations.reduce(0, +) / Double(frameInferenceDurations.count)) * 1000
    }

    /// Median (p50) per-frame inference time in milliseconds.
    public var p50FrameInferenceMs: Double {
        percentile(frameInferenceDurations, 0.50) * 1000
    }

    /// 95th percentile per-frame inference time in milliseconds.
    public var p95FrameInferenceMs: Double {
        percentile(frameInferenceDurations, 0.95) * 1000
    }

    /// Maximum per-frame inference time in milliseconds.
    public var maxFrameInferenceMs: Double {
        (frameInferenceDurations.max() ?? 0) * 1000
    }

    /// Effective frames-per-second throughput for Pass 1 inference.
    public var pass1FPS: Double {
        guard pass1DurationSeconds > 0 else { return 0 }
        return Double(frameCount) / pass1DurationSeconds
    }

    /// Pose detection rate as a percentage (0-100).
    public var poseDetectionRate: Double {
        guard frameCount > 0 else { return 0 }
        return Double(framesWithPose) / Double(frameCount) * 100
    }

    /// Club detection rate as a percentage (0-100).
    public var clubDetectionRate: Double {
        guard frameCount > 0 else { return 0 }
        return Double(framesWithClub) / Double(frameCount) * 100
    }

    /// Formatted multi-line breakdown of Pass 2 stage durations.
    public var pass2StageBreakdown: String {
        let stages: [(String, Double)] = [
            ("Club Trail", pass2Stages.clubTrail),
            ("Phase Refinement", pass2Stages.phaseRefinement),
            ("Camera View", pass2Stages.cameraView),
            ("Biomechanics 3D", pass2Stages.biomechanics3D),
            ("Impact Refinement", pass2Stages.impactRefinement),
            ("Ball Flight", pass2Stages.ballFlight),
            ("Shot Outcome", pass2Stages.shotOutcome),
            ("Validation", pass2Stages.validation),
        ]
        return stages.map { name, duration in
            "  \(name): \(String(format: "%.3f", duration))s"
        }.joined(separator: "\n")
    }

    private func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let idx = min(Int(Double(sorted.count) * p), sorted.count - 1)
        return sorted[idx]
    }
}

// MARK: PipelineMetrics.Pass2StageDurations

extension PipelineMetrics {
    /// Wall-clock durations (in seconds) for each sequential Pass 2 stage.
    public struct Pass2StageDurations: Sendable, Codable {
        public let clubTrail: Double
        public let phaseRefinement: Double
        public let cameraView: Double
        public let biomechanics3D: Double
        public let impactRefinement: Double
        public let ballFlight: Double
        public let shotOutcome: Double
        public let validation: Double

        public init(
            clubTrail: Double = 0,
            phaseRefinement: Double = 0,
            cameraView: Double = 0,
            biomechanics3D: Double = 0,
            impactRefinement: Double = 0,
            ballFlight: Double = 0,
            shotOutcome: Double = 0,
            validation: Double = 0
        ) {
            self.clubTrail = clubTrail
            self.phaseRefinement = phaseRefinement
            self.cameraView = cameraView
            self.biomechanics3D = biomechanics3D
            self.impactRefinement = impactRefinement
            self.ballFlight = ballFlight
            self.shotOutcome = shotOutcome
            self.validation = validation
        }
    }
}

// MARK: - ClubTrackingDiagnostics

extension PipelineMetrics {
    /// Per-tier club detection breakdown from Pass 1's three-tier fallback chain.
    public struct ClubTrackingDiagnostics: Sendable, Codable {
        /// Frames where YOLO keypoint model produced the detection (Tier 1).
        public let yoloDetections: Int
        /// Frames where Vision object tracker produced the detection (Tier 2).
        public let visionTrackerDetections: Int
        /// Frames where optical flow prediction produced the detection (Tier 3).
        public let opticalFlowDetections: Int
        /// Frames with no club detection at all.
        public let missedFrames: Int

        /// Per-phase detection stats keyed by `SwingPhase.rawValue`.
        public let perPhaseYoloRate: [Int: PhaseDetectionStats]

        /// Confidence distribution histogram buckets.
        public let confidenceBuckets: [ConfidenceBucket]

        /// Longest consecutive run of frames without a YOLO detection.
        public let maxConsecutiveYoloMisses: Int
        /// Average length of YOLO miss gaps (non-YOLO streaks).
        public let averageGapLength: Double

        /// YOLO detection rate as a percentage (0-100).
        public var yoloRate: Double {
            let total = yoloDetections + visionTrackerDetections + opticalFlowDetections + missedFrames
            guard total > 0 else { return 0 }
            return Double(yoloDetections) / Double(total) * 100
        }

        /// Fallback (Vision + Flow) rate as a percentage (0-100).
        public var fallbackRate: Double {
            let total = yoloDetections + visionTrackerDetections + opticalFlowDetections + missedFrames
            guard total > 0 else { return 0 }
            return Double(visionTrackerDetections + opticalFlowDetections) / Double(total) * 100
        }

        /// Total coverage (any detection) as a percentage (0-100).
        public var totalCoverage: Double {
            let total = yoloDetections + visionTrackerDetections + opticalFlowDetections + missedFrames
            guard total > 0 else { return 0 }
            return Double(total - missedFrames) / Double(total) * 100
        }

        public init(
            yoloDetections: Int,
            visionTrackerDetections: Int,
            opticalFlowDetections: Int,
            missedFrames: Int,
            perPhaseYoloRate: [Int: PhaseDetectionStats],
            confidenceBuckets: [ConfidenceBucket],
            maxConsecutiveYoloMisses: Int,
            averageGapLength: Double
        ) {
            self.yoloDetections = yoloDetections
            self.visionTrackerDetections = visionTrackerDetections
            self.opticalFlowDetections = opticalFlowDetections
            self.missedFrames = missedFrames
            self.perPhaseYoloRate = perPhaseYoloRate
            self.confidenceBuckets = confidenceBuckets
            self.maxConsecutiveYoloMisses = maxConsecutiveYoloMisses
            self.averageGapLength = averageGapLength
        }
    }

    /// Detection stats for a single swing phase.
    public struct PhaseDetectionStats: Sendable, Codable {
        public let yoloHits: Int
        public let visionHits: Int
        public let flowHits: Int
        public let misses: Int

        public var total: Int {
            yoloHits + visionHits + flowHits + misses
        }

        public var yoloRate: Double {
            total > 0 ? Double(yoloHits) / Double(total) * 100 : 0
        }

        public init(yoloHits: Int, visionHits: Int, flowHits: Int, misses: Int) {
            self.yoloHits = yoloHits
            self.visionHits = visionHits
            self.flowHits = flowHits
            self.misses = misses
        }
    }

    /// A single bucket in the confidence histogram.
    public struct ConfidenceBucket: Sendable, Codable {
        public let rangeLabel: String // e.g. "0.25-0.35"
        public let count: Int

        public init(rangeLabel: String, count: Int) {
            self.rangeLabel = rangeLabel
            self.count = count
        }
    }
}

// MARK: - FrameService

/// Identifies which per-frame service failed during Pass 1.
enum FrameService {
    case pose
    case club
    case phase
}

// MARK: - PipelineTimingCollector

/// Mutable accumulator used inside `SwingAnalysisPipeline.analyze()` to collect timing data.
///
/// Create at pipeline start, call `mark*` and `record*` methods at each stage boundary,
/// then call `build()` to produce an immutable `PipelineMetrics`.
///
/// **Not Sendable** — must be mutated on a single task (the pipeline's sequential context).
struct PipelineTimingCollector {
    private var pipelineStart: CFAbsoluteTime = 0
    private var pass1Start: CFAbsoluteTime = 0
    private var pass1Duration: Double = 0
    private var pass2Start: CFAbsoluteTime = 0

    /// Per-frame inference durations
    private var frameInferenceDurations: [Double] = []

    /// Frame retention flag for ball flight optimization
    private var didUseRetainedFrames: Bool = false

    // Club tracking diagnostics accumulator
    private var clubSourceCounts: [ClubDetectionSource: Int] = [:]
    private var clubMissCount: Int = 0
    private var perPhaseStats: [Int: MutablePhaseStats] = [:] // keyed by SwingPhase.rawValue
    private var clubConfidences: [Float] = []
    private var currentYoloMissStreak: Int = 0
    private var maxYoloMissStreak: Int = 0
    private var yoloGapLengths: [Int] = []

    // Quality score confidence accumulators
    private var poseConfidenceSum: Float = 0
    private var poseConfidenceCount: Int = 0
    private var phaseConfidenceSum: Float = 0
    private var phaseConfidenceCount: Int = 0

    struct MutablePhaseStats {
        var yoloHits = 0, visionHits = 0, flowHits = 0, misses = 0
    }

    // Pass 1 per-frame error counts
    private var poseFailures: Int = 0
    private var clubFailures: Int = 0
    private var phaseFailures: Int = 0

    // Pass 2 stage durations
    private var clubTrailDuration: Double = 0
    private var phaseRefinementDuration: Double = 0
    private var cameraViewDuration: Double = 0
    private var biomechanics3DDuration: Double = 0
    private var impactRefinementDuration: Double = 0
    private var ballFlightDuration: Double = 0
    private var shotOutcomeDuration: Double = 0
    private var validationDuration: Double = 0

    // MARK: - Pipeline Markers

    mutating func markPipelineStart() {
        pipelineStart = CFAbsoluteTimeGetCurrent()
    }

    mutating func markPass1Start() {
        pass1Start = CFAbsoluteTimeGetCurrent()
    }

    mutating func markPass1End() {
        pass1Duration = CFAbsoluteTimeGetCurrent() - pass1Start
    }

    mutating func markPass2Start() {
        pass2Start = CFAbsoluteTimeGetCurrent()
    }

    // MARK: - Per-Frame Recording

    mutating func recordFrameInference(startTime: CFAbsoluteTime) {
        frameInferenceDurations.append(CFAbsoluteTimeGetCurrent() - startTime)
    }

    mutating func recordFrameError(service: FrameService) {
        switch service {
        case .pose: poseFailures += 1
        case .club: clubFailures += 1
        case .phase: phaseFailures += 1
        }
    }

    var poseErrorCount: Int {
        poseFailures
    }

    var clubErrorCount: Int {
        clubFailures
    }

    var phaseErrorCount: Int {
        phaseFailures
    }

    var totalFrameErrors: Int {
        poseFailures + clubFailures + phaseFailures
    }

    // MARK: - Pass 2 Stage Recording

    mutating func recordClubTrail(startTime: CFAbsoluteTime) {
        clubTrailDuration = CFAbsoluteTimeGetCurrent() - startTime
    }

    mutating func recordPhaseRefinement(startTime: CFAbsoluteTime) {
        phaseRefinementDuration = CFAbsoluteTimeGetCurrent() - startTime
    }

    mutating func recordCameraView(startTime: CFAbsoluteTime) {
        cameraViewDuration = CFAbsoluteTimeGetCurrent() - startTime
    }

    mutating func recordBiomechanics3D(startTime: CFAbsoluteTime) {
        biomechanics3DDuration = CFAbsoluteTimeGetCurrent() - startTime
    }

    mutating func recordImpactRefinement(startTime: CFAbsoluteTime) {
        impactRefinementDuration = CFAbsoluteTimeGetCurrent() - startTime
    }

    mutating func recordBallFlight(startTime: CFAbsoluteTime) {
        ballFlightDuration = CFAbsoluteTimeGetCurrent() - startTime
    }

    mutating func recordShotOutcome(startTime: CFAbsoluteTime) {
        shotOutcomeDuration = CFAbsoluteTimeGetCurrent() - startTime
    }

    mutating func recordValidation(startTime: CFAbsoluteTime) {
        validationDuration = CFAbsoluteTimeGetCurrent() - startTime
    }

    mutating func markUsedRetainedFrames() {
        didUseRetainedFrames = true
    }

    // MARK: - Flow Gap Filling

    /// Number of gaps attempted by the removed FlowGuidedGapFiller stage (always 0 since Oct 2026; kept for cache compatibility)
    private var flowGapsAttempted: Int = 0
    /// Number of frames filled by the removed FlowGuidedGapFiller stage (always 0 since Oct 2026; kept for cache compatibility)
    private var flowFramesFilled: Int = 0

    mutating func recordFlowGapFilling(gapsAttempted: Int, framesFilled: Int) {
        self.flowGapsAttempted = gapsAttempted
        self.flowFramesFilled = framesFilled
    }

    // MARK: - Quality Score Confidence Recording

    mutating func recordPoseConfidence(_ confidence: Float) {
        poseConfidenceSum += confidence
        poseConfidenceCount += 1
    }

    mutating func recordPhaseConfidence(_ confidence: Float) {
        phaseConfidenceSum += confidence
        phaseConfidenceCount += 1
    }

    // MARK: - Club Tracking Diagnostics

    mutating func recordClubDetection(
        source: ClubDetectionSource?,
        phase: SwingPhase?,
        confidence: Float?
    ) {
        let phaseKey = phase?.rawValue ?? SwingPhase.background.rawValue
        if perPhaseStats[phaseKey] == nil {
            perPhaseStats[phaseKey] = MutablePhaseStats()
        }

        if let source {
            clubSourceCounts[source, default: 0] += 1
            if let conf = confidence { clubConfidences.append(conf) }

            switch source {
            case .yolo:
                perPhaseStats[phaseKey]?.yoloHits += 1
                if currentYoloMissStreak > 0 {
                    yoloGapLengths.append(currentYoloMissStreak)
                }
                currentYoloMissStreak = 0
            case .visionTracker:
                perPhaseStats[phaseKey]?.visionHits += 1
                currentYoloMissStreak += 1
            case .opticalFlow, .vtOpticalFlow, .motion:
                // `.motion` is a measurement from the picture's change, counted with the other
                // measurements that are not the detector's
                perPhaseStats[phaseKey]?.flowHits += 1
                currentYoloMissStreak += 1
            case .interpolated:
                // Interpolated positions don't count as YOLO hits — increment miss streak
                currentYoloMissStreak += 1
            case .kalmanPredicted:
                // Pure Kalman extrapolation — no measurement input. Increment miss streak.
                currentYoloMissStreak += 1
            }
            maxYoloMissStreak = max(maxYoloMissStreak, currentYoloMissStreak)
        } else {
            clubMissCount += 1
            perPhaseStats[phaseKey]?.misses += 1
            currentYoloMissStreak += 1
            maxYoloMissStreak = max(maxYoloMissStreak, currentYoloMissStreak)
        }
    }

    // MARK: - Build

    func build(
        frameCount: Int,
        framesWithPose: Int,
        framesWithClub: Int,
        framesWithPhase: Int
    ) -> PipelineMetrics {
        let now = CFAbsoluteTimeGetCurrent()

        // Finalize trailing YOLO miss streak
        var finalGapLengths = yoloGapLengths
        if currentYoloMissStreak > 0 {
            finalGapLengths.append(currentYoloMissStreak)
        }
        let avgGap = finalGapLengths.isEmpty
            ? 0.0
            : Double(finalGapLengths.reduce(0, +)) / Double(finalGapLengths.count)

        // Build per-phase stats
        let phaseStats = perPhaseStats.mapValues { stats in
            PipelineMetrics.PhaseDetectionStats(
                yoloHits: stats.yoloHits,
                visionHits: stats.visionHits,
                flowHits: stats.flowHits,
                misses: stats.misses
            )
        }

        // Build confidence histogram
        let buckets = Self.buildConfidenceBuckets(from: clubConfidences)

        let diagnostics = PipelineMetrics.ClubTrackingDiagnostics(
            yoloDetections: clubSourceCounts[.yolo, default: 0],
            visionTrackerDetections: clubSourceCounts[.visionTracker, default: 0],
            opticalFlowDetections: clubSourceCounts[.opticalFlow, default: 0]
                + clubSourceCounts[.vtOpticalFlow, default: 0],
            missedFrames: clubMissCount,
            perPhaseYoloRate: phaseStats,
            confidenceBuckets: buckets,
            maxConsecutiveYoloMisses: maxYoloMissStreak,
            averageGapLength: avgGap
        )

        return PipelineMetrics(
            totalDurationSeconds: now - pipelineStart,
            pass1DurationSeconds: pass1Duration,
            pass2DurationSeconds: now - pass2Start,
            frameCount: frameCount,
            framesWithPose: framesWithPose,
            framesWithClub: framesWithClub,
            framesWithPhase: framesWithPhase,
            frameInferenceDurations: frameInferenceDurations,
            pass2Stages: .init(
                clubTrail: clubTrailDuration,
                phaseRefinement: phaseRefinementDuration,
                cameraView: cameraViewDuration,
                biomechanics3D: biomechanics3DDuration,
                impactRefinement: impactRefinementDuration,
                ballFlight: ballFlightDuration,
                shotOutcome: shotOutcomeDuration,
                validation: validationDuration
            ),
            usedRetainedFrames: didUseRetainedFrames,
            poseFailureCount: poseFailures,
            clubFailureCount: clubFailures,
            phaseFailureCount: phaseFailures,
            clubTrackingDiagnostics: diagnostics,
            averagePoseConfidence: poseConfidenceCount > 0
                ? poseConfidenceSum / Float(poseConfidenceCount) : 0,
            averageClubConfidence: clubConfidences.isEmpty
                ? 0 : clubConfidences.reduce(0, +) / Float(clubConfidences.count),
            averagePhaseConfidence: phaseConfidenceCount > 0
                ? phaseConfidenceSum / Float(phaseConfidenceCount) : 0
        )
    }

    private static func buildConfidenceBuckets(
        from confidences: [Float]
    ) -> [PipelineMetrics.ConfidenceBucket] {
        guard !confidences.isEmpty else { return [] }

        let ranges: [(label: String, low: Float, high: Float)] = [
            ("0.15-0.25", 0.15, 0.25),
            ("0.25-0.35", 0.25, 0.35),
            ("0.35-0.45", 0.35, 0.45),
            ("0.45-0.55", 0.45, 0.55),
            ("0.55-0.65", 0.55, 0.65),
            ("0.65-0.75", 0.65, 0.75),
            ("0.75-0.85", 0.75, 0.85),
            ("0.85-1.00", 0.85, 1.01),
        ]

        return ranges.compactMap { range in
            let count = confidences.count(where: { $0 >= range.low && $0 < range.high })
            guard count > 0 else { return nil }
            return PipelineMetrics.ConfidenceBucket(rangeLabel: range.label, count: count)
        }
    }
}
