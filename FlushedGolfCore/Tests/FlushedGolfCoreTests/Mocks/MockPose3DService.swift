@testable import FlushedGolfCore
import Foundation
import simd

// MARK: - MockPose3DService

/// Mock implementation of Pose3DService for testing without complex 3D lifting.
///
/// This mock converts 2D keypoints to 3D using simple depth estimation,
/// avoiding the computational cost of actual 3D pose lifting algorithms.
public final class MockPose3DService: Pose3DService, Sendable {
    // Configuration
    private let defaultDepth: Float
    private let shouldFail: Bool
    private let customFrames: [FrameKeypoints3D]?

    public init(
        defaultDepth: Float = 2.0, // 2 meters from camera
        shouldFail: Bool = false,
        customFrames: [FrameKeypoints3D]? = nil
    ) {
        self.defaultDepth = defaultDepth
        self.shouldFail = shouldFail
        self.customFrames = customFrames
    }

    public func liftTo3D(
        frames2D: [FrameKeypoints],
        options: Pose3DLiftingOptions
    ) async throws -> [FrameKeypoints3D] {
        if shouldFail {
            throw Pose3DServiceError.processingFailed("Mock failure")
        }

        // Return custom frames if provided
        if let customFrames {
            return Array(customFrames.prefix(frames2D.count))
        }

        // Simple 2D→3D conversion: add constant depth
        return frames2D.map { frame2D in
            lift2DFrameTo3D(frame2D, depth: defaultDepth)
        }
    }

    public func liftTo3D(
        frame2D: FrameKeypoints,
        options: Pose3DLiftingOptions
    ) async throws -> FrameKeypoints3D {
        if shouldFail {
            throw Pose3DServiceError.processingFailed("Mock failure")
        }

        // Return first custom frame if available
        if let customFrames, let first = customFrames.first {
            return first
        }

        return lift2DFrameTo3D(frame2D, depth: defaultDepth)
    }

    public func applyBoneLengthConstraints(
        frames3D: [FrameKeypoints3D],
        personHeight: Float?
    ) -> [FrameKeypoints3D] {
        // Mock implementation: return as-is
        // In real implementation, this would enforce anatomical constraints
        frames3D
    }

    // MARK: - Private Helpers

    /// Simple 2D to 3D lifting using constant depth.
    private func lift2DFrameTo3D(_ frame2D: FrameKeypoints, depth: Float) -> FrameKeypoints3D {
        // Convert 2D normalized coordinates to 3D
        // Assume normalized coordinates are in [-1, 1] range
        // Z-axis points away from camera (depth)
        let keypoints3D = frame2D.keypoints.map { kp2D in
            Joint3D(
                position: SIMD3<Float>(
                    (kp2D.x - 0.5) * 2.0, // Center and scale to [-1, 1]
                    (kp2D.y - 0.5) * 2.0,
                    depth // Constant depth
                ),
                confidence: kp2D.confidence
            )
        }

        return FrameKeypoints3D(
            keypoints2DId: frame2D.frameId,
            frameIndex: frame2D.frameIndex,
            timestamp: frame2D.timestamp,
            joints: keypoints3D,
            rootPosition: SIMD3<Float>(0, 0, depth),
            rootOrientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            reconstructionConfidence: 1.0,
            isTemporallySmoothed: frame2D.isSmoothed,
            temporalWindowSize: 1
        )
    }
}

// MARK: - Factory Extension

extension Pose3DService where Self == MockPose3DService {
    /// Create a mock 3D pose service
    public static var mock: MockPose3DService {
        MockPose3DService()
    }

    /// Create a mock that fails
    public static var mockFailing: MockPose3DService {
        MockPose3DService(shouldFail: true)
    }

    /// Create a mock with custom depth
    public static func mock(depth: Float) -> MockPose3DService {
        MockPose3DService(defaultDepth: depth)
    }

    /// Create a mock with custom 3D frames
    public static func mock(frames: [FrameKeypoints3D]) -> MockPose3DService {
        MockPose3DService(customFrames: frames)
    }
}
