// MARK: - SkeletonNormalizerTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for SkeletonNormalizer:
// - Bone length normalization to Drillis & Contini (1966) reference proportions
// - Direction preservation (angles unchanged, only lengths replaced)
// - Left/right symmetry enforcement
// - Edge cases (degenerate bones, empty frames, single joint)

@testable import FlushedGolfCore
import Foundation
import simd
import Testing

// MARK: - SkeletonNormalizerTests

@Suite("Skeleton Normalizer Tests")
struct SkeletonNormalizerTests {
    // MARK: - Test Helpers

    /// Default person height for tests (1.75m average adult golfer)
    private let defaultHeight: Float = 1.75

    /// Reference bone proportions (fraction of height) matching SkeletonNormalizer.referenceBones
    private let referenceFractions: [(parent: JointIndex, child: JointIndex, fraction: Float)] = [
        (.pelvis, .spine, 0.130),
        (.spine, .chest, 0.075),
        (.chest, .neck, 0.120),
        (.neck, .head, 0.063),
        (.chest, .leftShoulder, 0.105),
        (.chest, .rightShoulder, 0.105),
        (.leftShoulder, .leftElbow, 0.168),
        (.leftElbow, .leftWrist, 0.145),
        (.rightShoulder, .rightElbow, 0.168),
        (.rightElbow, .rightWrist, 0.145),
        (.pelvis, .leftHip, 0.076),
        (.pelvis, .rightHip, 0.076),
        (.leftHip, .leftKnee, 0.245),
        (.leftKnee, .leftAnkle, 0.237),
        (.rightHip, .rightKnee, 0.245),
        (.rightKnee, .rightAnkle, 0.237),
        (.leftAnkle, .leftToe, 0.058),
        (.rightAnkle, .rightToe, 0.058),
    ]

    /// Create a Joint3D at a given position with default confidence.
    private func joint(at position: SIMD3<Float>, confidence: Float = 0.9) -> Joint3D {
        Joint3D(position: position, confidence: confidence)
    }

    /// Create a full 19-joint skeleton with known positions.
    /// Positions are designed to form a plausible standing skeleton
    /// with intentionally imperfect bone lengths for normalization testing.
    private func makeTestSkeleton(scale: Float = 1.0) -> [Joint3D] {
        var joints = [Joint3D](repeating: Joint3D(position: .zero, confidence: 0.9), count: 19)

        // Root (pelvis) at origin
        joints[JointIndex.pelvis.rawValue] = joint(at: SIMD3<Float>(0, 1.0, 0) * scale)

        // Hips: asymmetric on purpose (normalizer should fix)
        joints[JointIndex.leftHip.rawValue] = joint(at: SIMD3<Float>(-0.15, 0.98, 0) * scale)
        joints[JointIndex.rightHip.rawValue] = joint(at: SIMD3<Float>(0.12, 0.98, 0) * scale)

        // Spine chain
        joints[JointIndex.spine.rawValue] = joint(at: SIMD3<Float>(0, 1.25, 0) * scale)
        joints[JointIndex.chest.rawValue] = joint(at: SIMD3<Float>(0, 1.40, 0) * scale)
        joints[JointIndex.neck.rawValue] = joint(at: SIMD3<Float>(0, 1.60, 0) * scale)
        joints[JointIndex.head.rawValue] = joint(at: SIMD3<Float>(0, 1.72, 0) * scale)

        // Shoulders: asymmetric on purpose
        joints[JointIndex.leftShoulder.rawValue] = joint(at: SIMD3<Float>(-0.22, 1.40, 0) * scale)
        joints[JointIndex.rightShoulder.rawValue] = joint(at: SIMD3<Float>(0.18, 1.40, 0) * scale)

        // Arms
        joints[JointIndex.leftElbow.rawValue] = joint(at: SIMD3<Float>(-0.22, 1.10, 0) * scale)
        joints[JointIndex.leftWrist.rawValue] = joint(at: SIMD3<Float>(-0.22, 0.85, 0) * scale)
        joints[JointIndex.rightElbow.rawValue] = joint(at: SIMD3<Float>(0.18, 1.12, 0) * scale)
        joints[JointIndex.rightWrist.rawValue] = joint(at: SIMD3<Float>(0.18, 0.87, 0) * scale)

        // Legs
        joints[JointIndex.leftKnee.rawValue] = joint(at: SIMD3<Float>(-0.15, 0.55, 0) * scale)
        joints[JointIndex.leftAnkle.rawValue] = joint(at: SIMD3<Float>(-0.15, 0.10, 0) * scale)
        joints[JointIndex.rightKnee.rawValue] = joint(at: SIMD3<Float>(0.12, 0.53, 0) * scale)
        joints[JointIndex.rightAnkle.rawValue] = joint(at: SIMD3<Float>(0.12, 0.08, 0) * scale)

        // Toes
        joints[JointIndex.leftToe.rawValue] = joint(at: SIMD3<Float>(-0.05, 0.08, 0) * scale)
        joints[JointIndex.rightToe.rawValue] = joint(at: SIMD3<Float>(0.22, 0.06, 0) * scale)

        return joints
    }

