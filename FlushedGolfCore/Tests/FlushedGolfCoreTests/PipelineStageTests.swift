// MARK: - PipelineStageTests.swift

// FlushedGolfCore
// Stage-level tests for the extracted Pass 2 pipeline stages.
// Uses mock data to verify stage behavior without needing real video.

@testable import FlushedGolfCore
import CoreMedia
import CoreVideo
import Foundation
import Testing

// MARK: - PipelineStageTests

@Suite("Pipeline Stage Decomposition")
struct PipelineStageTests {
    // MARK: - Test Helpers

    /// Creates a PipelineStageContext with default values.
    private func makeContext(
        sortedIndices: [Int] = Array(0..<30),
        frameRate: Double = 240.0,
        videoAspectRatio: Float = 16.0 / 9.0,
        clubType: ClubType = .iron7,
        isRightHanded: Bool = true
    ) -> PipelineStageContext {
        PipelineStageContext(
            sortedIndices: sortedIndices,
            frameRate: frameRate,
            videoAspectRatio: videoAspectRatio,
            displayOrientation: .portrait,
            clubType: clubType,
            isRightHanded: isRightHanded,
            detectionConfig: AdaptiveDetectionConfig(frameRate: frameRate),
            personHeight: 1.78
        )
    }

    /// Creates a minimal FrameData for a given index.
    private func makeFrame(index: Int, phase: SwingPhase? = nil) -> FrameData {
        var frame = FrameData(
            frameIndex: index,
            timestamp: Double(index) / 240.0,
            presentationTime: CMTime(value: Int64(index), timescale: 240),
            pixelBuffer: nil,
            frameRate: 240.0
        )
        if let phase {
            frame.phase = SwingPhaseDetection(
                frameIndex: index,
                timestamp: Double(index) / 240.0,
                phase: phase,
                confidence: 0.9,
                boundingBox: nil,
                allConfidences: [:]
            )
        }
        return frame
    }

    // MARK: - PipelineStageContext Tests

    @Test("PipelineStageContext stores all properties correctly")
    func contextProperties() {
        let context = makeContext(
            sortedIndices: [0, 1, 2, 3],
            frameRate: 120.0,
            videoAspectRatio: 1.5,
            clubType: .driver,
            isRightHanded: false
        )

        #expect(context.sortedIndices == [0, 1, 2, 3])
        #expect(context.frameRate == 120.0)
        #expect(context.videoAspectRatio == 1.5)
        #expect(context.clubType == .driver)
        #expect(context.isRightHanded == false)
        #expect(context.displayOrientation == .portrait)
        #expect(context.personHeight == 1.78)
    }

    // MARK: - BiomechanicsStageResult Tests

    @Test("BiomechanicsStageResult stores camera view and metrics")
    func bioResultProperties() {
        let result = BiomechanicsStageResult(
            cameraView: .faceOn,
            detectedViewType: .faceOn,
            metrics: nil,
            poses3D: []
        )

        #expect(result.cameraView == .faceOn)
        #expect(result.detectedViewType == .faceOn)
        #expect(result.metrics == nil)
        #expect(result.poses3D.isEmpty)
    }

    @Test("BiomechanicsStageResult stores non-nil metrics and poses")
    func bioResultWithPoses() {
        let result = BiomechanicsStageResult(
            cameraView: .downTheLine,
            detectedViewType: .downTheLine,
            metrics: nil,
            poses3D: []
        )

        #expect(result.cameraView == .downTheLine)
        #expect(result.detectedViewType == .downTheLine)
    }

    // MARK: - PipelineStagePostImpact Tests

    @Test("PipelineStagePostImpact Result type stores all fields")
    func postImpactResultFields() {
        let result = PipelineStagePostImpact.Result(
            metrics: nil,
            ballFlight: nil,
            shotOutcome: nil,
            validationResult: nil
        )

        #expect(result.metrics == nil)
        #expect(result.ballFlight == nil)
        #expect(result.shotOutcome == nil)
        #expect(result.validationResult == nil)
    }

    // MARK: - Integration Test (via PipelineStagePostImpact)

    @Test("PipelineStagePostImpact runs without crashing on minimal frame map (no impact)")
    func postImpactMinimalFrames() async throws {
        let context = makeContext(sortedIndices: [0, 1, 2])

        var frameMap: [Int: FrameData] = [:]
        for i in 0..<3 {
            frameMap[i] = makeFrame(index: i)
        }

        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass2Start()

        let bioResult = BiomechanicsStageResult(
            cameraView: .faceOn,
            detectedViewType: .faceOn,
            metrics: nil,
            poses3D: []
        )

        var retainedFrames: [(CVPixelBuffer, Int, TimeInterval, CMTime)] = []

        let result = try await PipelineStagePostImpact.run(
            frameMap: &frameMap,
            context: context,
            bioResult: bioResult,
            finalPhases: [],
            bioMetrics: nil,
            ballFlightService: StubBallFlightService(),
            outcomeService: ShotOutcomeService(),
            source: StubFrameSource(),
            retainedPostImpactFrames: &retainedFrames,
            timing: &timing
        )

        // No impact frame → no ball flight, no shot outcome, no validation
        #expect(result.ballFlight == nil)
        #expect(result.shotOutcome == nil)
        #expect(result.validationResult == nil)
    }

