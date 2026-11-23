// MARK: - PipelineThermalDegradationTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Tests that the pipeline correctly degrades under thermal pressure:
// - .skip3DLifting: skips 3D pose lifting, keeps CNN phases + club trail
// - .minimal: skips 3D AND TCN refinement, CNN phases only
// - Progress callbacks still reach 1.0
// - Result is valid and Codable under all degradation levels

import CoreMedia
import CoreVideo
@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - PipelineThermalDegradationTests

@Suite("Pipeline Thermal Degradation")
struct PipelineThermalDegradationTests {
    // MARK: - Test Helpers

    /// Creates a mock pixel buffer for testing.
    private func createMockPixelBuffer(width: Int = 320, height: Int = 240) -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )
        return pixelBuffer!
    }

    /// Creates mock video frames for pipeline input.
    private func createMockVideoFrames(count: Int, frameRate: Double = 30.0) -> [VideoFrame] {
        (0 ..< count).map { index in
            let timestamp = CMTime(
                seconds: Double(index) / frameRate,
                preferredTimescale: 600
            )
            return VideoFrame(
                id: index,
                timestamp: timestamp,
                pixelBuffer: createMockPixelBuffer()
            )
        }
    }

    /// Creates a fully-mocked pipeline for thermal testing.
    /// Uses pose + phase mocks that return data, nil ball flight to keep it simple.
    private func createMockPipeline() -> SwingAnalysisPipeline {
        SwingAnalysisPipeline(
            poseService: MockPose2DService(),
            clubService: NilClubService(),
            ballFlightService: NilBallFlightService(),
            phaseService: MockSwingPhaseService(totalFrames: 60),
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
        )
    }

    /// Runs the pipeline with a thermal override and returns the result. With the 3D body asked
    /// for (`bodyIn3D`, off in the app since 18 Nov 2026): what heat takes away is the 3D body.
    private func runPipeline(
        thermalLevel: SwingAnalysisPipeline.ThermalDegradationLevel,
        frameCount: Int = 60,
        bodyIn3D: Bool = true
    ) async throws -> SwingAnalysisResult {
        let pipeline = createMockPipeline()
        let source = ThermalMockFrameSource(frames: createMockVideoFrames(count: frameCount))

        return try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            displayOrientation: .portrait,
            completionConfig: .disabled,
            thermalLevelOverride: thermalLevel,
            bodyIn3D: bodyIn3D
        )
    }

    // MARK: - Full Pipeline (.none) Baseline

    @Test("Full pipeline (.none) produces frames with phase detections")
    func fullPipelineBaseline() async throws {
        let result = try await runPipeline(thermalLevel: .none)

        #expect(!result.frames.isEmpty, "Full pipeline should produce frames")

        let phasedFrames = result.frames.values.filter { $0.phase != nil }
        #expect(!phasedFrames.isEmpty, "Full pipeline should have phase detections")
    }

    // MARK: - Serious Thermal (.skip3DLifting)

    @Test("Serious thermal skips 3D lifting but keeps phases")
    func seriousThermalSkips3D() async throws {
        let result = try await runPipeline(thermalLevel: .skip3DLifting)

        #expect(!result.frames.isEmpty, "Serious thermal should still produce frames")

        // Phase detections should still work (CNN runs in Pass 1)
        let phasedFrames = result.frames.values.filter { $0.phase != nil }
        #expect(!phasedFrames.isEmpty, "Phase detections should work under serious thermal")

        // 3D keypoints should be nil (skipped)
        let framesWithPose3D = result.frames.values.filter { $0.pose3D != nil }
        #expect(framesWithPose3D.isEmpty, "3D pose should be skipped under serious thermal")
    }

    @Test("Serious thermal reports THERMAL_SKIP_3D error")
    func seriousThermalErrorCode() async throws {
        let result = try await runPipeline(thermalLevel: .skip3DLifting)

        #expect(result.error != nil, "Should report an error when 3D is skipped")
        #expect(
            result.error?.code == "THERMAL_SKIP_3D",
            "Error code should be THERMAL_SKIP_3D, got: \(result.error?.code ?? "nil")"
        )
    }

    // MARK: - Critical Thermal (.minimal)

    @Test("Critical thermal skips TCN and 3D — CNN phases only")
    func criticalThermalMinimalOutput() async throws {
        let result = try await runPipeline(thermalLevel: .minimal)

        #expect(!result.frames.isEmpty, "Critical thermal should still produce frames")

        // CNN phase detections still run in Pass 1
        let phasedFrames = result.frames.values.filter { $0.phase != nil }
        #expect(!phasedFrames.isEmpty, "CNN phase detections should work under critical thermal")

        // 3D should be nil
        let framesWithPose3D = result.frames.values.filter { $0.pose3D != nil }
        #expect(framesWithPose3D.isEmpty, "3D pose should be skipped under critical thermal")
    }

    @Test("Critical thermal result is Codable (round-trip)")
    func criticalThermalCodable() async throws {
        let result = try await runPipeline(thermalLevel: .minimal)

        let encoder = JSONEncoder()
        let data = try encoder.encode(result)
        #expect(data.count > 0, "Encoded result should have data")

        let decoder = JSONDecoder()
        let decoded = try decoder.decode(SwingAnalysisResult.self, from: data)
        #expect(decoded.frames.count == result.frames.count, "Frame count should survive round-trip")
    }

    // MARK: - Progress Callback

    @Test("Progress reaches 1.0 under serious thermal")
    func progressReaches1_0SeriousThermal() async throws {
        let pipeline = createMockPipeline()
        let source = ThermalMockFrameSource(frames: createMockVideoFrames(count: 60))

        let progressActor = ProgressCollector()

        _ = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            displayOrientation: .portrait,
            completionConfig: .disabled,
            thermalLevelOverride: .skip3DLifting,
            onProgress: { value in
                Task { await progressActor.record(value) }
            }
        )

        // Allow fire-and-forget Task callbacks to drain
        try await Task.sleep(for: .milliseconds(200))
        let values = await progressActor.values
        #expect(!values.isEmpty, "Should have received progress callbacks")

        let maxProgress = values.max() ?? 0
        #expect(maxProgress >= 0.99, "Progress should reach 1.0 under serious thermal, got \(maxProgress)")
    }

    @Test("Progress reaches 1.0 under critical thermal")
    func progressReaches1_0CriticalThermal() async throws {
        let pipeline = createMockPipeline()
        let source = ThermalMockFrameSource(frames: createMockVideoFrames(count: 60))

        let progressActor = ProgressCollector()

        _ = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            displayOrientation: .portrait,
            completionConfig: .disabled,
            thermalLevelOverride: .minimal,
            onProgress: { value in
                Task { await progressActor.record(value) }
            }
        )

        // Allow fire-and-forget Task callbacks to drain
        try await Task.sleep(for: .milliseconds(200))
        let values = await progressActor.values
        #expect(!values.isEmpty, "Should have received progress callbacks")

        let maxProgress = values.max() ?? 0
        #expect(maxProgress >= 0.99, "Progress should reach 1.0 under critical thermal, got \(maxProgress)")
    }

    // MARK: - Not asked for

    @Test("Without bodyIn3D the 3D body is not run, and that is not an error")
    func bodyNotAskedFor() async throws {
        let result = try await runPipeline(thermalLevel: .none, bodyIn3D: false)
        #expect(!result.frames.isEmpty)
        #expect(result.frames.values.allSatisfy { $0.pose3D == nil }, "no 3D body")
        #expect(result.error?.code != "THERMAL_SKIP_3D" && result.error?.code != "POSE3D_FAILED")
        #expect(result.metrics?.has3DMetrics != true, "no body measurements")
    }

    // MARK: - Degradation Ordering

    @Test("Higher thermal level produces fewer 3D frames")
    func degradationOrdering() async throws {
        let fullResult = try await runPipeline(thermalLevel: .none)
        let seriousResult = try await runPipeline(thermalLevel: .skip3DLifting)
        let criticalResult = try await runPipeline(thermalLevel: .minimal)

        let full3D = fullResult.frames.values.filter { $0.pose3D != nil }.count
        let serious3D = seriousResult.frames.values.filter { $0.pose3D != nil }.count
        let critical3D = criticalResult.frames.values.filter { $0.pose3D != nil }.count

        #expect(serious3D <= full3D, "Serious should have <= 3D frames than full (\(serious3D) vs \(full3D))")
        #expect(critical3D <= serious3D, "Critical should have <= 3D frames than serious")
        #expect(critical3D == 0, "Critical should have zero 3D frames")
    }
}

