// MARK: - PipelineQualityTierTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Tests for AnalysisQualityTier computation.
// Verifies that each degradation scenario maps to the correct tier.

import CoreMedia
@testable import FlushedGolfCore
import Foundation
import simd
import Testing

// MARK: - PipelineQualityTierTests

@Suite("Pipeline Quality Tiers")
struct PipelineQualityTierTests {
    // MARK: - Helpers

    /// Creates a FrameData with specified components present.
    private func makeFrameData(
        index: Int,
        withPose: Bool = false,
        withClub: Bool = false,
        withPhase: Bool = false,
        withPose3D: Bool = false
    ) -> FrameData {
        var fd = FrameData(
            frameIndex: index,
            timestamp: TimeInterval(index) / 30.0,
            presentationTime: CMTime(value: CMTimeValue(index), timescale: 30),
            pixelBuffer: nil,
            frameRate: 30.0
        )

        if withPhase {
            fd.phase = SwingPhaseDetection(
                frameIndex: index,
                timestamp: TimeInterval(index) / 30.0,
                phase: .address,
                confidence: 0.85,
                boundingBox: nil,
                allConfidences: [.address: 0.85]
            )
        }

        if withPose {
            fd.pose = FrameKeypoints(
                frameId: UUID(),
                frameIndex: index,
                timestamp: TimeInterval(index) / 30.0,
                keypoints: (0 ..< 17).map { _ in Keypoint2D(x: 0.5, y: 0.5, confidence: 0.8) },
                boundingBox: NormalizedRect(x: 0.2, y: 0.1, width: 0.4, height: 0.8)
            )
        }

        if withPose3D {
            let joints = (0 ..< 17).map { _ in
                Joint3D(position: SIMD3<Float>(0, 0, 2), confidence: 0.8)
            }
            fd.pose3D = FrameKeypoints3D(
                keypoints2DId: UUID(),
                frameIndex: index,
                timestamp: TimeInterval(index) / 30.0,
                joints: joints,
                rootPosition: SIMD3<Float>(0, 0, 2),
                rootOrientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
                reconstructionConfidence: 0.9,
                isTemporallySmoothed: false,
                temporalWindowSize: 1
            )
        }

        return fd
    }

    /// Creates a SwingAnalysisResult from frame data and optional metrics.
    private func makeResult(
        frames: [Int: FrameData],
        metrics: SwingMetrics? = nil
    ) -> SwingAnalysisResult {
        SwingAnalysisResult(
            frames: frames,
            metrics: metrics
        )
    }

    // MARK: - Tier Classification Tests

    @Test("Full pipeline with 3D metrics → .full3D")
    func full3DTier() {
        let frames: [Int: FrameData] = [
            0: makeFrameData(index: 0, withPose: true, withPhase: true, withPose3D: true),
            1: makeFrameData(index: 1, withPose: true, withPhase: true, withPose3D: true),
        ]

        let metrics = MockBiomechanicsService().computeMetrics(frames: Array(frames.values))
        let result = makeResult(frames: frames, metrics: metrics)

        #expect(result.qualityTier == .full3D, "Full pipeline with 3D metrics should be .full3D")
    }

    @Test("3D poses but nil metrics → .partial3D")
    func partial3DTier() {
        let frames: [Int: FrameData] = [
            0: makeFrameData(index: 0, withPose: true, withPhase: true, withPose3D: true),
            1: makeFrameData(index: 1, withPose: true, withPhase: true, withPose3D: true),
        ]

        let result = makeResult(frames: frames, metrics: nil)

        #expect(result.qualityTier == .partial3D, "3D poses without metrics should be .partial3D")
    }

    @Test("2D poses + phases but no 3D → .twoDOnly")
    func twoDOnlyTier() {
        let frames: [Int: FrameData] = [
            0: makeFrameData(index: 0, withPose: true, withPhase: true),
            1: makeFrameData(index: 1, withPose: true, withPhase: true),
        ]

        let result = makeResult(frames: frames)

        #expect(result.qualityTier == .twoDOnly, "2D poses + phases without 3D should be .twoDOnly")
    }

    @Test("Only phases (no poses, no 3D) → .phasesOnly")
    func phasesOnlyTier() {
        let frames: [Int: FrameData] = [
            0: makeFrameData(index: 0, withPhase: true),
            1: makeFrameData(index: 1, withPhase: true),
        ]

        let result = makeResult(frames: frames)

        #expect(result.qualityTier == .phasesOnly, "Phases only should be .phasesOnly")
    }

    @Test("Empty frames → .minimal")
    func minimalEmptyTier() {
        let result = makeResult(frames: [:])

        #expect(result.qualityTier == .minimal, "Empty frames should be .minimal")
    }

    @Test("Frames with no detections → .minimal")
    func minimalNoDetectionsTier() {
        let frames: [Int: FrameData] = [
            0: makeFrameData(index: 0),
            1: makeFrameData(index: 1),
        ]

        let result = makeResult(frames: frames)

        #expect(result.qualityTier == .minimal, "Frames with no detections should be .minimal")
    }

    // MARK: - Tier Ordering

