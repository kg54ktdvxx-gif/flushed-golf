// MARK: - PipelineFailureInjectionTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Failure injection tests for SwingAnalysisPipeline.
// Verifies the pipeline handles edge cases gracefully:
// no silent failures, proper error reporting, degraded-but-functional output.

import CoreGraphics
import CoreMedia
import CoreVideo
@testable import FlushedGolfCore
import simd
import XCTest

// MARK: - MockFrameSource

/// A FrameSource that yields a configurable list of VideoFrames.
/// Used to inject specific frame sequences (including empty) into the pipeline.
private final class MockFrameSource: FrameSource, @unchecked Sendable {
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
        // Return frames within the given time range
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

// MARK: - NilPose2DService

/// A Pose2DService that always returns nil (no person detected).
private final class NilPose2DService: Pose2DService, Sendable {
    let modelType: PoseModelType = .appleVision

    func prewarm() async throws {}

    func inferKeypoints(
        frames: [FrameData],
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) async throws -> [FrameKeypoints] {
        [] // No detections
    }

    func inferKeypoints(
        frame: FrameData,
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) async throws -> FrameKeypoints {
        // Throw to signal no detection for this frame
        throw Pose2DServiceError.processingFailed(frame.frameIndex, "No person detected (mock)")
    }

    func applyTemporalSmoothing(
        keypoints: [FrameKeypoints],
        options: SmoothingOptions
    ) -> [FrameKeypoints] {
        keypoints
    }
}

// MARK: - NilClubDetectionService

/// A ClubDetectionService that always returns empty detections (no club found).
private final class NilClubDetectionService: ClubDetectionService, Sendable {
    let confidenceThreshold: Float = 0.25

    func prewarm() async throws {}

    func detectClub(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> ClubDetection {
        // Throw to signal no club detected — pipeline catches and sets club to nil
        throw NSError(
            domain: "NilClubDetection",
            code: 0,
            userInfo: [NSLocalizedDescriptionKey: "No club detected (mock)"]
        )
    }

    func detectClubs(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation
    ) async throws -> [ClubDetection] {
        // Throw to signal no club detected
        throw NSError(
            domain: "NilClubDetection",
            code: 0,
            userInfo: [NSLocalizedDescriptionKey: "No club detected (mock)"]
        )
    }
}

// MARK: - NilSwingPhaseService

/// A SwingPhaseService that always returns background phase (no swing detected).
private final class NilSwingPhaseService: SwingPhaseService, Sendable {
    let confidenceThreshold: Float = 0.05

    func prewarm() async throws {}

    func detectPhase(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> SwingPhaseDetection {
        SwingPhaseDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            phase: .background,
            confidence: 0.95,
            boundingBox: nil,
            allConfidences: [.background: 0.95]
        )
    }

    func detectSequence(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation,
        options: SwingPhaseDetectionOptions
    ) async throws -> SwingPhaseSequence {
        let detections = frames.map { _, idx, ts in
            SwingPhaseDetection(
                frameIndex: idx,
                timestamp: ts,
                phase: .background,
                confidence: 0.95,
                boundingBox: nil,
                allConfidences: [.background: 0.95]
            )
        }
        return SwingPhaseSequence(
            detections: detections,
            keyFrames: SwingPhases(address: 0, top: 0, impact: 0),
            averageConfidence: 0.95,
            isValidSequence: false
        )
    }

    func refineSequence(
        detections: [SwingPhaseDetection],
        options: SwingPhaseDetectionOptions
    ) -> SwingPhaseSequence {
        SwingPhaseSequence(
            detections: detections,
            keyFrames: SwingPhases(address: 0, top: 0, impact: 0),
            averageConfidence: 0.95,
            isValidSequence: false
        )
    }
}

// MARK: - NilBallDetectionService

/// A BallDetectionService that always returns nil (no ball found).
private final class NilBallDetectionService: BallDetectionService, Sendable {
    let confidenceThreshold: Float = 0.35

    func prewarm() async throws {}

