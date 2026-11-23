// MARK: - PoseBasedPhaseEstimatorTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for PoseBasedPhaseEstimator (2D pose-based phase fallback)

import Foundation
@testable import FlushedGolfCore
import Testing

// MARK: - PoseBasedPhaseEstimatorTests

@Suite("PoseBasedPhaseEstimator Tests")
struct PoseBasedPhaseEstimatorTests {

    // MARK: - Helpers

    /// Creates a FrameKeypoints with 17 COCO keypoints for a golfer at address.
    /// Right-handed golfer, face-on view. Hands slightly trail-side (right).
    private func makeAddressKeypoints(
        frameIndex: Int,
        handsTrailOffset: Float = 0.03
    ) -> FrameKeypoints {
        // Typical face-on address pose (right-handed):
        // Shoulders centered, hands slightly trail-side (right), low (below shoulders)
        let shoulderCenterX: Float = 0.5
        let shoulderY: Float = 0.35
        let shoulderWidth: Float = 0.15
        let hipY: Float = 0.55
        let handY: Float = 0.6 // Below hips = low hands (address)

        let kps: [Keypoint2D] = [
            // 0: nose
            Keypoint2D(x: shoulderCenterX, y: 0.2, confidence: 0.9),
            // 1: leftEye
            Keypoint2D(x: shoulderCenterX - 0.02, y: 0.18, confidence: 0.9),
            // 2: rightEye
            Keypoint2D(x: shoulderCenterX + 0.02, y: 0.18, confidence: 0.9),
            // 3: leftEar
            Keypoint2D(x: shoulderCenterX - 0.04, y: 0.2, confidence: 0.8),
            // 4: rightEar
            Keypoint2D(x: shoulderCenterX + 0.04, y: 0.2, confidence: 0.8),
            // 5: leftShoulder (lead for right-handed)
            Keypoint2D(x: shoulderCenterX - shoulderWidth / 2, y: shoulderY, confidence: 0.95),
            // 6: rightShoulder (trail for right-handed)
            Keypoint2D(x: shoulderCenterX + shoulderWidth / 2, y: shoulderY, confidence: 0.95),
            // 7: leftElbow
            Keypoint2D(x: shoulderCenterX - 0.04, y: 0.47, confidence: 0.9),
            // 8: rightElbow
            Keypoint2D(x: shoulderCenterX + 0.06, y: 0.47, confidence: 0.9),
            // 9: leftWrist (lead)
            Keypoint2D(x: shoulderCenterX + handsTrailOffset - 0.01, y: handY, confidence: 0.9),
            // 10: rightWrist (trail) — slightly trail-side
            Keypoint2D(x: shoulderCenterX + handsTrailOffset + 0.01, y: handY, confidence: 0.9),
            // 11: leftHip
            Keypoint2D(x: shoulderCenterX - 0.06, y: hipY, confidence: 0.9),
            // 12: rightHip
            Keypoint2D(x: shoulderCenterX + 0.06, y: hipY, confidence: 0.9),
            // 13: leftKnee
            Keypoint2D(x: shoulderCenterX - 0.05, y: 0.72, confidence: 0.85),
            // 14: rightKnee
            Keypoint2D(x: shoulderCenterX + 0.05, y: 0.72, confidence: 0.85),
            // 15: leftAnkle
            Keypoint2D(x: shoulderCenterX - 0.05, y: 0.88, confidence: 0.8),
            // 16: rightAnkle
            Keypoint2D(x: shoulderCenterX + 0.05, y: 0.88, confidence: 0.8),
        ]

        return FrameKeypoints(
            frameId: UUID(),
            frameIndex: frameIndex,
            timestamp: Double(frameIndex) / 30.0,
            keypoints: kps,
            boundingBox: NormalizedRect(x: 0.3, y: 0.1, width: 0.4, height: 0.8)
        )
    }

    // MARK: - Address Classification Tests

    @Test("Static address pose with hands slightly trail-side classified as address, not toeUp")
    func addressNotMisclassifiedAsToeUp() {
        let estimator = PoseBasedPhaseEstimator(minKeypointConfidence: 0.3, isLeftHanded: false)

        // Create 10 frames of static address position with hands slightly trail-side
        let frames = (0 ..< 10).map { i in
            makeAddressKeypoints(frameIndex: i, handsTrailOffset: 0.03)
        }

        let estimates = estimator.estimateSequence(from: frames, smoothingWindow: 3)

        // All frames should be classified as .address, not .toeUp
        for (i, estimate) in estimates.enumerated() {
            #expect(
                estimate.phase == .address,
                "Frame \(i) classified as \(estimate.phase.displayName) instead of address"
            )
        }
    }

    @Test("Single address frame is classified correctly")
    func singleAddressFrame() {
        let estimator = PoseBasedPhaseEstimator(minKeypointConfidence: 0.3, isLeftHanded: false)

        let frame = makeAddressKeypoints(frameIndex: 0, handsTrailOffset: 0.02)
        let estimate = estimator.estimatePhase(from: frame)

        #expect(estimate != nil, "Should produce an estimate")
        #expect(estimate?.phase == .address, "Should classify as address, got \(estimate?.phase.displayName ?? "nil")")
    }

    @Test("Address with hands centered classified correctly")
    func addressHandsCentered() {
        let estimator = PoseBasedPhaseEstimator(minKeypointConfidence: 0.3, isLeftHanded: false)

        let frame = makeAddressKeypoints(frameIndex: 0, handsTrailOffset: 0.0)
        let estimate = estimator.estimatePhase(from: frame)

        #expect(estimate != nil)
        #expect(estimate?.phase == .address)
    }

    @Test("Left-handed address classified correctly")
    func leftHandedAddress() {
        let estimator = PoseBasedPhaseEstimator(minKeypointConfidence: 0.3, isLeftHanded: true)

        // For left-handed, trail-side is flipped (left = trail)
        let frame = makeAddressKeypoints(frameIndex: 0, handsTrailOffset: -0.03)
        let estimate = estimator.estimatePhase(from: frame)

        #expect(estimate != nil)
        #expect(estimate?.phase == .address, "Left-handed address should classify as address")
    }
}