    @Test("Quality tiers are correctly ordered")
    func tierOrdering() {
        #expect(AnalysisQualityTier.minimal < .phasesOnly)
        #expect(AnalysisQualityTier.phasesOnly < .twoDOnly)
        #expect(AnalysisQualityTier.twoDOnly < .partial3D)
        #expect(AnalysisQualityTier.partial3D < .full3D)
    }

    // MARK: - Codable

    @Test("AnalysisQualityTier is Codable")
    func tierCodable() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for tier in [
            AnalysisQualityTier.full3D,
            .partial3D,
            .twoDOnly,
            .phasesOnly,
            .minimal,
        ] {
            let data = try encoder.encode(tier)
            let decoded = try decoder.decode(AnalysisQualityTier.self, from: data)
            #expect(decoded == tier, "\(tier) should survive JSON round-trip")
        }
    }

    // MARK: - Integration with Thermal Degradation

    @Test("Thermal serious pipeline result → .twoDOnly")
    func thermalSeriousProducesTwoDOnly() async throws {
        let pipeline = SwingAnalysisPipeline(
            poseService: MockPose2DService(),
            clubService: TierTestNilClubService(),
            ballFlightService: TierTestNilBallFlightService(),
            phaseService: MockSwingPhaseService(totalFrames: 60),
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
        )

        let frames = (0 ..< 60).map { i in
            VideoFrame(
                id: i,
                timestamp: CMTime(seconds: Double(i) / 30.0, preferredTimescale: 600),
                pixelBuffer: createMockPixelBuffer()
            )
        }
        let source = TierTestFrameSource(frames: frames)

        let result = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            displayOrientation: .portrait,
            completionConfig: .disabled,
            thermalLevelOverride: .skip3DLifting
        )

        #expect(
            result.qualityTier <= .twoDOnly,
            "Thermal serious should produce .twoDOnly or lower, got \(result.qualityTier)"
        )
    }

    // MARK: - Helpers

    private func createMockPixelBuffer() -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 320, 240, kCVPixelFormatType_32BGRA, nil, &pb)
        return pb!
    }
}

// MARK: - Test-Local Mocks

private final class TierTestFrameSource: FrameSource, @unchecked Sendable {
    private let videoFrames: [VideoFrame]
    init(frames: [VideoFrame]) { self.videoFrames = frames }

    func frames() async throws -> any AsyncSequence<VideoFrame, any Error> {
        AsyncThrowingStream<VideoFrame, any Error> { c in
            for f in self.videoFrames { c.yield(f) }
            c.finish()
        }
    }

    func frames(in range: CMTimeRange) async throws -> any AsyncSequence<VideoFrame, any Error> {
        try await frames()
    }
}

private final class TierTestNilClubService: ClubDetectionService, Sendable {
    let confidenceThreshold: Float = 0.25
    func prewarm() async throws {}
    func detectClub(in: CVPixelBuffer, frameIndex: Int, timestamp: TimeInterval, displayOrientation: VideoOrientation) async throws -> ClubDetection {
        throw NSError(domain: "test", code: 0)
    }
    func detectClubs(in: [(SendablePixelBuffer, Int, TimeInterval)], displayOrientation: VideoOrientation) async throws -> [ClubDetection] {
        throw NSError(domain: "test", code: 0)
    }
}

private final class TierTestNilBallFlightService: BallFlightService, Sendable {
    func detectBall(in: [FrameData], swingMetrics: SwingMetrics?, options: BallDetectionOptions) async throws -> [BallPosition] { [] }
    func estimateLaunchConditions(from: [BallPosition], clubType: ClubType, swingMetrics: SwingMetrics?) async throws -> LaunchConditions { MockDataGenerator.driverLaunchConditions() }
    func calculateTrajectory(from: LaunchConditions, environment: EnvironmentConditions, options: TrajectoryOptions) async throws -> [SIMD3<Float>] { [] }
    func analyzeBallFlight(frames: [FrameData], swingMetrics: SwingMetrics?, clubType: ClubType, environment: EnvironmentConditions, options: BallFlightOptions, displayOrientation: VideoOrientation) async throws -> BallFlightResult {
        BallFlightResult(
            detectedPositions: [], trajectoryPoints: [],
            launchConditions: MockDataGenerator.driverLaunchConditions(),
            flightMetrics: FlightMetrics(carryDistance: 0, totalDistance: 0, apexHeight: 0, timeToApex: 0, totalFlightTime: 0, descentAngle: 0, lateralDeviation: 0, shotShape: .straight, rollDistance: 0, landingSpeed: 0),
            landingZone: LandingZone(position: .zero, distanceYards: 0, lateralOffsetYards: 0, dispersion: .miss, uncertaintyRadius: 0),
            confidence: 0.0,
            overlayData: FlightOverlayData(trajectoryPoints2D: [], keyPositions: [], displayMetrics: [], trailStyle: .default, animationDuration: 0)
        )
    }
    func generateOverlay(for: BallFlightResult, videoSize: CGSize, style: TrailStyle) -> FlightOverlayData {
        FlightOverlayData(trajectoryPoints2D: [], keyPositions: [], displayMetrics: [], trailStyle: .default, animationDuration: 0)
    }
    func exportFlightClip(videoURL: URL, result: BallFlightResult, options: FlightExportOptions) async throws -> URL { videoURL }
}