    /// Create a FrameKeypoints3D from joints.
    private func makeFrame(joints: [Joint3D], frameIndex: Int = 0) -> FrameKeypoints3D {
        let pelvisPos = joints[JointIndex.pelvis.rawValue].position
        return FrameKeypoints3D(
            keypoints2DId: UUID(),
            frameIndex: frameIndex,
            timestamp: Double(frameIndex) / 30.0,
            joints: joints,
            rootPosition: pelvisPos,
            rootOrientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            reconstructionConfidence: 0.9
        )
    }

    /// Compute bone length between two joints.
    private func boneLength(_ joints: [Joint3D], from: JointIndex, to: JointIndex) -> Float {
        simd_distance(joints[from.rawValue].position, joints[to.rawValue].position)
    }

    /// Compute bone direction (unit vector) between two joints.
    private func boneDirection(_ joints: [Joint3D], from: JointIndex, to: JointIndex) -> SIMD3<Float> {
        let vec = joints[to.rawValue].position - joints[from.rawValue].position
        let len = simd_length(vec)
        guard len > 0.001 else { return .zero }
        return vec / len
    }

    // MARK: - Initialization

    @Test("Default person height is 1.75m")
    func defaultPersonHeight() {
        let normalizer = SkeletonNormalizer()
        #expect(normalizer.personHeight == 1.75)
    }

    @Test("Custom person height is preserved")
    func customHeight() {
        let normalizer = SkeletonNormalizer(personHeight: 1.85)
        #expect(normalizer.personHeight == 1.85)
    }

    // MARK: - Bone Length Normalization