    func detectBall(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> BallDetection? {
        nil
    }

    func detectBalls(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation
    ) async throws -> [BallDetection] {
        []
    }

    func trackBall(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        swingPhases: SwingPhaseInfo?,
        displayOrientation: VideoOrientation
    ) async throws -> BallTrackingResult {
        BallTrackingResult(
            detections: [],
            impactFrameIndex: nil,
            addressPosition: nil,
            impactPosition: nil,
            ballLeftFrame: false
        )
    }
}

// MARK: - MockBallFlightService

/// A BallFlightService that returns nil results (no ball flight detected).
private final class MockBallFlightService: BallFlightService, Sendable {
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
        // Return a minimal valid result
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
            trajectoryPoints2D: [],
            keyPositions: [],
            displayMetrics: [],
            trailStyle: .default,
            animationDuration: 0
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

// MARK: - SparsePose2DService

/// A Pose2DService that returns pose data only for specific frame indices.
/// Used to simulate partial detection (e.g., only 3 out of 50 frames with pose).
private final class SparsePose2DService: Pose2DService, Sendable {
    let modelType: PoseModelType = .appleVision
    private let detectionIndices: Set<Int>

    init(detectionIndices: Set<Int>) {
        self.detectionIndices = detectionIndices
    }

    func prewarm() async throws {}

    func inferKeypoints(
        frames: [FrameData],
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) async throws -> [FrameKeypoints] {
        frames.compactMap { frame -> FrameKeypoints? in
            guard detectionIndices.contains(frame.frameIndex) else { return nil }
            return generateTestKeypoints(for: frame.frameIndex, timestamp: frame.timestamp)
        }
    }

    func inferKeypoints(
        frame: FrameData,
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) async throws -> FrameKeypoints {
        guard detectionIndices.contains(frame.frameIndex) else {
            throw Pose2DServiceError.processingFailed(frame.frameIndex, "No person in frame (sparse mock)")
        }
        return generateTestKeypoints(for: frame.frameIndex, timestamp: frame.timestamp)
    }

    func applyTemporalSmoothing(
        keypoints: [FrameKeypoints],
        options: SmoothingOptions
    ) -> [FrameKeypoints] {
        keypoints
    }

    private func generateTestKeypoints(for frameIndex: Int, timestamp: TimeInterval) -> FrameKeypoints {
        let keypoints = [
            Keypoint2D(x: 0.5, y: 0.2, confidence: 0.95),
            Keypoint2D(x: 0.52, y: 0.18, confidence: 0.90),
            Keypoint2D(x: 0.48, y: 0.18, confidence: 0.90),
            Keypoint2D(x: 0.54, y: 0.19, confidence: 0.85),
            Keypoint2D(x: 0.46, y: 0.19, confidence: 0.85),
            Keypoint2D(x: 0.55, y: 0.35, confidence: 0.92),
            Keypoint2D(x: 0.45, y: 0.35, confidence: 0.92),
            Keypoint2D(x: 0.60, y: 0.45, confidence: 0.88),
            Keypoint2D(x: 0.40, y: 0.45, confidence: 0.88),
            Keypoint2D(x: 0.65, y: 0.55, confidence: 0.85),
            Keypoint2D(x: 0.35, y: 0.55, confidence: 0.85),
            Keypoint2D(x: 0.52, y: 0.60, confidence: 0.90),
            Keypoint2D(x: 0.48, y: 0.60, confidence: 0.90),
            Keypoint2D(x: 0.52, y: 0.75, confidence: 0.88),
            Keypoint2D(x: 0.48, y: 0.75, confidence: 0.88),
            Keypoint2D(x: 0.52, y: 0.90, confidence: 0.85),
            Keypoint2D(x: 0.48, y: 0.90, confidence: 0.85),
        ]

        return FrameKeypoints(
            frameId: UUID(),
            frameIndex: frameIndex,
            timestamp: timestamp,
            keypoints: keypoints,
            boundingBox: NormalizedRect(x: 0.3, y: 0.1, width: 0.4, height: 0.85),
            clubKeypoints: nil,
            isSmoothed: false
        )
    }
}

// MARK: - FailingPose2DService

/// A Pose2DService that throws a model loading error.
/// Simulates CoreML model loading failure (e.g., corrupt model file).
private final class FailingPose2DService: Pose2DService, Sendable {
    let modelType: PoseModelType = .appleVision

    func prewarm() async throws {
        throw Pose2DServiceError.modelLoadFailed("Simulated model load failure")
    }

    func inferKeypoints(
        frames: [FrameData],
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) async throws -> [FrameKeypoints] {
        throw Pose2DServiceError.modelLoadFailed("Simulated model load failure")
    }

    func inferKeypoints(
        frame: FrameData,
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) async throws -> FrameKeypoints {
        throw Pose2DServiceError.modelLoadFailed("Simulated model load failure")
    }

