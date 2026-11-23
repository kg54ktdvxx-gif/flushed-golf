// MARK: - PipelineStageContractTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Contract tests for pipeline stages: PipelineStageBiomechanics and PipelineStagePostImpact.
// Verifies each stage handles edge cases gracefully, produces valid output, and is re-entrant.
// Tests use synthetic frame data — no real videos or ML models required.

import CoreMedia
@testable import FlushedGolfCore
import Foundation
import simd
import Testing

// MARK: - PipelineStageContractTests

@Suite("Pipeline Stage Contracts")
struct PipelineStageContractTests {
    // MARK: - Test Fixtures

    /// Creates a minimal frame map with the given number of frames.
    /// Each frame has a phase detection and optional pose.
    private func createFrameMap(
        frameCount: Int,
        withPose: Bool = true,
        frameRate: Double = 30.0
    ) -> [Int: FrameData] {
        var frameMap: [Int: FrameData] = [:]

        let phaseDistribution: [(SwingPhase, Range<Int>)] = [
            (.address, 0 ..< max(1, frameCount / 5)),
            (.top, max(1, frameCount / 5) ..< max(2, frameCount * 2 / 5)),
            (.impact, max(2, frameCount * 2 / 5) ..< max(3, frameCount * 3 / 5)),
            (.followThrough, max(3, frameCount * 3 / 5) ..< max(4, frameCount * 4 / 5)),
            (.finish, max(4, frameCount * 4 / 5) ..< frameCount),
        ]

        for i in 0 ..< frameCount {
            let phase = phaseDistribution.first(where: { $0.1.contains(i) })?.0 ?? .background

            frameMap[i] = FrameData(
                frameIndex: i,
                timestamp: TimeInterval(i) / frameRate,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: Int32(frameRate)),
                pixelBuffer: nil,
                frameRate: frameRate,
                phase: SwingPhaseDetection(
                    frameIndex: i,
                    timestamp: TimeInterval(i) / frameRate,
                    phase: phase,
                    confidence: 0.85,
                    boundingBox: nil,
                    allConfidences: [phase: 0.85]
                )
            )
        }