    @Test("All reference bones are normalized to exact expected lengths")
    func boneLengthsMatchReference() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])

        let normalizedJoints = result[0].joints

        for bone in referenceFractions {
            let expectedLength = bone.fraction * defaultHeight
            let actualLength = boneLength(normalizedJoints, from: bone.parent, to: bone.child)
            #expect(
                abs(actualLength - expectedLength) < 0.001,
                "Bone \(bone.parent.name)->\(bone.child.name): expected \(expectedLength)m, got \(actualLength)m"
            )
        }
    }

    @Test("Left/right bone pairs have identical lengths after normalization")
    func leftRightSymmetry() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])
        let joints = result[0].joints

        // Hips
        let leftHipLen = boneLength(joints, from: .pelvis, to: .leftHip)
        let rightHipLen = boneLength(joints, from: .pelvis, to: .rightHip)
        #expect(abs(leftHipLen - rightHipLen) < 0.0001, "Hip lengths should be symmetric")

        // Shoulders
        let leftShoulderLen = boneLength(joints, from: .chest, to: .leftShoulder)
        let rightShoulderLen = boneLength(joints, from: .chest, to: .rightShoulder)
        #expect(abs(leftShoulderLen - rightShoulderLen) < 0.0001, "Shoulder lengths should be symmetric")

        // Upper arms
        let leftUpperArm = boneLength(joints, from: .leftShoulder, to: .leftElbow)
        let rightUpperArm = boneLength(joints, from: .rightShoulder, to: .rightElbow)
        #expect(abs(leftUpperArm - rightUpperArm) < 0.0001, "Upper arm lengths should be symmetric")

        // Forearms
        let leftForearm = boneLength(joints, from: .leftElbow, to: .leftWrist)
        let rightForearm = boneLength(joints, from: .rightElbow, to: .rightWrist)
        #expect(abs(leftForearm - rightForearm) < 0.0001, "Forearm lengths should be symmetric")

        // Thighs
        let leftThigh = boneLength(joints, from: .leftHip, to: .leftKnee)
        let rightThigh = boneLength(joints, from: .rightHip, to: .rightKnee)
        #expect(abs(leftThigh - rightThigh) < 0.0001, "Thigh lengths should be symmetric")

        // Shanks
        let leftShank = boneLength(joints, from: .leftKnee, to: .leftAnkle)
        let rightShank = boneLength(joints, from: .rightKnee, to: .rightAnkle)
        #expect(abs(leftShank - rightShank) < 0.0001, "Shank lengths should be symmetric")

        // Toes
        let leftToe = boneLength(joints, from: .leftAnkle, to: .leftToe)
        let rightToe = boneLength(joints, from: .rightAnkle, to: .rightToe)
        #expect(abs(leftToe - rightToe) < 0.0001, "Toe lengths should be symmetric")
    }

    // MARK: - Direction Preservation

    @Test("Bone directions are approximately preserved after normalization")
    func directionsPreserved() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let originalJoints = makeTestSkeleton()
        let frame = makeFrame(joints: originalJoints)
        let result = normalizer.normalize(frames: [frame])
        let normalizedJoints = result[0].joints

        // The normalizer walks the kinematic chain from pelvis outward, preserving
        // the direction from each (already-repositioned) parent to the (not-yet-moved)
        // child. For root-level bones (pelvis→spine, pelvis→hip) the parent doesn't
        // move, so original directions are preserved exactly. For deeper bones
        // (ankle→toe), the parent shifts due to earlier normalization steps, so
        // the direction from the *original* parent to *original* child is only
        // approximately preserved. This is correct kinematic chain behavior (BLAPose).
        //
        // Tolerance of 0.10 accommodates the worst case: toes at chain depth 4
        // where accumulated parent repositioning maximally shifts the direction.
        for bone in referenceFractions {
            let origDir = boneDirection(originalJoints, from: bone.parent, to: bone.child)
            let normDir = boneDirection(normalizedJoints, from: bone.parent, to: bone.child)

            // Skip degenerate bones
            guard simd_length(origDir) > 0.5 else { continue }

            let dotProduct = simd_dot(origDir, normDir)
            #expect(
                dotProduct > 0.90,
                "Direction should be approximately preserved for \(bone.parent.name)->\(bone.child.name): dot=\(dotProduct)"
            )
        }
    }

    @Test("Pelvis position is unchanged after normalization")
    func pelvisUnchanged() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let originalJoints = makeTestSkeleton()
        let frame = makeFrame(joints: originalJoints)
        let result = normalizer.normalize(frames: [frame])
        let normalizedJoints = result[0].joints

        let origPelvis = originalJoints[JointIndex.pelvis.rawValue].position
        let normPelvis = normalizedJoints[JointIndex.pelvis.rawValue].position

        #expect(simd_distance(origPelvis, normPelvis) < 0.0001, "Pelvis should not move")
    }

    // MARK: - Height Scaling

    @Test("Bone lengths scale linearly with person height")
    func heightScaling() {
        let height1: Float = 1.60
        let height2: Float = 1.90
        let normalizer1 = SkeletonNormalizer(personHeight: height1)
        let normalizer2 = SkeletonNormalizer(personHeight: height2)

        let frame = makeFrame(joints: makeTestSkeleton())
        let result1 = normalizer1.normalize(frames: [frame])
        let result2 = normalizer2.normalize(frames: [frame])

        // Check a few bones
        let thighLen1 = boneLength(result1[0].joints, from: .leftHip, to: .leftKnee)
        let thighLen2 = boneLength(result2[0].joints, from: .leftHip, to: .leftKnee)

        let expectedRatio = height2 / height1
        let actualRatio = thighLen2 / thighLen1
        #expect(
            abs(actualRatio - expectedRatio) < 0.001,
            "Bone lengths should scale linearly with height: expected \(expectedRatio), got \(actualRatio)"
        )
    }

    @Test("Normalizer with 1.75m height produces thigh length of 0.4288m (0.245 * 1.75)")
    func specificBoneLengthCheck() {
        let normalizer = SkeletonNormalizer(personHeight: 1.75)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])

        let thighLength = boneLength(result[0].joints, from: .leftHip, to: .leftKnee)
        let expected: Float = 0.245 * 1.75 // = 0.42875
        #expect(abs(thighLength - expected) < 0.001, "Thigh: expected \(expected), got \(thighLength)")
    }

    // MARK: - Temporal Consistency

    @Test("Bone lengths are identical across all frames")
    func temporalConsistency() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)

        // Create 5 frames with slightly different skeletons (simulating model noise)
        var frames: [FrameKeypoints3D] = []
        for i in 0 ..< 5 {
            var joints = makeTestSkeleton()
            // Add noise to some joints
            let noiseScale: Float = 0.02 * Float(i)
            joints[JointIndex.leftWrist.rawValue] = joint(
                at: joints[JointIndex.leftWrist.rawValue].position + SIMD3<Float>(noiseScale, -noiseScale, 0)
            )
            joints[JointIndex.head.rawValue] = joint(
                at: joints[JointIndex.head.rawValue].position + SIMD3<Float>(0, noiseScale, 0)
            )
            frames.append(makeFrame(joints: joints, frameIndex: i))
        }

        let result = normalizer.normalize(frames: frames)

        // All frames should have identical bone lengths
        let referenceThigh = boneLength(result[0].joints, from: .leftHip, to: .leftKnee)
        for i in 1 ..< result.count {
            let thigh = boneLength(result[i].joints, from: .leftHip, to: .leftKnee)
            #expect(
                abs(thigh - referenceThigh) < 0.0001,
                "Frame \(i) thigh length should match frame 0: \(thigh) vs \(referenceThigh)"
            )
        }
    }

    // MARK: - Edge Cases

    @Test("Empty frames array returns empty result")
    func emptyFrames() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let result = normalizer.normalize(frames: [])
        #expect(result.isEmpty)
    }

    @Test("Degenerate bones (zero length) are skipped gracefully")
    func degenerateBone() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        var joints = makeTestSkeleton()

        // Put spine at same position as pelvis (degenerate bone)
        joints[JointIndex.spine.rawValue] = joint(at: joints[JointIndex.pelvis.rawValue].position)

        let frame = makeFrame(joints: joints)
        let result = normalizer.normalize(frames: [frame])
        let normalizedJoints = result[0].joints

        // Spine should remain at pelvis position (skip guard)
        let spinePos = normalizedJoints[JointIndex.spine.rawValue].position
        let pelvisPos = normalizedJoints[JointIndex.pelvis.rawValue].position
        #expect(simd_distance(spinePos, pelvisPos) < 0.002, "Degenerate bone should be skipped")

        // Other bones should still be normalized
        let thighLen = boneLength(normalizedJoints, from: .leftHip, to: .leftKnee)
        let expectedThigh: Float = 0.245 * defaultHeight
        #expect(abs(thighLen - expectedThigh) < 0.001, "Non-degenerate bones should still normalize")
    }

    @Test("Single frame normalizes correctly")
    func singleFrame() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])

        #expect(result.count == 1)
        let forearmLen = boneLength(result[0].joints, from: .leftElbow, to: .leftWrist)
        let expected: Float = 0.145 * defaultHeight
        #expect(abs(forearmLen - expected) < 0.001)
    }

    // MARK: - Frame Metadata Preservation

    @Test("Frame metadata is preserved after normalization")
    func metadataPreserved() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let joints = makeTestSkeleton()
        let frame = FrameKeypoints3D(
            keypoints2DId: UUID(),
            frameIndex: 42,
            timestamp: 1.4,
            joints: joints,
            rootPosition: joints[JointIndex.pelvis.rawValue].position,
            rootOrientation: simd_quatf(angle: .pi / 4, axis: SIMD3<Float>(0, 1, 0)),
            reconstructionConfidence: 0.85,
            isTemporallySmoothed: true,
            temporalWindowSize: 81
        )

        let result = normalizer.normalize(frames: [frame])
        let normalized = result[0]

        #expect(normalized.frameIndex == 42)
        #expect(normalized.timestamp == 1.4)
        #expect(normalized.reconstructionConfidence == 0.85)
        #expect(normalized.isTemporallySmoothed == true)
        #expect(normalized.temporalWindowSize == 81)
        #expect(normalized.keypoints2DId == frame.keypoints2DId)
    }

    @Test("Joint confidence is preserved after normalization")
    func confidencePreserved() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        var joints = makeTestSkeleton()
        // Set specific confidence values
        joints[JointIndex.leftWrist.rawValue] = Joint3D(
            position: joints[JointIndex.leftWrist.rawValue].position,
            confidence: 0.42
        )
        joints[JointIndex.head.rawValue] = Joint3D(
            position: joints[JointIndex.head.rawValue].position,
            confidence: 0.95
        )

        let frame = makeFrame(joints: joints)
        let result = normalizer.normalize(frames: [frame])

        #expect(result[0].joints[JointIndex.leftWrist.rawValue].confidence == 0.42)
        #expect(result[0].joints[JointIndex.head.rawValue].confidence == 0.95)
    }

    @Test("Joint isEstimated flag is preserved after normalization")
    func isEstimatedPreserved() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        var joints = makeTestSkeleton()
        joints[JointIndex.leftWrist.rawValue] = Joint3D(
            position: joints[JointIndex.leftWrist.rawValue].position,
            confidence: 0.5,
            isEstimated: true
        )

        let frame = makeFrame(joints: joints)
        let result = normalizer.normalize(frames: [frame])

        #expect(result[0].joints[JointIndex.leftWrist.rawValue].isEstimated == true)
        #expect(result[0].joints[JointIndex.pelvis.rawValue].isEstimated == false)
    }

    // MARK: - Root Position Update

    @Test("Root position is updated to match normalized pelvis")
    func rootPositionUpdated() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])

        let pelvisPos = result[0].joints[JointIndex.pelvis.rawValue].position
        let rootPos = result[0].rootPosition
        #expect(simd_distance(pelvisPos, rootPos) < 0.0001, "Root position should match pelvis")
    }

    // MARK: - Kinematic Chain Propagation

    @Test("Parent corrections propagate to children (spine chain)")
    func spineChainPropagation() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])
        let joints = result[0].joints

        // Verify the full spine chain adds up correctly
        let pelvisToSpine = boneLength(joints, from: .pelvis, to: .spine)
        let spineToChest = boneLength(joints, from: .spine, to: .chest)
        let chestToNeck = boneLength(joints, from: .chest, to: .neck)
        let neckToHead = boneLength(joints, from: .neck, to: .head)

        let totalSpine = pelvisToSpine + spineToChest + chestToNeck + neckToHead
        let expectedTotal = (0.130 + 0.075 + 0.120 + 0.063) * defaultHeight

        #expect(
            abs(totalSpine - expectedTotal) < 0.001,
            "Total spine chain: expected \(expectedTotal), got \(totalSpine)"
        )
    }

    @Test("Shoulder bones branch correctly from normalized chest position")
    func shoulderBranching() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])
        let joints = result[0].joints

        // Both shoulders should be at the same distance from chest
        let leftShoulderDist = boneLength(joints, from: .chest, to: .leftShoulder)
        let rightShoulderDist = boneLength(joints, from: .chest, to: .rightShoulder)
        let expectedDist = 0.105 * defaultHeight

        #expect(abs(leftShoulderDist - expectedDist) < 0.001)
        #expect(abs(rightShoulderDist - expectedDist) < 0.001)
    }

    // MARK: - Non-Trivial Pose

    @Test("Normalizer handles a rotated/twisted pose correctly")
    func rotatedPose() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        var joints = makeTestSkeleton()

        // Rotate left arm forward in Z (simulating a golf swing)
        joints[JointIndex.leftElbow.rawValue] = joint(at: SIMD3<Float>(-0.22, 1.20, -0.20))
        joints[JointIndex.leftWrist.rawValue] = joint(at: SIMD3<Float>(-0.15, 1.05, -0.35))

        let frame = makeFrame(joints: joints)
        let result = normalizer.normalize(frames: [frame])
        let normalizedJoints = result[0].joints

        // Bone lengths should be correct
        let upperArm = boneLength(normalizedJoints, from: .leftShoulder, to: .leftElbow)
        let forearm = boneLength(normalizedJoints, from: .leftElbow, to: .leftWrist)
        #expect(abs(upperArm - 0.168 * defaultHeight) < 0.001)
        #expect(abs(forearm - 0.145 * defaultHeight) < 0.001)

        // Direction from shoulder to elbow should still point forward-down
        let dir = boneDirection(normalizedJoints, from: .leftShoulder, to: .leftElbow)
        #expect(dir.z < 0, "Elbow should be in front of shoulder (negative Z)")
    }

    // MARK: - Drillis & Contini Reference Validation

    @Test("Spine chain is 38.8% of total height")
    func spineChainProportion() {
        let normalizer = SkeletonNormalizer(personHeight: 1.75)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])
        let joints = result[0].joints

        let spineTotal = boneLength(joints, from: .pelvis, to: .spine)
            + boneLength(joints, from: .spine, to: .chest)
            + boneLength(joints, from: .chest, to: .neck)
            + boneLength(joints, from: .neck, to: .head)

        let proportion = spineTotal / 1.75
        let expected: Float = 0.130 + 0.075 + 0.120 + 0.063 // = 0.388
        #expect(abs(proportion - expected) < 0.001, "Spine chain should be 38.8% of height")
    }

    @Test("Thigh to shank ratio matches anatomical reference (~1.034)")
    func thighShankRatio() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])
        let joints = result[0].joints

        let thigh = boneLength(joints, from: .leftHip, to: .leftKnee)
        let shank = boneLength(joints, from: .leftKnee, to: .leftAnkle)
        let ratio = thigh / shank
        let expectedRatio: Float = 0.245 / 0.237 // ≈ 1.0338

        #expect(abs(ratio - expectedRatio) < 0.001, "Thigh/shank ratio: expected \(expectedRatio), got \(ratio)")
    }

    @Test("Upper arm to forearm ratio matches anatomical reference (~1.159)")
    func upperArmForearmRatio() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])
        let joints = result[0].joints

        let upperArm = boneLength(joints, from: .leftShoulder, to: .leftElbow)
        let forearm = boneLength(joints, from: .leftElbow, to: .leftWrist)
        let ratio = upperArm / forearm
        let expectedRatio: Float = 0.168 / 0.145 // ≈ 1.1586

        #expect(
            abs(ratio - expectedRatio) < 0.001,
            "Upper arm/forearm ratio: expected \(expectedRatio), got \(ratio)"
        )
    }

    // MARK: - Idempotency

    @Test("Normalizing an already-normalized skeleton produces identical output")
    func idempotent() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let frame = makeFrame(joints: makeTestSkeleton())
        let firstPass = normalizer.normalize(frames: [frame])
        let secondPass = normalizer.normalize(frames: firstPass)

        let joints1 = firstPass[0].joints
        let joints2 = secondPass[0].joints

        // Only check body joints (0-18). JointIndex includes club joints (19-23)
        // which are not part of the test skeleton.
        for idx in JointIndex.allCases where idx.rawValue < joints1.count {
            let dist = simd_distance(joints1[idx.rawValue].position, joints2[idx.rawValue].position)
            #expect(
                dist < 0.0001,
                "\(idx.name) moved \(dist)m between passes — should be idempotent"
            )
        }
    }

    // MARK: - Additional Edge Cases

    @Test("Empty joints array does not crash and preserves fallback rootPosition")
    func emptyJointsArray() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let fallbackRoot = SIMD3<Float>(1.0, 2.0, 3.0)
        let frame = FrameKeypoints3D(
            keypoints2DId: UUID(),
            frameIndex: 0,
            timestamp: 0,
            joints: [],
            rootPosition: fallbackRoot,
            rootOrientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            reconstructionConfidence: 0.9
        )

        let result = normalizer.normalize(frames: [frame])
        #expect(result.count == 1)
        #expect(result[0].joints.isEmpty)
        // rootPosition falls back to frame.rootPosition when joints array too short for pelvis
        #expect(simd_distance(result[0].rootPosition, fallbackRoot) < 0.0001)
    }

    @Test("All joints at origin: no crash, bones skipped due to degenerate guard")
    func allJointsAtOrigin() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        let joints = [Joint3D](repeating: Joint3D(position: .zero, confidence: 0.9), count: 19)
        let frame = makeFrame(joints: joints)

        let result = normalizer.normalize(frames: [frame])
        #expect(result.count == 1)

        // All joints should remain at origin (all bones degenerate, all skipped).
        // Only check body joints (0-18); JointIndex includes club joints (19-23).
        for idx in JointIndex.allCases where idx.rawValue < result[0].joints.count {
            let pos = result[0].joints[idx.rawValue].position
            #expect(
                simd_length(pos) < 0.0001,
                "\(idx.name) should stay at origin but is at \(pos)"
            )
        }
    }

    @Test("Zero person height collapses all children onto parents")
    func zeroHeight() {
        let normalizer = SkeletonNormalizer(personHeight: 0)
        let frame = makeFrame(joints: makeTestSkeleton())
        let result = normalizer.normalize(frames: [frame])
        let joints = result[0].joints

        // With height=0, referenceLength=0 for all bones, so children collapse to parent positions
        // Check spine chain: spine should be at pelvis position
        let pelvisPos = joints[JointIndex.pelvis.rawValue].position
        let spinePos = joints[JointIndex.spine.rawValue].position
        #expect(simd_distance(pelvisPos, spinePos) < 0.0001, "Spine should collapse onto pelvis")
    }

    @Test("Multi-frame output count matches input count")
    func multiFrameCount() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        var frames: [FrameKeypoints3D] = []
        for i in 0 ..< 10 {
            frames.append(makeFrame(joints: makeTestSkeleton(), frameIndex: i))
        }
        let result = normalizer.normalize(frames: frames)
        #expect(result.count == 10)
    }

    @Test("Joint velocity is preserved through normalization")
    func velocityPreserved() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        var joints = makeTestSkeleton()
        let testVelocity = SIMD3<Float>(1.5, -0.3, 0.7)
        joints[JointIndex.leftElbow.rawValue] = Joint3D(
            position: joints[JointIndex.leftElbow.rawValue].position,
            velocity: testVelocity,
            confidence: 0.9
        )

        let frame = makeFrame(joints: joints)
        let result = normalizer.normalize(frames: [frame])

        let outputVelocity = result[0].joints[JointIndex.leftElbow.rawValue].velocity
        #expect(outputVelocity != nil)
        if let vel = outputVelocity {
            #expect(simd_distance(vel, testVelocity) < 0.0001, "Velocity should be preserved")
        }
    }

    @Test("Fewer than 19 joints: partial normalization, no crash")
    func partialJointArray() {
        let normalizer = SkeletonNormalizer(personHeight: defaultHeight)
        // Only 10 joints (indices 0-9: pelvis, leftHip, rightHip, spine, leftKnee, rightKnee, chest, leftAnkle,
        // rightAnkle, neck)
        let fullJoints = makeTestSkeleton()
        let partialJoints = Array(fullJoints.prefix(10))

        let frame = makeFrame(joints: partialJoints)
        let result = normalizer.normalize(frames: [frame])

        #expect(result[0].joints.count == 10)

        // Bones within range should be normalized
        let spineLen = boneLength(result[0].joints, from: .pelvis, to: .spine)
        let expectedSpine: Float = 0.130 * defaultHeight
        #expect(abs(spineLen - expectedSpine) < 0.001, "In-range bone should normalize")
    }
}
