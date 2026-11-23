// MARK: - YOLOPostProcessor+BallDetection.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Ball detection processing for YOLO model outputs

import CoreML
import Foundation
import Vision

// MARK: - Ball Detection Extension

extension YOLOPostProcessor {
    /// Process YOLO output for golf ball detection
    ///
    /// Model output: [1, 19, 8400] where 19 = 4 (bbox) + 15 (ball variant classes)
    /// Classes: Ball, Chromesoft_x_ls, Golf-ball, Prov1, Prov1x, TARGET, Tp5, Tp5x,
    ///          ball, balle blanche, balle jaune, blueBall, golf, golf ball, golfball
    /// All classes represent golf balls - we accept any detection as valid
    public func processBallDetections(
        from observations: [VNObservation],
        frameIndex: Int,
        timestamp: TimeInterval
    ) -> [BallDetection] {
        let featureObservations = observations.compactMap { $0 as? VNCoreMLFeatureValueObservation }

        if frameIndex == 0 {
            FGLog.ball.debug("⚾ YOLO processBallDetections:")
            FGLog.ball.debug("   VNCoreMLFeatureValueObservation count: \(featureObservations.count)")
        }

        // Find the detection tensor output
        // YOLOv8 can output in two formats:
        // 1. Standard: [1, num_features, 8400] - predictions in last dimension
        // 2. Transposed: [1, 8400, num_features] - predictions in middle dimension
        guard let (multiArray, isTransposed) = findDetectionTensor(in: featureObservations) else {
            if frameIndex == 0 {
                FGLog.ball.warning("⚾ No detection tensor found in observations")
            }
            return []
        }

        if frameIndex == 0 {
            let shape = multiArray.shape.map(\.intValue)
            FGLog.ball.debug("⚾ Found detection tensor: shape=\(shape), transposed=\(isTransposed)")
        }

        // Ball detection model was trained with 15 ball variant classes
        // We treat ALL classes as valid ball detections since they're all golf balls
        let classLabels = [
            "Ball", // 0
            "Chromesoft_x_ls", // 1
            "Golf-ball", // 2
            "Prov1", // 3
            "Prov1x", // 4
            "TARGET", // 5
            "Tp5", // 6
            "Tp5x", // 7
            "ball", // 8
            "balle blanche", // 9
            "balle jaune", // 10
            "blueBall", // 11
            "golf", // 12
            "golf ball", // 13
            "golfball" // 14
        ]

        let detections: [YOLODetection] = if isTransposed {
            processDetectionsTransposed(
                detectionOutput: multiArray,
                classLabels: classLabels
            )
        } else {
            processDetections(
                detectionOutput: multiArray,
                classLabels: classLabels
            )
        }

        if frameIndex == 0 {
            FGLog.ball.debug("⚾ Raw YOLO detections (before NMS/filtering): \(detections.count)")
            if !detections.isEmpty {
                let maxConf = detections.map(\.confidence).max() ?? 0
                FGLog.ball.debug("   Max confidence: \(maxConf)")
            }
        }

        // Convert to BallDetection with size validation
        var rejectedBySize = 0
        var rejectedByAspect = 0

        let validDetections = detections.compactMap { detection -> BallDetection? in
            let bbox = detection.boundingBox

            // Size validation: Golf balls are small and roughly circular
            // In normalized coordinates, balls typically range from 0.005-0.04 (0.5%-4% of frame)
            // RELAXED: Now allows 0.15%-8% (was 0.3%-6%) to avoid false negatives
            let avgSize = (bbox.width + bbox.height) / 2

            // Reject if too small (< 0.15% of frame, likely noise) or too large (> 8% of frame, not a ball)
            if avgSize < 0.0015 || avgSize > 0.08 {
                rejectedBySize += 1
                return nil // Skip unrealistic sizes
            }

            // Aspect ratio check: balls should be roughly circular
            // RELAXED: Now allows 0.4-2.5 (was 0.5-2.0) for non-perfect circles
            let aspectRatio = bbox.width / max(bbox.height, 0.001)
            if aspectRatio < 0.4 || aspectRatio > 2.5 {
                rejectedByAspect += 1
                return nil // Skip non-circular detections
            }

            return BallDetection(
                frameIndex: frameIndex,
                timestamp: timestamp,
                boundingBox: detection.boundingBox, // Use Top-Left to match VideoOrientation standards
                confidence: detection.confidence
            )
        }

        if frameIndex == 0 {
            FGLog.ball.debug("⚾ YOLO Post-Processing Stats:")
            FGLog.ball.debug("   Raw detections: \(detections.count)")
            FGLog.ball.debug("   Rejected by size: \(rejectedBySize)")
            FGLog.ball.debug("   Rejected by aspect: \(rejectedByAspect)")
            FGLog.ball.debug("   Final valid: \(validDetections.count)")
        }

        return validDetections
    }
}