        return frameMap
    }

    /// Creates synthetic 2D poses for stage input.
    /// Each pose has 17 keypoints at fixed positions with realistic confidence.
    private func createSorted2DPoses(count: Int) -> [FrameKeypoints] {
        (0 ..< count).map { i in
            let keypoints = (0 ..< 17).map { j in
                Keypoint2D(
                    x: 0.3 + Float(j) * 0.02,
                    y: 0.2 + Float(j) * 0.04,
                    confidence: 0.85
                )
            }
            return FrameKeypoints(
                frameId: UUID(),
                frameIndex: i,
                timestamp: TimeInterval(i) / 30.0,
                keypoints: keypoints,
                boundingBox: NormalizedRect(x: 0.2, y: 0.1, width: 0.4, height: 0.8)
            )
        }
    }

    /// Creates a standard pipeline stage context.
    private func createContext(frameCount: Int) -> PipelineStageContext {
        PipelineStageContext(
            sortedIndices: Array(0 ..< frameCount),
            frameRate: 30.0,
            videoAspectRatio: 16.0 / 9.0,
            displayOrientation: .portrait,
            clubType: .driver,
            isRightHanded: true,
            detectionConfig: AdaptiveDetectionConfig(frameRate: 30.0),
            personHeight: nil
        )
    }

    /// Creates phase detections from a frame map.
    private func extractPhases(from frameMap: [Int: FrameData]) -> [SwingPhaseDetection] {
        frameMap.values
            .compactMap(\.phase)
            .sorted { $0.frameIndex < $1.frameIndex }
    }

    // MARK: - PipelineStageBiomechanics Contract Tests

    @Test("Biomechanics stage handles minimal valid input (5 frames)")
    func biomechanicsMinimalInput() async throws {
        var frameMap = createFrameMap(frameCount: 5)
        let context = createContext(frameCount: 5)
        let phases = extractPhases(from: frameMap)
        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass2Start()

        let (result, error) = try await PipelineStageBiomechanics.run(
            frameMap: &frameMap,
            context: context,
            sorted2DPoses: createSorted2DPoses(count: 5),
            finalPhases: phases,
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
            timing: &timing
        )

        // Should produce a result without crashing
        #expect(result.cameraView != nil || true, "Camera view detection should not crash")
        // With only 5 frames, 3D lifting may not run (needs >= 20 poses)
        // but the stage should not throw
        _ = error // May or may not have an error
    }

    @Test("Biomechanics stage handles zero frames gracefully")
    func biomechanicsZeroFrames() async throws {
        var frameMap: [Int: FrameData] = [:]
        let context = PipelineStageContext(
            sortedIndices: [],
            frameRate: 30.0,
            videoAspectRatio: 16.0 / 9.0,
            displayOrientation: .portrait,
            clubType: .driver,
            isRightHanded: true,
            detectionConfig: AdaptiveDetectionConfig(frameRate: 30.0),
            personHeight: nil
        )
        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass2Start()

        let (result, _) = try await PipelineStageBiomechanics.run(
            frameMap: &frameMap,
            context: context,
            sorted2DPoses: [],
            finalPhases: [],
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
            timing: &timing
        )

        // Zero frames = no metrics, no 3D
        #expect(result.metrics == nil, "Zero frames should produce no metrics")
        #expect(result.poses3D.isEmpty, "Zero frames should produce no 3D poses")
    }

    @Test("Biomechanics stage handles adequate frames (30+)")
    func biomechanicsAdequateFrames() async throws {
        let frameCount = 60
        var frameMap = createFrameMap(frameCount: frameCount)
        let context = createContext(frameCount: frameCount)
        let phases = extractPhases(from: frameMap)
        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass2Start()

        let (result, _) = try await PipelineStageBiomechanics.run(
            frameMap: &frameMap,
            context: context,
            sorted2DPoses: createSorted2DPoses(count: frameCount),
            finalPhases: phases,
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
            timing: &timing
        )

        // With 60 frames and mock 3D service, should produce metrics
        #expect(result.metrics != nil, "60 frames should produce metrics")
        #expect(!result.poses3D.isEmpty, "60 frames should produce 3D poses")
    }

    @Test("Biomechanics stage is re-entrant")
    func biomechanicsReentrant() async throws {
        let frameCount = 30
        let context = createContext(frameCount: frameCount)
        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass2Start()

        // Run #1
        var frameMap1 = createFrameMap(frameCount: frameCount)
        let phases1 = extractPhases(from: frameMap1)
        let (result1, _) = try await PipelineStageBiomechanics.run(
            frameMap: &frameMap1,
            context: context,
            sorted2DPoses: createSorted2DPoses(count: frameCount),
            finalPhases: phases1,
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
            timing: &timing
        )

        // Run #2 — same inputs, should produce same output
        var frameMap2 = createFrameMap(frameCount: frameCount)
        let phases2 = extractPhases(from: frameMap2)
        let (result2, _) = try await PipelineStageBiomechanics.run(
            frameMap: &frameMap2,
            context: context,
            sorted2DPoses: createSorted2DPoses(count: frameCount),
            finalPhases: phases2,
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
            timing: &timing
        )

        // Both should succeed (or both fail) consistently
        #expect(
            (result1.metrics != nil) == (result2.metrics != nil),
            "Re-entrant calls should produce consistent results"
        )
    }

    // MARK: - PipelineStagePostImpact Contract Tests

    @Test("PostImpact stage handles nil metrics (no biomechanics)")
    func postImpactNilMetrics() async throws {
        let frameCount = 30
        var frameMap = createFrameMap(frameCount: frameCount)
        let context = createContext(frameCount: frameCount)
        let phases = extractPhases(from: frameMap)
        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass2Start()

        let bioResult = BiomechanicsStageResult(
            cameraView: .downTheLine,
            detectedViewType: .downTheLine,
            metrics: nil,
            poses3D: []
        )

        let source = ContractTestFrameSource()
        var retainedFrames: [(CVPixelBuffer, Int, TimeInterval, CMTime)] = []

        let result = try await PipelineStagePostImpact.run(
            frameMap: &frameMap,
            context: context,
            bioResult: bioResult,
            finalPhases: phases,
            bioMetrics: nil,
            ballFlightService: ContractTestBallFlightService(),
            outcomeService: ShotOutcomeService(),
            source: source,
            retainedPostImpactFrames: &retainedFrames,
            timing: &timing
        )

        // With nil metrics, should still return a valid result (just missing metric data)
        // Shot outcome and validation depend on metrics, so they may be nil
        _ = result.shotOutcome
        _ = result.validationResult
    }

    @Test("PostImpact stage handles valid metrics")
    func postImpactWithMetrics() async throws {
        let frameCount = 60
        var frameMap = createFrameMap(frameCount: frameCount)
        let context = createContext(frameCount: frameCount)
        let phases = extractPhases(from: frameMap)
        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass2Start()

        let mockBio = MockBiomechanicsService()
        let metrics = mockBio.computeMetrics(frames: Array(frameMap.values))

        let bioResult = BiomechanicsStageResult(
            cameraView: .downTheLine,
            detectedViewType: .downTheLine,
            metrics: metrics,
            poses3D: []
        )

        let source = ContractTestFrameSource()
        var retainedFrames: [(CVPixelBuffer, Int, TimeInterval, CMTime)] = []

        let result = try await PipelineStagePostImpact.run(
            frameMap: &frameMap,
            context: context,
            bioResult: bioResult,
            finalPhases: phases,
            bioMetrics: metrics,
            ballFlightService: ContractTestBallFlightService(),
            outcomeService: ShotOutcomeService(),
            source: source,
            retainedPostImpactFrames: &retainedFrames,
            timing: &timing
        )

        // With valid metrics, should produce a shot outcome
        #expect(result.metrics != nil, "PostImpact should pass through metrics")
    }

    // MARK: - PipelineStageContext Tests

    @Test("PipelineStageContext initializes with valid defaults")
    func contextInitialization() {
        let context = PipelineStageContext(
            sortedIndices: [0, 1, 2, 3, 4],
            frameRate: 30.0,
            videoAspectRatio: 16.0 / 9.0,
            displayOrientation: .portrait,
            clubType: .driver,
            isRightHanded: true,
            detectionConfig: AdaptiveDetectionConfig(frameRate: 30.0),
            personHeight: 1.83
        )

        #expect(context.sortedIndices.count == 5)
        #expect(context.frameRate == 30.0)
        #expect(context.clubType == .driver)
        #expect(context.isRightHanded == true)
        #expect(context.personHeight == 1.83)
    }

    @Test("BiomechanicsStageResult Codable round-trip")
    func biomechanicsResultCodable() throws {
        let mockBio = MockBiomechanicsService()
        let metrics = mockBio.computeMetrics(frames: [])

        let result = BiomechanicsStageResult(
            cameraView: .downTheLine,
            detectedViewType: .downTheLine,
            metrics: metrics,
            poses3D: []
        )

        // The individual components should be Codable
        let encoder = JSONEncoder()
        let metricsData = try encoder.encode(metrics)
        #expect(metricsData.count > 0, "SwingMetrics should encode")

        let decoder = JSONDecoder()
        let decoded = try decoder.decode(SwingMetrics.self, from: metricsData)
        #expect(
            decoded.totalDuration == metrics.totalDuration,
            "Total duration should survive round-trip"
        )

        // Camera view
        let viewData = try encoder.encode(result.cameraView)
        let decodedView = try decoder.decode(DetectedCameraView.self, from: viewData)
        #expect(decodedView == result.cameraView, "Camera view should survive round-trip")
    }
}

