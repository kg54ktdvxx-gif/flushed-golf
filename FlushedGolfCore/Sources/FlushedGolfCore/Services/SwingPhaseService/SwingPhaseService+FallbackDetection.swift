// MARK: - SwingPhaseService+FallbackDetection.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Pose-based fallback detection when YOLO detection fails

import CoreVideo
import Foundation

// MARK: - Fallback Phase Detection

/// Extension to provide pose-based fallback when YOLO detection fails.
///
/// This allows the system to still detect phases even when the YOLO model
/// doesn't find the golfer, using body pose analysis as a backup.
@available(iOS 18, macOS 14, watchOS 11, *)
extension YOLOSwingPhaseService {
    /// Detect phase with pose-based fallback.
    ///
    /// Attempts YOLO detection first. If that fails, falls back to
    /// pose-based estimation using the provided keypoints.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The video frame
    ///   - frameIndex: Index of the frame
    ///   - timestamp: Timestamp of the frame
    ///   - poseKeypoints: Optional pose keypoints for fallback
    ///   - isLeftHanded: Whether golfer is left-handed
    /// - Returns: Phase detection result
    public func detectPhaseWithFallback(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation,
        poseKeypoints: FrameKeypoints?,
        isLeftHanded: Bool = false
    ) async throws -> SwingPhaseDetection {
        // Try YOLO first
        do {
            return try await detectPhase(
                in: pixelBuffer,
                frameIndex: frameIndex,
                timestamp: timestamp,
                displayOrientation: displayOrientation
            )
        } catch SwingPhaseServiceError.noDetection {
            // YOLO failed, try pose-based fallback
            guard let keypoints = poseKeypoints else {
                throw SwingPhaseServiceError.noDetection(frameIndex)
            }

            // Use pose-based phase estimator
            let poseEstimator = PoseBasedPhaseEstimator(isLeftHanded: isLeftHanded)
            guard let estimate = poseEstimator.estimatePhase(from: keypoints) else {
                throw SwingPhaseServiceError.noDetection(frameIndex)
            }

            return SwingPhaseDetection(
                frameIndex: frameIndex,
                timestamp: timestamp,
                phase: estimate.phase,
                confidence: estimate.confidence * 0.8, // Reduce confidence for fallback
                boundingBox: nil,
                allConfidences: [estimate.phase: estimate.confidence]
            )
        }
    }

    /// Fill in missing phase detections using pose data.
    ///
    /// After YOLO sequence detection, this method fills gaps where
    /// YOLO failed using pose-based estimation.
    ///
    /// - Parameters:
    ///   - detections: Existing YOLO detections
    ///   - allPoses: Pose data for all frames
    ///   - isLeftHanded: Whether golfer is left-handed
    /// - Returns: Complete detection sequence with gaps filled
    public func fillMissingDetections(
        detections: [SwingPhaseDetection],
        allPoses: [FrameKeypoints],
        isLeftHanded: Bool = false
    ) -> [SwingPhaseDetection] {
        guard !allPoses.isEmpty else { return detections }

        let poseEstimator = PoseBasedPhaseEstimator(isLeftHanded: isLeftHanded)

        // Create lookup of existing detections by frame index
        var detectionsByFrame: [Int: SwingPhaseDetection] = [:]
        for detection in detections {
            detectionsByFrame[detection.frameIndex] = detection
        }

        // For each pose, ensure we have a detection
        var filledDetections: [SwingPhaseDetection] = []

        for pose in allPoses {
            if let existingDetection = detectionsByFrame[pose.frameIndex] {
                // Already have YOLO detection
                filledDetections.append(existingDetection)
            } else {
                // Need to fill with pose-based estimation
                if let estimate = poseEstimator.estimatePhase(from: pose) {
                    let fallbackDetection = SwingPhaseDetection(
                        frameIndex: pose.frameIndex,
                        timestamp: pose.timestamp,
                        phase: estimate.phase,
                        confidence: estimate.confidence * 0.7, // Lower confidence for interpolated
                        boundingBox: nil,
                        allConfidences: [estimate.phase: estimate.confidence]
                    )
                    filledDetections.append(fallbackDetection)
                }
                // If pose estimation fails, we skip this frame (gap remains)
            }
        }

        return filledDetections.sorted { $0.frameIndex < $1.frameIndex }
    }
}
