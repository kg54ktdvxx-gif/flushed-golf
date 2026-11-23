// MARK: - SkeletonNormalizer.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Normalizes 3D skeleton bone lengths to anthropometric reference proportions.
//
// 3D pose lifting models (MotionAGFormer, MotionBERT) predict good joint ANGLES
// (the pose) but noisy BONE LENGTHS (the morphology). The angles encode the golf
// swing; the bone lengths should come from human anatomy, not from the model.
//
// For each frame, we walk the kinematic tree from pelvis outward, preserving the
// model's learned bone DIRECTIONS while replacing bone LENGTHS with reference
// values parameterized by person height.
//
// This fixes:
// - Scale overshoot (everything scaled to correct meters)
// - Shoulder/hip width ratio (reference has correct taper)
// - Left/right asymmetry (reference is symmetric)
// - Temporal bone length jitter (reference is constant across frames)
//
// Sources:
// - Drillis & Contini (1966) — body segment proportions as fraction of height
// - Wang et al. (PMC8198914) — H3.6M hip joint distance (264.9mm)
// - BLAPose (ACCV 2024) — bone direction/length decomposition approach

import Foundation
import simd

// MARK: - SkeletonNormalizer

public struct SkeletonNormalizer: Sendable {
    // MARK: - Properties

    /// Person height in meters (used to compute reference bone lengths).
    public let personHeight: Float

    // MARK: - Reference Skeleton

    /// Kinematic chain with reference bone proportions (fraction of total body height).
    ///
    /// Order matters: parent joints are processed before children, so corrections
    /// propagate outward from the root (pelvis).
    ///
    /// Proportions derived from:
    /// - Drillis & Contini (1966) for limb segments
    /// - H3.6M mean hip width from Wang et al. (PMC8198914)
    /// - Spine chain fitted to 38.8% of height (H3.6M-validated sub-segments)
    private static let referenceBones: [(parent: JointIndex, child: JointIndex, fraction: Float)] = [
        // Spine chain (total = 38.8% of height)
        (.pelvis, .spine, 0.130), // Lower spine (pelvis to L1/T12 junction)
        (.spine, .chest, 0.075), // Upper spine (T12 to T1/shoulder level)
        (.chest, .neck, 0.120), // Neck through nose level
        (.neck, .head, 0.063), // Nose to vertex

        // Shoulders (lateral, from thorax to shoulder joint center)
        (.chest, .leftShoulder, 0.105), // Half of biacromial breadth
        (.chest, .rightShoulder, 0.105),

        // Arms
        (.leftShoulder, .leftElbow, 0.168), // Upper arm
        (.leftElbow, .leftWrist, 0.145), // Forearm
        (.rightShoulder, .rightElbow, 0.168),
        (.rightElbow, .rightWrist, 0.145),

        // Hips (lateral, from pelvis center to hip joint)
        // H3.6M mean: 264.9mm total → 132.5mm per side → 0.076 of 1.74m avg subject
        (.pelvis, .leftHip, 0.076),
        (.pelvis, .rightHip, 0.076),

        // Legs
        (.leftHip, .leftKnee, 0.245), // Thigh
        (.leftKnee, .leftAnkle, 0.237), // Shank
        (.rightHip, .rightKnee, 0.245),
        (.rightKnee, .rightAnkle, 0.237),

        // Toes (synthetic joints, small forward offset from ankle)
        (.leftAnkle, .leftToe, 0.058),
        (.rightAnkle, .rightToe, 0.058),
    ]

    // MARK: - Initialization

    /// Create a normalizer for the given person height.
    ///
    /// - Parameter personHeight: Height in meters. Default 1.75m (average adult golfer).
    public init(personHeight: Float = 1.75) {
        self.personHeight = personHeight
    }

    // MARK: - Public API

    /// Normalize all frames to reference skeleton proportions.
    ///
    /// Preserves the model's learned joint angles (pose) while replacing bone lengths
    /// with anatomically correct reference values.
    ///
    /// - Parameter frames: Raw 3D pose frames from model inference
    /// - Returns: Frames with normalized bone lengths
    public func normalize(frames: [FrameKeypoints3D]) -> [FrameKeypoints3D] {
        let result = frames.map { normalizeFrame($0) }

        FGLog.pipeline.info(
            "SkeletonNormalizer: normalized \(result.count) frames (height=\(String(format: "%.2f", self.personHeight))m, \(Self.referenceBones.count) bones)"
        )

        return result
    }

    // MARK: - Private

    private func normalizeFrame(_ frame: FrameKeypoints3D) -> FrameKeypoints3D {
        var joints = frame.joints

        for bone in Self.referenceBones {
            let parentIdx = bone.parent.rawValue
            let childIdx = bone.child.rawValue
            guard parentIdx < joints.count, childIdx < joints.count else { continue }

            let parentPos = joints[parentIdx].position
            let childPos = joints[childIdx].position
            let boneVector = childPos - parentPos
            let currentLength = simd_length(boneVector)

            // Skip degenerate bones (parent and child at same position)
            guard currentLength > 0.001 else { continue }

            let referenceLength = bone.fraction * personHeight
            let direction = boneVector / currentLength
            let newChildPos = parentPos + direction * referenceLength

            joints[childIdx] = Joint3D(
                position: newChildPos,
                velocity: joints[childIdx].velocity,
                confidence: joints[childIdx].confidence,
                isEstimated: joints[childIdx].isEstimated
            )
        }

        // Rebuild frame with normalized joints
        let pelvisIdx = JointIndex.pelvis.rawValue
        let rootPos = pelvisIdx < joints.count ? joints[pelvisIdx].position : frame.rootPosition

        return FrameKeypoints3D(
            keypoints2DId: frame.keypoints2DId,
            frameIndex: frame.frameIndex,
            timestamp: frame.timestamp,
            joints: joints,
            rootPosition: rootPos,
            rootOrientation: frame.rootOrientation,
            reconstructionConfidence: frame.reconstructionConfidence,
            club: frame.club,
            swingPlane: frame.swingPlane,
            isTemporallySmoothed: frame.isTemporallySmoothed,
            temporalWindowSize: frame.temporalWindowSize
        )
    }
}