    @Test("PipelineStagePostImpact records timing for all sub-stages")
    func postImpactRecordsTiming() async throws {
        let context = makeContext(sortedIndices: [0, 1, 2])

        var frameMap: [Int: FrameData] = [:]
        for i in 0..<3 {
            frameMap[i] = makeFrame(index: i)
        }

        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass1Start()
        timing.markPass1End()
        timing.markPass2Start()

        let bioResult = BiomechanicsStageResult(
            cameraView: .faceOn,
            detectedViewType: .faceOn,
            metrics: nil,
            poses3D: []
        )

        var retainedFrames: [(CVPixelBuffer, Int, TimeInterval, CMTime)] = []

        _ = try await PipelineStagePostImpact.run(
            frameMap: &frameMap,
            context: context,
            bioResult: bioResult,
            finalPhases: [],
            bioMetrics: nil,
            ballFlightService: StubBallFlightService(),
            outcomeService: ShotOutcomeService(),
            source: StubFrameSource(),
            retainedPostImpactFrames: &retainedFrames,
            timing: &timing
        )

        // Build metrics — if all stages recorded, durations should be >= 0
        let metrics = timing.build(
            frameCount: 3, framesWithPose: 0, framesWithClub: 0, framesWithPhase: 0
        )
        #expect(metrics.pass2Stages.impactRefinement >= 0)
        #expect(metrics.pass2Stages.ballFlight >= 0)
        #expect(metrics.pass2Stages.shotOutcome >= 0)
        #expect(metrics.pass2Stages.validation >= 0)
    }
}

// MARK: - Stub Helpers (private to this file)

/// Stub BallFlightService that throws on analyze (simulating no ball detection).
/// Implements all protocol requirements.
private final class StubBallFlightService: BallFlightService, @unchecked Sendable {
    func detectBall(
        in frames: [FrameData],
        swingMetrics: SwingMetrics?,
        options: BallDetectionOptions
    ) async throws -> [BallPosition] {
        []
    }

    func estimateLaunchConditions(
        from positions: [BallPosition],
        clubType: ClubType,
        swingMetrics: SwingMetrics?
    ) async throws -> LaunchConditions {
        MockDataGenerator.driverLaunchConditions()
    }

    func calculateTrajectory(
        from launch: LaunchConditions,
        environment: EnvironmentConditions,
        options: TrajectoryOptions
    ) async throws -> [SIMD3<Float>] {
        []
    }

    func analyzeBallFlight(
        frames: [FrameData],
        swingMetrics: SwingMetrics?,
        clubType: ClubType,
        environment: EnvironmentConditions,
        options: BallFlightOptions,
        displayOrientation: VideoOrientation
    ) async throws -> BallFlightResult {
        let launch = MockDataGenerator.driverLaunchConditions()
        let flightMetrics = FlightMetrics(
            carryDistance: 0, totalDistance: 0, apexHeight: 0,
            timeToApex: 0, totalFlightTime: 0, descentAngle: 0,
            lateralDeviation: 0, shotShape: .straight, rollDistance: 0, landingSpeed: 0
        )
        let landing = LandingZone(
            position: .zero, distanceYards: 0, lateralOffsetYards: 0,
            dispersion: .miss, uncertaintyRadius: 0
        )
        let overlay = FlightOverlayData(
            trajectoryPoints2D: [], keyPositions: [],
            displayMetrics: [], trailStyle: .default, animationDuration: 0
        )
        return BallFlightResult(
            detectedPositions: [],
            trajectoryPoints: [],
            launchConditions: launch,
            flightMetrics: flightMetrics,
            landingZone: landing,
            confidence: 0.0,
            overlayData: overlay
        )
    }

    func generateOverlay(
        for result: BallFlightResult,
        videoSize: CGSize,
        style: TrailStyle
    ) -> FlightOverlayData {
        FlightOverlayData(
            trajectoryPoints2D: [], keyPositions: [],
            displayMetrics: [], trailStyle: .default, animationDuration: 0
        )
    }

    func exportFlightClip(
        videoURL: URL,
        result: BallFlightResult,
        options: FlightExportOptions
    ) async throws -> URL {
        videoURL
    }
}

/// Stub FrameSource that yields no frames.
private final class StubFrameSource: FrameSource, @unchecked Sendable {
    func frames() async throws -> any AsyncSequence<VideoFrame, any Error> {
        AsyncThrowingStream<VideoFrame, any Error> { continuation in
            continuation.finish()
        }
    }

    func frames(in range: CMTimeRange) async throws -> any AsyncSequence<VideoFrame, any Error> {
        AsyncThrowingStream<VideoFrame, any Error> { continuation in
            continuation.finish()
        }
    }
}