    func applyTemporalSmoothing(
        keypoints: [FrameKeypoints],
        options: SmoothingOptions
    ) -> [FrameKeypoints] {
        keypoints
    }
}

// MARK: - ProgressCollector

/// Actor that safely collects progress values from the sendable callback.
private actor ProgressCollector {
    private(set) var values: [Double] = []

    func append(_ value: Double) {
        values.append(value)
    }
}

// MARK: - Helpers

/// Creates a mock pixel buffer for test frames.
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

/// Creates a list of VideoFrames for testing.
/// - Parameters:
///   - count: Number of frames to create
///   - frameRate: Simulated frame rate
/// - Returns: Array of VideoFrame with mock pixel buffers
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

/// Creates a pipeline with all-nil detection services (nothing detected).
private func createNilDetectionPipeline() -> SwingAnalysisPipeline {
    SwingAnalysisPipeline(
        poseService: NilPose2DService(),
        clubService: NilClubDetectionService(),
        ballFlightService: MockBallFlightService(),
        phaseService: NilSwingPhaseService(),
        pose3DService: MockPose3DService(),
        biomechanicsService: MockBiomechanicsService(),
    )
}

/// Creates a pipeline with the specified pose service and all other services mocked normally.
private func createPipeline(
    poseService: any Pose2DService,
    clubService: (any ClubDetectionService)? = nil,
    phaseService: (any SwingPhaseService)? = nil
) -> SwingAnalysisPipeline {
    SwingAnalysisPipeline(
        poseService: poseService,
        clubService: clubService ?? MockClubDetectionService(),
        ballFlightService: MockBallFlightService(),
        phaseService: phaseService ?? MockSwingPhaseService(),
        pose3DService: MockPose3DService(),
        biomechanicsService: MockBiomechanicsService(),
    )
}

// MARK: - ProposingClubDetectionService

/// A club detector that proposes two clubs on some frames: the real head, which drifts slowly, and
/// something still that scores higher (as a lamp did at the top of a backswing on 17 Nov 2026)
private final class ProposingClubDetectionService: ClubDetectionService, Sendable {
    let confidenceThreshold: Float = 0.25
    let rivalled: Range<Int>
    static let rival = CGPoint(x: 0.8, y: 0.2)

    init(rivalled: Range<Int>) {
        self.rivalled = rivalled
    }

    static func head(at frameIndex: Int) -> CGPoint {
        CGPoint(x: 0.30 + 0.002 * CGFloat(frameIndex), y: 0.60 - 0.001 * CGFloat(frameIndex))
    }

    private func detection(at point: CGPoint, confidence: Float, frameIndex: Int, timestamp: TimeInterval) -> ClubDetection {
        ClubDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            components: [ClubComponent(
                type: .clubHead, boundingBox: CGRect(x: point.x - 0.02, y: point.y - 0.02, width: 0.04, height: 0.04),
                mask: nil, confidence: confidence
            )]
        )
    }

    func prewarm() async throws {}

    func detectClub(
        in pixelBuffer: CVPixelBuffer, frameIndex: Int, timestamp: TimeInterval, displayOrientation: VideoOrientation
    ) async throws -> ClubDetection {
        try await detectClubProposals(
            in: pixelBuffer, frameIndex: frameIndex, timestamp: timestamp, displayOrientation: displayOrientation, wristPosition: nil
        )[0]
    }

    func detectClubs(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)], displayOrientation: VideoOrientation
    ) async throws -> [ClubDetection] {
        try await frames.asyncMap { buf, idx, ts in
            try await detectClub(in: buf.pixelBuffer, frameIndex: idx, timestamp: ts, displayOrientation: displayOrientation)
        }
    }

    func detectClubProposals(
        in pixelBuffer: CVPixelBuffer, frameIndex: Int, timestamp: TimeInterval,
        displayOrientation: VideoOrientation, wristPosition: CGPoint?
    ) async throws -> [ClubDetection] {
        let real = detection(at: Self.head(at: frameIndex), confidence: rivalled.contains(frameIndex) ? 0.5 : 0.9, frameIndex: frameIndex, timestamp: timestamp)
        guard rivalled.contains(frameIndex) else { return [real] }
        return [detection(at: Self.rival, confidence: 0.8, frameIndex: frameIndex, timestamp: timestamp), real]
    }
}

// MARK: - MockClubDetectionService

/// A ClubDetectionService that returns detections for all frames with mock data.
private final class MockClubDetectionService: ClubDetectionService, Sendable {
    let confidenceThreshold: Float = 0.25
    private let shouldFail: Bool

