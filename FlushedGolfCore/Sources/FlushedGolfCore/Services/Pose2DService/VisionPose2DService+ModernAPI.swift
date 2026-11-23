// MARK: - VisionPose2DService+ModernAPI.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// iOS 18+ Modern Vision API implementation

import Foundation
import ImageIO
import Vision

// MARK: - iOS 18+ Modern Vision API

@available(iOS 18, macOS 14, *)
extension VisionPose2DService {
    /// Process frame using modern Swift-native Vision API (iOS 18+)
    ///
    /// The new Vision API uses async/await natively and removes the VN prefix.
    /// It provides better Swift integration and structured concurrency support.
    ///
    /// **Phase 3**: Keypoints are transformed to display orientation
    public func inferKeypointsModern(
        frame: FrameData,
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation? = nil,
        displayOrientation: VideoOrientation
    ) async throws -> FrameKeypoints {
        // New Swift-native Vision request (no VN prefix)
        let request = DetectHumanBodyPoseRequest()

        guard let pixelBuffer = frame.pixelBuffer else {
            throw Pose2DServiceError.invalidFrameFormat("Missing pixel buffer for frame \(frame.frameIndex)")
        }

        // Perform request using new async API
        let results = try await request.perform(on: pixelBuffer, orientation: imageOrientation ?? .up)

        guard let observation = results.first else {
            throw Pose2DServiceError.noPersonDetected(frame.frameIndex)
        }

        // Convert to our format
        return try convertModernObservation(
            observation,
            frame: frame,
            options: options,
            imageOrientation: imageOrientation,
            displayOrientation: displayOrientation
        )
    }

    /// Convert modern Vision observation to FrameKeypoints
    private func convertModernObservation(
        _ observation: HumanBodyPoseObservation,
        frame: FrameData,
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) throws -> FrameKeypoints {
        // Convert using modern Vision API keypoints
        var keypoints = try convertModernVisionKeypoints(
            observation: observation,
            threshold: options.confidenceThreshold
        )

        // Phase 3: Transform keypoints to display orientation
        // When imageOrientation is provided (non-.up), Vision already adjusts coordinates
        // to the oriented image space — transformKeypoints would double-rotate.
        if imageOrientation == nil || imageOrientation == .up {
            keypoints = transformKeypoints(keypoints, orientation: displayOrientation)
        }

        // Calculate bounding box (after transformation)
        let boundingBox = calculateBoundingBox(from: keypoints)

        return FrameKeypoints(
            frameId: frame.id,
            frameIndex: frame.frameIndex,
            timestamp: frame.timestamp,
            keypoints: keypoints,
            boundingBox: boundingBox,
            clubKeypoints: nil,
            isSmoothed: false
        )
    }

    /// Convert modern Vision HumanBodyPoseObservation to our Keypoint2D format
    ///
    /// NOTE: iOS 18+ Vision API (HumanBodyPoseObservation) has a different interface than
    /// the legacy VNHumanBodyPoseObservation. The exact accessor methods require iOS 18 SDK.
    ///
    /// **Implementation needed:**
    /// 1. Determine correct API to access joint points from HumanBodyPoseObservation
    /// 2. Map joint names to our KeypointIndex
    /// 3. Handle coordinate system transforms (similar to legacy implementation)
    ///
    /// Until implemented, use legacy API (useModernAPI = false, which is the default).
    /// The legacy implementation works correctly on all iOS versions including iOS 18.
    private func convertModernVisionKeypoints(
        observation: HumanBodyPoseObservation,
        threshold: Float
    ) throws -> [Keypoint2D] {
        // Placeholder: Requires iOS 18 SDK to determine correct HumanBodyPoseObservation API
        // For now, always use legacy API path (useModernAPI defaults to false)
        throw Pose2DServiceError.processingFailed(
            0,
            "Modern Vision API (iOS 18+) not yet fully implemented. Use legacy API (default)."
        )
    }
}