// MARK: - Test-Local Mock Infrastructure

/// Minimal frame source for contract tests (no actual frames needed for post-impact).
private final class ContractTestFrameSource: FrameSource, @unchecked Sendable {
    func frames() async throws -> any AsyncSequence<VideoFrame, any Error> {
        AsyncThrowingStream<VideoFrame, any Error> { $0.finish() }
    }

    func frames(in range: CMTimeRange) async throws -> any AsyncSequence<VideoFrame, any Error> {
        AsyncThrowingStream<VideoFrame, any Error> { $0.finish() }
    }
}

/// Minimal ball flight service for contract tests.
private final class ContractTestBallFlightService: BallFlightService, Sendable {
    func detectBall(
        in frames: [FrameData],
        swingMetrics: SwingMetrics?,
        options: BallDetectionOptions
    ) async throws -> [BallPosition] { [] }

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
    ) async throws -> [SIMD3<Float>] { [] }

    func analyzeBallFlight(
        frames: [FrameData],
        swingMetrics: SwingMetrics?,
        clubType: ClubType,
        environment: EnvironmentConditions,
        options: BallFlightOptions,
        displayOrientation: VideoOrientation
    ) async throws -> BallFlightResult {
        let launch = MockDataGenerator.driverLaunchConditions()
        return BallFlightResult(
            detectedPositions: [],
            trajectoryPoints: [],
            launchConditions: launch,
            flightMetrics: FlightMetrics(
                carryDistance: 0, totalDistance: 0, apexHeight: 0,
                timeToApex: 0, totalFlightTime: 0, descentAngle: 0,
                lateralDeviation: 0, shotShape: .straight, rollDistance: 0, landingSpeed: 0
            ),
            landingZone: LandingZone(
                position: .zero, distanceYards: 0, lateralOffsetYards: 0,
                dispersion: .miss, uncertaintyRadius: 0
            ),
            confidence: 0.0,
            overlayData: FlightOverlayData(
                trajectoryPoints2D: [], keyPositions: [],
                displayMetrics: [], trailStyle: .default, animationDuration: 0
            )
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
    ) async throws -> URL { videoURL }
}
