// MARK: - VisionPose2DService+3DPose.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// 3D Pose Detection using VNDetectHumanBodyPose3DRequest (iOS 17+)

import Foundation
import Vision

// MARK: - 3D Pose Detection (iOS 17+)

@available(iOS 17, macOS 14, *)
extension VisionPose2DService {
    /// Detect 3D body pose using VNDetectHumanBodyPose3DRequest
    ///
    /// Returns 3D joint positions relative to camera.
    /// Requires device with LiDAR for metric scale, otherwise returns relative positions.
    ///
    /// - Parameters:
    ///   - frame: Frame data to process
    ///   - options: Processing options
    /// - Returns: 3D pose observation or nil if detection fails
    public func detect3DPose(
        frame: FrameData,
        options: PoseEstimationOptions
    ) async throws -> VNHumanBodyPose3DObservation? {
        // Wrap synchronous Vision call to avoid blocking cooperative thread pool
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                // Autoreleasepool: GCD background queues don't have automatic pools.
                // Vision framework creates autoreleased objects that accumulate without this.
                autoreleasepool {
                    do {
                        let request = VNDetectHumanBodyPose3DRequest()

                        guard let pixelBuffer = frame.pixelBuffer else {
                            continuation
                                .resume(throwing: Pose2DServiceError
                                    .invalidFrameFormat("Missing pixel buffer for 3D pose detection"))
                            return
                        }

                        let handler = VNImageRequestHandler(
                            cvPixelBuffer: pixelBuffer,
                            options: [:]
                        )

                        try handler.perform([request])

                        continuation.resume(returning: request.results?.first)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }
}
