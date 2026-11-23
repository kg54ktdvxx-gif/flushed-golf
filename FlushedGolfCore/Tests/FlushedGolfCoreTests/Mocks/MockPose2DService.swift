import CoreGraphics
import CoreVideo
@testable import FlushedGolfCore
import Foundation
import ImageIO

// MARK: - MockPose2DService

/// Mock implementation of Pose2DService for testing without CoreML.
///
/// This mock returns pre-configured keypoints or generates simple
/// test data, allowing tests to run 10x faster without model inference.
public final class MockPose2DService: Pose2DService, Sendable {
    public let modelType: PoseModelType // Changed to 'let' for Sendable conformance

    // Configuration
    private let mockKeypoints: [FrameKeypoints]?
    private let shouldFail: Bool

    public init(
        modelType: PoseModelType = .appleVision,
        mockKeypoints: [FrameKeypoints]? = nil,
        shouldFail: Bool = false
    ) {
        self.modelType = modelType
        self.mockKeypoints = mockKeypoints
        self.shouldFail = shouldFail
    }

    public func prewarm() async throws {
        if shouldFail {
            throw Pose2DServiceError.modelLoadFailed("Mock failure")
        }
        // No-op for mock
    }

    public func inferKeypoints(
        frames: [FrameData],
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) async throws -> [FrameKeypoints] {
        if shouldFail {
            throw Pose2DServiceError.processingFailed(0, "Mock failure")
        }

        // Return pre-configured keypoints if available
        if let mockKeypoints {
            return Array(mockKeypoints.prefix(frames.count))
        }

        // Generate simple test keypoints for each frame
        // Note: Mock returns coordinates already in display space (simulating Phase 3 behavior)
        return frames.map { frame in
            generateTestKeypoints(for: frame.frameIndex, timestamp: frame.timestamp)
        }
    }

    public func inferKeypoints(
        frame: FrameData,
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) async throws -> FrameKeypoints {
        if shouldFail {
            throw Pose2DServiceError.processingFailed(frame.frameIndex, "Mock failure")
        }

        // Return first mock keypoint if available
        if let mockKeypoints, let first = mockKeypoints.first {
            return first
        }

        // Note: Mock returns coordinates already in display space (simulating Phase 3 behavior)
        return generateTestKeypoints(for: frame.frameIndex, timestamp: frame.timestamp)
    }

    public func applyTemporalSmoothing(
        keypoints: [FrameKeypoints],
        options: SmoothingOptions
    ) -> [FrameKeypoints] {
        // Mock smoothing: just return as-is
        keypoints
    }

    // MARK: - Test Data Generation

    /// Generate simple test keypoints representing a person in T-pose.
    private func generateTestKeypoints(for frameIndex: Int, timestamp: TimeInterval) -> FrameKeypoints {
        // Simple T-pose keypoints (17 joints for COCO format)
        // Normalized coordinates (0-1)
        let keypoints = [
            // Head
            Keypoint2D(x: 0.5, y: 0.2, confidence: 0.95), // 0: Nose
            Keypoint2D(x: 0.52, y: 0.18, confidence: 0.90), // 1: Left Eye
            Keypoint2D(x: 0.48, y: 0.18, confidence: 0.90), // 2: Right Eye
            Keypoint2D(x: 0.54, y: 0.19, confidence: 0.85), // 3: Left Ear
            Keypoint2D(x: 0.46, y: 0.19, confidence: 0.85), // 4: Right Ear

            // Upper body
            Keypoint2D(x: 0.55, y: 0.35, confidence: 0.92), // 5: Left Shoulder
            Keypoint2D(x: 0.45, y: 0.35, confidence: 0.92), // 6: Right Shoulder
            Keypoint2D(x: 0.60, y: 0.45, confidence: 0.88), // 7: Left Elbow
            Keypoint2D(x: 0.40, y: 0.45, confidence: 0.88), // 8: Right Elbow
            Keypoint2D(x: 0.65, y: 0.55, confidence: 0.85), // 9: Left Wrist
            Keypoint2D(x: 0.35, y: 0.55, confidence: 0.85), // 10: Right Wrist

            // Lower body
            Keypoint2D(x: 0.52, y: 0.60, confidence: 0.90), // 11: Left Hip
            Keypoint2D(x: 0.48, y: 0.60, confidence: 0.90), // 12: Right Hip
            Keypoint2D(x: 0.52, y: 0.75, confidence: 0.88), // 13: Left Knee
            Keypoint2D(x: 0.48, y: 0.75, confidence: 0.88), // 14: Right Knee
            Keypoint2D(x: 0.52, y: 0.90, confidence: 0.85), // 15: Left Ankle
            Keypoint2D(x: 0.48, y: 0.90, confidence: 0.85), // 16: Right Ankle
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

// MARK: - Factory Extension

extension Pose2DService where Self == MockPose2DService {
    /// Create a mock pose service that returns simple T-pose data
    public static var mock: MockPose2DService {
        MockPose2DService()
    }

    /// Create a mock that fails
    public static var mockFailing: MockPose2DService {
        MockPose2DService(shouldFail: true)
    }

    /// Create a mock with custom keypoints
    public static func mock(keypoints: [FrameKeypoints]) -> MockPose2DService {
        MockPose2DService(mockKeypoints: keypoints)
    }
}