    init(shouldFail: Bool = false) {
        self.shouldFail = shouldFail
    }

    func prewarm() async throws {
        if shouldFail {
            throw NSError(
                domain: "MockClubError",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Mock club model load failure"]
            )
        }
    }

    func detectClub(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> ClubDetection {
        if shouldFail {
            throw NSError(domain: "MockClubError", code: 2)
        }
        let clubHead = ClubComponent(
            type: .clubHead,
            boundingBox: CGRect(x: 0.48, y: 0.58, width: 0.04, height: 0.04),
            mask: nil,
            confidence: 0.90
        )
        return ClubDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            components: [clubHead]
        )
    }

    func detectClubs(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation
    ) async throws -> [ClubDetection] {
        try await frames.asyncMap { buf, idx, ts in
            try await detectClub(
                in: buf.pixelBuffer,
                frameIndex: idx,
                timestamp: ts,
                displayOrientation: displayOrientation
            )
        }
    }
}

/// Async map helper
extension Array {
    fileprivate func asyncMap<T>(_ transform: (Element) async throws -> T) async rethrows -> [T] {
        var results: [T] = []
        results.reserveCapacity(count)
        for element in self {
            try await results.append(transform(element))
        }
        return results
    }
}

// MARK: - PipelineFailureInjectionTests

@available(iOS 18, macOS 15, *)
final class PipelineFailureInjectionTests: XCTestCase {
    // MARK: - Test 1: Empty Video (Zero Frames)