// MARK: - ProgressCollector

/// Actor to safely collect progress values from the @Sendable callback.
private actor ProgressCollector {
    private(set) var values: [Double] = []

    func record(_ value: Double) {
        values.append(value)
    }
}

// MARK: - Test-Local Mock Infrastructure

/// A FrameSource that yields a configurable list of VideoFrames.
private final class ThermalMockFrameSource: FrameSource, @unchecked Sendable {
    private let videoFrames: [VideoFrame]

    init(frames: [VideoFrame] = []) {
        self.videoFrames = frames
    }

    func frames() async throws -> any AsyncSequence<VideoFrame, any Error> {
        AsyncThrowingStream<VideoFrame, any Error> { continuation in
            for frame in self.videoFrames {
                continuation.yield(frame)
            }
            continuation.finish()
        }
    }

    func frames(in range: CMTimeRange) async throws -> any AsyncSequence<VideoFrame, any Error> {
        let filtered = videoFrames.filter { frame in
            let time = frame.timestamp
            return CMTimeCompare(time, range.start) >= 0
                && CMTimeCompare(time, CMTimeAdd(range.start, range.duration)) <= 0
        }
        return AsyncThrowingStream<VideoFrame, any Error> { continuation in
            for frame in filtered {
                continuation.yield(frame)
            }
            continuation.finish()
        }
    }
}

/// A ClubDetectionService that returns no detections (throws).
private final class NilClubService: ClubDetectionService, Sendable {
    let confidenceThreshold: Float = 0.25

    func prewarm() async throws {}

    func detectClub(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> ClubDetection {
        throw NSError(domain: "NilClub", code: 0, userInfo: [NSLocalizedDescriptionKey: "No club (mock)"])
    }

    func detectClubs(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation
    ) async throws -> [ClubDetection] {
        throw NSError(domain: "NilClub", code: 0, userInfo: [NSLocalizedDescriptionKey: "No club (mock)"])
    }
}

/// A BallFlightService that returns minimal results (no ball flight detected).
private final class NilBallFlightService: BallFlightService, Sendable {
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
        let metrics = FlightMetrics(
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
            flightMetrics: metrics,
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