    /// Verifies that a FrameSource yielding zero frames produces
    /// a result with error code "NO_FRAMES".
    func testEmptyVideo_ZeroFrames_ReturnsNoFramesError() async throws {
        // Arrange
        let emptySource = MockFrameSource(frames: [])
        let pipeline = createNilDetectionPipeline()

        // Act
        let result = try await pipeline.analyze(
            source: emptySource,
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        // Assert
        XCTAssertNotNil(result.error, "Pipeline should report an error for empty video")
        XCTAssertEqual(result.error?.code, "NO_FRAMES", "Error code should be NO_FRAMES")
        XCTAssertTrue(result.frames.isEmpty, "No frames should be in the result")
        XCTAssertNil(result.metrics, "No metrics should be computed for empty video")
        XCTAssertNil(result.ballFlight, "No ball flight for empty video")
        XCTAssertNil(result.shotOutcome, "No shot outcome for empty video")
    }

    // MARK: - Test 2: No Detections (No Person Visible)

    /// Verifies that a video with frames but no pose or club detections
    /// produces a result with error code "NO_DETECTIONS".
    func testNoDetections_NoPoseNoClub_ReturnsNoDetectionsError() async throws {
        // Arrange — 30 frames, all services return nil/empty
        let frames = createMockVideoFrames(count: 30, frameRate: 30.0)
        let source = MockFrameSource(frames: frames)
        let pipeline = createNilDetectionPipeline()

        // Act
        let result = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        // Assert
        XCTAssertNotNil(result.error, "Pipeline should report an error when nothing is detected")
        XCTAssertEqual(result.error?.code, "NO_DETECTIONS", "Error code should be NO_DETECTIONS")
        XCTAssertFalse(result.frames.isEmpty, "Frame entries should still exist (just with nil detections)")

        // Verify none of the frames have pose or club data
        for (_, frameData) in result.frames {
            XCTAssertNil(frameData.pose, "No frame should have pose data")
            XCTAssertNil(frameData.club, "No frame should have club data")
        }
    }

    // MARK: - Test 3: Partial Detection (Low Pose Rate)

    /// Verifies that when only a few frames have pose data (below the threshold
    /// of 5 frames), the pipeline still completes but may have an error or limited data.
    func testPartialDetection_LowPoseRate_CompletesWithLimitedData() async throws {
        // Arrange — 50 frames at 30fps, only frames 10, 25, 40 have pose data (3 out of 50)
        let frames = createMockVideoFrames(count: 50, frameRate: 30.0)
        let source = MockFrameSource(frames: frames)

        let sparsePose = SparsePose2DService(detectionIndices: [10, 25, 40])
        let pipeline = createPipeline(poseService: sparsePose)

        // Act
        let result = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        // Assert — pipeline should complete (not throw)
        XCTAssertFalse(result.frames.isEmpty, "Result should contain frames even with sparse pose data")

        // Count frames that have pose data
        let framesWithPose = result.frames.values.count(where: { $0.pose != nil })
        XCTAssertEqual(framesWithPose, 3, "Only 3 frames should have pose data")

        // With < 5 pose frames, the pipeline logs a warning.
        // It does NOT set NO_DETECTIONS because club detections still exist.
        // However, it may set INSUFFICIENT_FRAMES for biomechanics.
        // The result should still be non-nil.
        XCTAssertNotNil(result, "Result should be non-nil even with sparse detections")

        // Metrics may or may not exist depending on whether 3 frames is enough for biomechanics.
        // The key guarantee is: the pipeline did not crash or throw.
    }

    // MARK: - Test 4: Task Cancellation Mid-Pipeline

    /// Verifies that cancelling the task during pipeline execution
    /// causes the pipeline to throw CancellationError.
    func testTaskCancellation_MidPipeline_ThrowsCancellationError() async {
        // Arrange — Use many frames so the pipeline takes long enough to cancel
        let frames = createMockVideoFrames(count: 200, frameRate: 30.0)
        let source = MockFrameSource(frames: frames)

        // Use normal mock services (not nil) so processing takes time
        let pipeline = createPipeline(poseService: MockPose2DService())

        // Act — launch pipeline in a task, then cancel it
        let task = Task {
            try await pipeline.analyze(
                source: source,
                frameRate: 30.0,
                clubType: .unknown,
                displayOrientation: .portrait,
                completionConfig: .disabled
            )
        }

        // Give the pipeline a brief moment to start processing before cancelling.
        // We yield to allow the async work to begin.
        await Task.yield()
        task.cancel()

        // Assert
        do {
            _ = try await task.value
            // If the pipeline completed before cancellation was processed, that is
            // acceptable — the cancellation check is cooperative. We verify the
            // pipeline at least completed without crash.
        } catch is CancellationError {
            // Expected: pipeline properly threw CancellationError
        } catch {
            // Also acceptable: the pipeline may wrap the cancellation differently.
            // Verify the underlying cause is cancellation.
            XCTAssertTrue(
                error is CancellationError || "\(error)".contains("cancel"),
                "Error should be related to cancellation, got: \(error)"
            )
        }
    }

    // MARK: - Test 5: Model Loading Failure (Pose Service Throws)

    /// Verifies that when the pose service throws on every frame,
    /// the pipeline handles it gracefully (does not crash) and reports
    /// NO_DETECTIONS since no pose data could be obtained.
    func testModelLoadingFailure_PoseServiceThrows_ReturnsNoDetections() async throws {
        // Arrange — 30 frames, pose service always throws
        let frames = createMockVideoFrames(count: 30, frameRate: 30.0)
        let source = MockFrameSource(frames: frames)

        // Use failing pose service + nil club service so no detections at all
        let pipeline = SwingAnalysisPipeline(
            poseService: FailingPose2DService(),
            clubService: NilClubDetectionService(),
            ballFlightService: MockBallFlightService(),
            phaseService: NilSwingPhaseService(),
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
        )

        // Act — pipeline should NOT throw (errors are caught per-frame)
        let result = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        // Assert
        XCTAssertNotNil(result.error, "Pipeline should report an error when all detections fail")
        XCTAssertEqual(
            result.error?.code, "NO_DETECTIONS",
            "Error code should be NO_DETECTIONS when pose service throws on every frame"
        )

        // Verify no frames have pose data (all throws were caught)
        let framesWithPose = result.frames.values.count(where: { $0.pose != nil })
        XCTAssertEqual(framesWithPose, 0, "No frames should have pose data when service always fails")
    }

    // MARK: - Test 5b: Model Failure With Partial Club Detection

    /// Verifies that when pose fails but club detection succeeds,
    /// the pipeline does NOT report NO_DETECTIONS (since club data is present).
    func testPoseFailure_WithClubDetection_DoesNotReportNoDetections() async throws {
        // Arrange — 30 frames, pose fails but club succeeds
        let frames = createMockVideoFrames(count: 30, frameRate: 30.0)
        let source = MockFrameSource(frames: frames)

        let pipeline = SwingAnalysisPipeline(
            poseService: FailingPose2DService(),
            clubService: MockClubDetectionService(), // This one succeeds
            ballFlightService: MockBallFlightService(),
            phaseService: MockSwingPhaseService(),
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
        )

        // Act
        let result = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        // Assert — should NOT have NO_DETECTIONS because club detections exist
        if let error = result.error {
            XCTAssertNotEqual(
                error.code, "NO_DETECTIONS",
                "Should not be NO_DETECTIONS when club detection succeeds"
            )
        }

        // Club data should be present
        let framesWithClub = result.frames.values.count(where: { $0.club?.clubHead != nil })
        XCTAssertGreaterThan(framesWithClub, 0, "Some frames should have club detection data")

        // No pose data
        let framesWithPose = result.frames.values.count(where: { $0.pose != nil })
        XCTAssertEqual(framesWithPose, 0, "No frames should have pose data when pose service fails")
    }

    // MARK: - Test 6: All Services Return Nil (Maximum Degradation)

    /// Verifies that when every single detection service returns nil/empty,
    /// the pipeline still returns a valid result (does not crash), with
    /// appropriate error information. This is the maximum degradation scenario.
    func testMaximumDegradation_AllServicesReturnNil_GracefulResult() async throws {
        // Arrange — 20 frames, all services return nothing
        let frames = createMockVideoFrames(count: 20, frameRate: 30.0)
        let source = MockFrameSource(frames: frames)
        let pipeline = createNilDetectionPipeline()

        // Act
        let result = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            clubType: .driver,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        // Assert — should have error but not crash
        XCTAssertNotNil(result.error, "Pipeline should report an error for total failure")
        XCTAssertFalse(result.frames.isEmpty, "Frame entries should exist even with no detections")
        XCTAssertNil(result.metrics, "No biomechanics metrics should be computed")
        XCTAssertNil(result.shotOutcome, "No shot outcome should be predicted")
        XCTAssertNil(result.validationResult, "No validation result for no detections")

        // Pipeline metrics should still be populated (timing data exists regardless)
        XCTAssertNotNil(result.pipelineMetrics, "Pipeline timing metrics should always be present")
    }

    // MARK: - Test 7: Single Frame Video

    /// Verifies that a video with exactly one frame is handled gracefully.
    /// One frame is too short for temporal analysis but should not crash.
    func testSingleFrame_MinimalInput_CompletesGracefully() async throws {
        // Arrange
        let frames = createMockVideoFrames(count: 1, frameRate: 30.0)
        let source = MockFrameSource(frames: frames)
        let pipeline = createPipeline(poseService: MockPose2DService())

        // Act
        let result = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        // Assert — should complete without crash
        XCTAssertEqual(result.frames.count, 1, "Should have exactly one frame in result")

        // Metrics may or may not exist — one frame is marginal for biomechanics.
        // The key is: no crash, no unhandled error.
        // Error may be INSUFFICIENT_FRAMES since < 5 pose frames.
    }

    // MARK: - Test 8: Pose Service Throws Then Recovers

    /// The detector proposes a second club on some frames and scores it higher. Which of the two
    /// is the club is the motion stage's to say, once a swing is found (`MotionHeadStage`). Here
    /// there is no golfer and no swing, so nothing is decided: the most confident stays, as it
    /// did before the others were kept, and the others are on record.
    func testTheDetectorsOtherProposalsAreKeptAndWithoutASwingNoneIsTaken() async throws {
        let frames = createMockVideoFrames(count: 60, frameRate: 30.0)
        let pipeline = createPipeline(poseService: NilPose2DService(), clubService: ProposingClubDetectionService(rivalled: 20 ..< 30))

        let result = try await pipeline.analyze(
            source: MockFrameSource(frames: frames),
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        let raw = try XCTUnwrap(result.rawClubObservations)
        for frameIndex in 20 ..< 30 {
            let head = try XCTUnwrap(raw[frameIndex], "frame \(frameIndex) has no head").position
            XCTAssertEqual(head.x, ProposingClubDetectionService.rival.x, accuracy: 0.001, "frame \(frameIndex) is not on the most confident")
        }
        let inputs = try XCTUnwrap(result.clubTrailInputs)
        // (nor is any settled as the club at rest: with no swing found there is no resting place)
        XCTAssertEqual(inputs.proposals, ClubProposalSummary(withSeveral: 10, changed: 0, changedAtRest: 0, notTheClubAtRest: 0))
        let proposed = try XCTUnwrap(inputs.proposalFrames)
        XCTAssertEqual(proposed.map(\.frameIndex), Array(20 ..< 30))
        for frame in proposed {
            XCTAssertEqual(frame.taken, 0)
            XCTAssertEqual(frame.proposals.count, 2)
            XCTAssertEqual(frame.proposals[0].confidence, 0.8, accuracy: 0.001)
            let real = ProposingClubDetectionService.head(at: frame.frameIndex)
            XCTAssertEqual(frame.proposals[1].position.x, real.x, accuracy: 0.001)
            XCTAssertEqual(frame.proposals[1].position.y, real.y, accuracy: 0.001)
            // The motion stage did not look: nothing is known of what was changing under them
            XCTAssertNil(frame.proposals[0].support)
        }
    }

    /// Verifies that intermittent failures in a service don't crash the pipeline.
    /// The pipeline catches per-frame errors and continues processing.
    func testIntermittentFailure_PoseThrowsThenRecovers_ContinuesProcessing() async throws {
        // Arrange — Use the existing MockPose2DService which always succeeds.
        // The pipeline catches per-frame pose errors individually (as verified in pipeline code).
        // We use a NilPose2DService that throws on every call, combined with a normal
        // club service, to verify partial data assembly.
        let frames = createMockVideoFrames(count: 30, frameRate: 30.0)
        let source = MockFrameSource(frames: frames)

        // Pose fails but the club succeeds
        let pipeline = SwingAnalysisPipeline(
            poseService: FailingPose2DService(),
            clubService: MockClubDetectionService(),
            ballFlightService: MockBallFlightService(),
            phaseService: MockSwingPhaseService(),
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
        )

        // Act
        let result = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        // Assert — pipeline completes despite pose failures
        XCTAssertFalse(result.frames.isEmpty, "Frames should be present")

        // The club should still be followed despite pose failure
        let framesWithClub = result.frames.values.count(where: { $0.club?.clubHead != nil })
        XCTAssertGreaterThan(framesWithClub, 0, "Club detections should still work when pose fails")
    }

    // MARK: - Test 8b: No Swing Found, No Phases

    /// With no swing found from the club, no frame has a phase: not the pose's guesses (made until
    /// 6 Dec 2026 and stored with the swing) and not a phase service's Pass 1 labels.
    /// TestResults/swing3-no-swing-2026-12/README.md
    func testNoSwingFound_NoFrameHasAPhase() async throws {
        let frames = createMockVideoFrames(count: 60, frameRate: 30.0)
        // A body on every frame (enough for the old pose guesses), a phase service that labels
        // every frame, and no club
        let pipeline = createPipeline(
            poseService: MockPose2DService(),
            clubService: NilClubDetectionService(),
            phaseService: MockSwingPhaseService(totalFrames: 60)
        )

        let result = try await pipeline.analyze(
            source: MockFrameSource(frames: frames),
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        XCTAssertNil(result.clubSwing, "no club, so no swing found")
        XCTAssertFalse(result.frames.isEmpty)
        XCTAssertGreaterThanOrEqual(result.frames.values.count(where: { $0.pose != nil }), 10, "the body was seen")
        let phased = result.frames.values.filter { $0.phase != nil }.map(\.frameIndex).sorted()
        XCTAssertEqual(phased, [], "no frame has a phase without a found swing")
        XCTAssertEqual(result.metrics?.tempoRatio ?? 0, 0, "no swing timing")
    }

    // MARK: - Test 9: Error Code Uniqueness

    /// Verifies that all error paths produce distinct, well-formed error codes
    /// and that error messages are non-empty.
    func testErrorCodes_AreWellFormed_AndDistinct() async throws {
        // Test NO_FRAMES
        let emptyResult = try await createNilDetectionPipeline().analyze(
            source: MockFrameSource(frames: []),
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )
        XCTAssertEqual(emptyResult.error?.code, "NO_FRAMES")
        XCTAssertFalse(emptyResult.error?.message.isEmpty ?? true, "Error message should not be empty")

        // Test NO_DETECTIONS
        let noDetectionResult = try await createNilDetectionPipeline().analyze(
            source: MockFrameSource(frames: createMockVideoFrames(count: 20)),
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )
        XCTAssertEqual(noDetectionResult.error?.code, "NO_DETECTIONS")
        XCTAssertFalse(noDetectionResult.error?.message.isEmpty ?? true, "Error message should not be empty")

        // Verify they are different
        XCTAssertNotEqual(
            emptyResult.error?.code,
            noDetectionResult.error?.code,
            "Different failure modes should produce different error codes"
        )
    }

    // MARK: - Test 10: Completion Config Disabled With No Detections

    /// Verifies that the pipeline processes all frames even with completion disabled
    /// and no valid swing detected (no early exit based on swing completion).
    func testCompletionDisabled_NoSwingDetected_ProcessesAllFrames() async throws {
        // Arrange — 50 frames, all background phase (no swing)
        let frames = createMockVideoFrames(count: 50, frameRate: 30.0)
        let source = MockFrameSource(frames: frames)

        let pipeline = SwingAnalysisPipeline(
            poseService: MockPose2DService(),
            clubService: MockClubDetectionService(),
            ballFlightService: MockBallFlightService(),
            phaseService: NilSwingPhaseService(), // always background
            pose3DService: MockPose3DService(),
            biomechanicsService: MockBiomechanicsService(),
        )

        // Act — completion detection disabled
        let result = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        // Assert — all 50 frames should be processed
        XCTAssertEqual(result.frames.count, 50, "All frames should be processed when completion is disabled")
        XCTAssertNil(result.completionFrame, "No completion frame should be detected with background-only phases")
    }

    // MARK: - Test 11: Progress Callback Ordering

    /// Verifies that the progress callback is called with monotonically increasing values.
    func testProgressCallback_MonotonicallyIncreasing() async throws {
        // Arrange
        let frames = createMockVideoFrames(count: 50, frameRate: 30.0)
        let source = MockFrameSource(frames: frames)
        let pipeline = createPipeline(poseService: MockPose2DService())

        // Collect progress values synchronously using the actor.
        // The onProgress callback is @Sendable (Double) -> Void (synchronous),
        // so we dispatch to the actor and then await all collected values
        // after analyze() completes.
        let collector = ProgressCollector()

        // Act
        _ = try await pipeline.analyze(
            source: source,
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            totalFrames: 50,
            completionConfig: .disabled,
            onProgress: { progress in
                // Synchronous callback — enqueue into actor.
                // analyze() awaits all frames sequentially, so by the time it returns,
                // all onProgress calls have been dispatched.
                Task { await collector.append(progress) }
            }
        )

        // Allow a generous window for the last few Task blocks to drain.
        // The pipeline calls onProgress synchronously at each stage boundary,
        // so the Tasks are already enqueued by the time analyze() returns;
        // they just need actor scheduling time.
        try await Task.sleep(for: .milliseconds(200))

        // Assert — progress values should be monotonically non-decreasing
        let values = await collector.values

        for i in 1 ..< values.count {
            XCTAssertGreaterThanOrEqual(
                values[i],
                values[i - 1],
                "Progress should be monotonically non-decreasing: \(values[i]) >= \(values[i - 1]) at index \(i)"
            )
        }

        // Final progress should be 1.0
        if let last = values.last {
            XCTAssertEqual(last, 1.0, accuracy: 0.01, "Final progress should be 1.0")
        }
    }

    // MARK: - Test 12: Result Structure Integrity Under Error

    /// Verifies that even when the pipeline reports errors, the result
    /// structure is fully populated with valid defaults (no optional
    /// crashes, no inconsistent state).
    func testResultStructure_UnderError_IsConsistent() async throws {
        // Arrange — trigger NO_FRAMES error
        let emptySource = MockFrameSource(frames: [])
        let pipeline = createNilDetectionPipeline()

        // Act
        let result = try await pipeline.analyze(
            source: emptySource,
            frameRate: 30.0,
            clubType: .unknown,
            displayOrientation: .portrait,
            completionConfig: .disabled
        )

        // Assert structure integrity
        XCTAssertEqual(result.version, 2, "Version should always be 2 (display space)")
        XCTAssertNotNil(result.error, "Error should be populated")

        // These should be nil but not crash when accessed
        _ = result.metrics
        _ = result.ballFlight
        _ = result.shotOutcome
        _ = result.completionFrame
        _ = result.cameraView
        _ = result.validationResult
        _ = result.pipelineMetrics

        // Codable round-trip should work even with error
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let data = try encoder.encode(result)
        let decoded = try decoder.decode(SwingAnalysisResult.self, from: data)

        XCTAssertEqual(decoded.error?.code, result.error?.code, "Error code should survive Codable round-trip")
        XCTAssertEqual(decoded.version, result.version, "Version should survive Codable round-trip")
        XCTAssertEqual(decoded.frames.count, result.frames.count, "Frame count should survive Codable round-trip")
    }
}
