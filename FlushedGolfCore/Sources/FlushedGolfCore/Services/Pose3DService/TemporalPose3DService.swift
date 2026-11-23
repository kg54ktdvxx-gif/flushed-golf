// MARK: - TemporalPose3DService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Temporal lifting with bone length constraints
// V2: Add learned depth priors from golf swing data
// V3: Add multi-hypothesis generation
// V4: iOS 26/Swift 6.2 - Replaced @unchecked Sendable with Mutex for thread safety

import Foundation
import os.log
import simd
import Synchronization

private let pose3DLogger = Logger(subsystem: "com.flushedgolf.core", category: "Pose3D")

// MARK: - TemporalPose3DService

/// Production implementation of Pose3DService using temporal lifting.
///
/// This service lifts 2D poses to 3D using:
/// 1. Baseline depth estimation from anthropometric priors
/// 2. Temporal smoothing for consistency
/// 3. Bone length constraint enforcement
/// 4. View-specific depth priors for golf swings
///
/// # Algorithm Overview
///
/// The lifting process follows these steps:
///
/// 1. **Initial Depth Estimate**: For each joint, estimate depth based on
///    typical human proportions and the camera view. Arms at sides have
///    depth ≈ torso depth. Hands at address have depth ≈ ball position.
///
/// 2. **Temporal Propagation**: Use motion continuity to refine depths.
///    If a joint moved in 2D, estimate how much was lateral vs depth motion
///    based on biomechanical constraints.
///
/// 3. **Bone Length Enforcement**: Iteratively adjust joint positions so
///    bone lengths match the person's anatomy. This is the key to resolving
///    depth ambiguity - if the elbow appears closer to shoulder in 2D,
///    it must have moved in depth.
///
/// 4. **Final Smoothing**: Apply temporal filter to remove any remaining
///    jitter while preserving rapid downswing motion.
///
/// # Thread Safety (iOS 26 / Swift 6.2)
/// Uses Synchronization.Mutex for thread-safe access to mutable state.
@available(iOS 18, macOS 14, watchOS 11, *)
public final class TemporalPose3DService: Pose3DService, Sendable {
    // MARK: - Properties

    /// Reference bone lengths (estimated from first frame or provided)
    /// Thread-safe access via Mutex
    private let referenceBoneLengthsStorage = Mutex<[Bone3DConnection: Float]?>(nil)

    /// Processing queue for background work
    private let processingQueue = DispatchQueue(
        label: "com.flushedgolf.pose3d",
        qos: .userInitiated
    )

    // MARK: - Initialization

    public init() {}

    // MARK: - Pose3DService Implementation

    public func liftTo3D(
        frames2D: [FrameKeypoints],
        options: Pose3DLiftingOptions
    ) async throws -> [FrameKeypoints3D] {
        guard !frames2D.isEmpty else {
            pose3DLogger.error("🦴 [Pose3D] liftTo3D failed: empty input")
            throw Pose3DServiceError.emptyInput
        }

        pose3DLogger.notice("🦴 [Pose3D] liftTo3D started: \(frames2D.count) frames, view=\(options.viewType.rawValue)")

        // Validate temporal window
        if options.temporalWindowSize > frames2D.count {
            pose3DLogger
                .debug("🦴 [Pose3D] Reducing window size from \(options.temporalWindowSize) to \(frames2D.count)")
        }

        var frames3D: [FrameKeypoints3D] = []
        frames3D.reserveCapacity(frames2D.count)

        // Step 1: Initial depth estimation for all frames
        var initialPoses = frames2D.map { frame2D in
            estimateInitialDepths(
                from: frame2D,
                viewType: options.viewType,
                cameraIntrinsics: options.cameraIntrinsics
            )
        }

        // Step 2: Temporal smoothing of depth estimates
        if frames2D.count > 1 {
            initialPoses = applyTemporalDepthSmoothing(
                poses: initialPoses,
                windowSize: min(options.temporalWindowSize, frames2D.count)
            )
        }

        // Step 3: Bone length constraint enforcement
        if options.enforceBoneLengths {
            // Get or estimate reference bone lengths (thread-safe)
            let references = referenceBoneLengthsStorage.withLock { stored -> [Bone3DConnection: Float] in
                if let existing = stored {
                    return existing
                }
                let estimated = estimateBoneLengths(
                    from: initialPoses,
                    personHeight: options.personHeight
                )
                stored = estimated
                return estimated
            }

            initialPoses = enforceBoneLengthsIteratively(
                poses: initialPoses,
                references: references
            )
        }

        // Step 3b: Joint ROM enforcement (prevent hyperextension at elbows/knees)
        initialPoses = enforceJointROMLimits(poses: initialPoses)

        // Step 4: Compute Sequence-Level Swing Plane (Phase 8)
        var sequenceSwingPlane: SwingPlane3D?

        if let addrIdx = options.addressFrameIndex,
           let topIdx = options.topFrameIndex,
           let impactIdx = options.impactFrameIndex {
            // Map frame indices to sequence indices (offsets)
            let firstFrameIdx = frames2D.first?.frameIndex ?? 0
            let addrSeqIdx = addrIdx - firstFrameIdx
            let topSeqIdx = topIdx - firstFrameIdx
            let impactSeqIdx = impactIdx - firstFrameIdx

            if addrSeqIdx >= 0, addrSeqIdx < initialPoses.count,
               topSeqIdx >= 0, topSeqIdx < initialPoses.count,
               impactSeqIdx >= 0, impactSeqIdx < initialPoses.count {
                /// Extract mid-hand positions (average of wrists)
                func getMidHand(_ joints: [Joint3D]) -> SIMD3<Float> {
                    let lWrist = joints[JointIndex.leftWrist.rawValue].position
                    let rWrist = joints[JointIndex.rightWrist.rawValue].position
                    return (lWrist + rWrist) / 2.0
                }

                let addrHand = getMidHand(initialPoses[addrSeqIdx])
                let topHand = getMidHand(initialPoses[topSeqIdx])
                let impactHand = getMidHand(initialPoses[impactSeqIdx])

                let plane = calculateSwingPlane(address: addrHand, top: topHand, impact: impactHand)
                sequenceSwingPlane = SwingPlane3D(centroid: plane.centroid, normal: plane.normal)
            }
        }

        pose3DLogger
            .debug("🦴 [Pose3D] Building 3D frames, swingPlane=\(sequenceSwingPlane != nil ? "computed" : "nil")")

        // Step 5: Build FrameKeypoints3D structures
        for (index, (frame2D, joints3D)) in zip(frames2D, initialPoses).enumerated() {
            // Compute velocities for frames with neighbors
            var jointsWithVelocity: [Joint3D] = []

            for (jointIdx, joint) in joints3D.enumerated() {
                var velocity: SIMD3<Float>?

                if index > 0, index < initialPoses.count - 1 {
                    let prevJoint = initialPoses[index - 1][jointIdx]
                    let nextJoint = initialPoses[index + 1][jointIdx]
                    let dt = Float(frames2D[index + 1].timestamp - frames2D[index - 1].timestamp)

                    if dt > 0 {
                        velocity = (nextJoint.position - prevJoint.position) / dt
                    }
                }

                jointsWithVelocity.append(Joint3D(
                    position: joint.position,
                    velocity: velocity,
                    confidence: joint.confidence,
                    isEstimated: joint.isEstimated
                ))
            }

            // Compute root position and orientation
            let pelvisPos = jointsWithVelocity[JointIndex.pelvis.rawValue].position
            let hipVector = jointsWithVelocity[JointIndex.rightHip.rawValue].position -
                jointsWithVelocity[JointIndex.leftHip.rawValue].position

            let rootOrientation = computeRootOrientation(hipVector: hipVector)

            let frame3D = FrameKeypoints3D(
                keypoints2DId: frame2D.id,
                frameIndex: frame2D.frameIndex,
                timestamp: frame2D.timestamp,
                joints: jointsWithVelocity,
                rootPosition: pelvisPos,
                rootOrientation: rootOrientation,
                reconstructionConfidence: Float(frame2D.overallConfidence),
                swingPlane: sequenceSwingPlane,
                isTemporallySmoothed: options.applyTemporalSmoothing,
                temporalWindowSize: options.temporalWindowSize
            )

            frames3D.append(frame3D)
        }

        // Step 5: Final temporal smoothing on 3D positions
        if options.applyTemporalSmoothing, frames3D.count > 1 {
            frames3D = apply3DTemporalSmoothing(
                frames: frames3D,
                strength: options.smoothingStrength
            )
        }

        pose3DLogger.notice("🦴 [Pose3D] liftTo3D complete: \(frames3D.count) 3D frames generated")
        return frames3D
    }

    public func liftTo3D(
        frame2D: FrameKeypoints,
        options: Pose3DLiftingOptions
    ) async throws -> FrameKeypoints3D {
        // Single frame lifting has no temporal context
        let results = try await liftTo3D(frames2D: [frame2D], options: options)
        return results[0]
    }

    public func applyBoneLengthConstraints(
        frames3D: [FrameKeypoints3D],
        personHeight: Float?
    ) -> [FrameKeypoints3D] {
        // Extract joints for processing
        var allJoints = frames3D.map(\.joints)

        // Get or estimate reference lengths (thread-safe)
        let references = referenceBoneLengthsStorage.withLock { stored -> [Bone3DConnection: Float] in
            if let existing = stored {
                return existing
            }
            return estimateBoneLengths(from: allJoints, personHeight: personHeight)
        }

        // Apply constraints
        allJoints = enforceBoneLengthsIteratively(
            poses: allJoints,
            references: references
        )

        // Rebuild FrameKeypoints3D
        return zip(frames3D, allJoints).map { original, newJoints in
            FrameKeypoints3D(
                keypoints2DId: original.keypoints2DId,
                frameIndex: original.frameIndex,
                timestamp: original.timestamp,
                joints: newJoints,
                rootPosition: newJoints[JointIndex.pelvis.rawValue].position,
                rootOrientation: original.rootOrientation,
                reconstructionConfidence: original.reconstructionConfidence,
                isTemporallySmoothed: original.isTemporallySmoothed,
                temporalWindowSize: original.temporalWindowSize
            )
        }
    }

    /// Lift 2D club detection to 3D using swing plane projection heuristic.
    ///
    /// Projects the 2D club head onto the estimated 3D swing plane.
    /// This assumes the club head lies on the plane defined by hand motion.
    ///
    /// - Parameters:
    ///   - club2D: 2D club detection result
    ///   - handPosition3D: 3D position of the hands (grip)
    ///   - swingPlane: Tuple of (centroid, normal) defining the swing plane
    ///   - cameraIntrinsics: Camera calibration parameters
    /// - Returns: Club3D structure or nil if projection fails
    public func liftClubTo3D(
        club2D: ClubDetection,
        handPosition3D: SIMD3<Float>,
        swingPlane: (centroid: SIMD3<Float>, normal: SIMD3<Float>),
        cameraIntrinsics: CameraIntrinsics
    ) -> Club3D? {
        guard let head2D = club2D.clubHead else { return nil }

        // 1. Construct Ray from Camera (Origin) through Pixel
        let u = Double(head2D.center.x) * Double(cameraIntrinsics.imageWidth)
        let v = Double(head2D.center.y) * Double(cameraIntrinsics.imageHeight)

        let cx = cameraIntrinsics.principalPointX
        let cy = cameraIntrinsics.principalPointY
        let fx = cameraIntrinsics.focalLengthX
        let fy = cameraIntrinsics.focalLengthY

        // Ray direction in Camera space (Z-forward)
        let rayX = Float((u - cx) / fx)
        let rayY = Float(-(v - cy) / fy) // Flip Y (Image down -> World up)
        let rayZ: Float = 1.0

        let rayDir = simd_normalize(SIMD3<Float>(rayX, rayY, rayZ))

        // 2. Intersect Ray with Swing Plane
        // Plane equation: (P - Centroid) . Normal = 0
        // Ray equation: P = Origin + t * RayDir (Origin = 0,0,0)
        // t = (Centroid . Normal) / (RayDir . Normal)

        let numer = simd_dot(swingPlane.centroid, swingPlane.normal)
        let denom = simd_dot(rayDir, swingPlane.normal)

        // Check for parallel ray (or nearly parallel)
        guard abs(denom) > 1e-4 else { return nil }

        let t = numer / denom

        // Check if intersection is behind camera (t < 0)
        guard t > 0 else { return nil }

        let headPosition = rayDir * t

        // 3. Optional: Validate Club Length
        // Standard driver is ~1.15m. If projection results in 3m length,
        // the plane angle might be wrong or club is off-plane.
        // We could clamp it, but for visualization, the plane constraint is smoother.

        return Club3D(head: headPosition, grip: handPosition3D)
    }

    /// Calculate swing plane from key hand positions.
    /// Uses 3 points (Address, Top, Impact) to define the plane.
    public func calculateSwingPlane(
        address: SIMD3<Float>,
        top: SIMD3<Float>,
        impact: SIMD3<Float>
    ) -> (centroid: SIMD3<Float>, normal: SIMD3<Float>) {
        let centroid = (address + top + impact) / 3.0

        // Vectors forming the plane arc
        let v1 = top - address
        let v2 = impact - top

        // Normal = Cross Product
        let normal = simd_normalize(simd_cross(v1, v2))

        return (centroid, normal)
    }

    // MARK: - Private Helpers

    /// Estimate the distance (depth) of the golfer from the camera based on pixel height.
    ///
    /// Principle: Pinhole Camera Model
    /// Z = (RealHeight * FocalLength) / PixelHeight
    private func estimateDynamicBaseDepth(
        from frame2D: FrameKeypoints,
        cameraIntrinsics: CameraIntrinsics?
    ) -> Float {
        // Average human height for scaling (top of head to ankles)
        let averageRealHeight: Float = 1.7

        // 1. Calculate pixel height from 2D keypoints (Head to Ankle)
        _ = JointIndex.head.rawValue
        _ = JointIndex.leftAnkle.rawValue
        _ = JointIndex.rightAnkle.rawValue // Reserved for future use

        let mapping = createKeypointToJointMapping()

        guard let headKPIdx = mapping[.head]?.rawValue,
              let lAnkleKPIdx = mapping[.leftAnkle]?.rawValue,
              let rAnkleKPIdx = mapping[.rightAnkle]?.rawValue,
              headKPIdx < frame2D.keypoints.count,
              lAnkleKPIdx < frame2D.keypoints.count,
              rAnkleKPIdx < frame2D.keypoints.count else {
            return 3.0 // Fallback to 3m
        }

        let head = frame2D.keypoints[headKPIdx]
        let lAnkle = frame2D.keypoints[lAnkleKPIdx]
        let rAnkle = frame2D.keypoints[rAnkleKPIdx]

        // Use the lower ankle for better vertical height estimate
        let avgAnkleY = (lAnkle.y + rAnkle.y) / 2.0
        let pixelHeightNormalized = avgAnkleY - head.y

        // Sanity check: if height is too small, fallback
        guard pixelHeightNormalized > 0.1 else { return 3.0 }

        // 2. Solve for Z
        if let intrinsics = cameraIntrinsics {
            let pixelHeight = Float(Double(pixelHeightNormalized) * Double(intrinsics.imageHeight))
            let fy = Float(intrinsics.focalLengthY)

            // Z = (H * f) / h
            let estimatedZ = (averageRealHeight * fy) / pixelHeight

            // Clamp to reasonable range (1.5m to 10m)
            return max(1.5, min(10.0, estimatedZ))
        } else {
            // Fallback: Use FOV approximation (assuming ~60 degree vertical FOV)
            // Height_in_frame = Real_Height / (2 * Z * tan(FOV_y / 2))
            // Z = Real_Height / (2 * Height_in_frame * tan(FOV_y / 2))
            let halfVFOV: Float = 0.5235 // 30 degrees in radians
            let estimatedZ = averageRealHeight / (2.0 * pixelHeightNormalized * tan(halfVFOV))

            return max(1.5, min(10.0, estimatedZ))
        }
    }

    /// Estimate initial depths from 2D keypoints
    private func estimateInitialDepths(
        from frame2D: FrameKeypoints,
        viewType: SwingViewType,
        cameraIntrinsics: CameraIntrinsics?
    ) -> [Joint3D] {
        var joints: [Joint3D] = []

        // 🚀 Phase 8: Dynamic Depth Estimation (Auto-Scale)
        // Instead of hardcoding 3.0m, we solve for depth based on golfer's pixel height.
        let baseDepth = estimateDynamicBaseDepth(
            from: frame2D,
            cameraIntrinsics: cameraIntrinsics
        )

        // For each keypoint in COCO format, convert to 3D joint
        let keypointTo3DMapping = createKeypointToJointMapping()

        for jointIndex in JointIndex.allCases {
            if let mapping = keypointTo3DMapping[jointIndex],
               mapping.rawValue < frame2D.keypoints.count {
                let kp = frame2D.keypoints[mapping.rawValue]

                // Estimate depth based on joint type and view
                let estimatedDepth = estimateJointDepth(
                    joint: jointIndex,
                    keypoint2D: kp,
                    viewType: viewType,
                    baseDepth: baseDepth
                )

                // Convert normalized 2D to world coordinates
                // Pinhole model: x = (u - cx) * Z / fx
                let x: Float
                let y: Float
                let z = estimatedDepth

                if let intrinsics = cameraIntrinsics {
                    let u = Double(kp.x) * Double(intrinsics.imageWidth)
                    let v = Double(kp.y) * Double(intrinsics.imageHeight)

                    x = Float((u - intrinsics.principalPointX) * Double(z) / intrinsics.focalLengthX)
                    // Image Y is down, World Y is up. Invert Y relative to principal point.
                    y = Float(-(v - intrinsics.principalPointY) * Double(z) / intrinsics.focalLengthY)
                } else {
                    // Fallback Simple projection
                    let fovFactor: Float = 1.0 // Adjust based on camera FOV
                    x = (kp.x - 0.5) * z * fovFactor
                    y = (0.5 - kp.y) * z * fovFactor // Flip Y
                }

                joints.append(Joint3D(
                    position: SIMD3<Float>(x, y, z),
                    velocity: nil,
                    confidence: kp.confidence,
                    isEstimated: kp.confidence < 0.3
                ))
            } else {
                // Joint not in 2D keypoints, estimate from neighbors
                joints.append(Joint3D(
                    position: SIMD3<Float>(0, 0, baseDepth),
                    velocity: nil,
                    confidence: 0,
                    isEstimated: true
                ))
            }
        }

        return joints
    }

    /// Estimate depth for a specific joint based on golf swing priors.
    ///
    /// Uses multiple cues for depth estimation:
    /// 1. **View-specific priors**: Known geometry for face-on vs down-the-line
    /// 2. **Position-based inference**: X position indicates depth in DTL view
    /// 3. **Anthropometric constraints**: Limb lengths constrain depth
    /// 4. **Golf-specific knowledge**: Hand position at address, backswing arc, etc.
    private func estimateJointDepth(
        joint: JointIndex,
        keypoint2D: Keypoint2D,
        viewType: SwingViewType,
        baseDepth: Float
    ) -> Float {
        // Golf-specific depth priors based on view
        switch viewType {
        case .downTheLine:
            // In DTL view, the target is to the right (for right-handed golfer)
            // X position in frame correlates with depth: right = farther from camera
            //
            // Anatomy at address (DTL view):
            // - Ball and hands are closest to camera
            // - Shoulders are ~0.3-0.5m behind hands
            // - Head is behind shoulders
            //
            // The x-position (0-1) maps to depth offset:
            // x=0.0 (left edge) → closest to camera
            // x=1.0 (right edge) → farthest from camera

            let xDepthContribution = (keypoint2D.x - 0.5) * 0.8 // ±0.4m based on x position

            switch joint {
            case .leftWrist, .rightWrist:
                // Hands at address: ~0.4m in front of torso
                // During backswing: hands move behind, increasing depth
                // Position in frame indicates this
                return baseDepth - 0.4 + xDepthContribution

            case .leftElbow, .rightElbow:
                // Elbows are between hands and shoulders in depth
                return baseDepth - 0.2 + xDepthContribution * 0.5

            case .leftShoulder, .rightShoulder:
                // Shoulders rotate during swing, affecting depth
                // Right shoulder moves back during backswing (increases depth)
                let shoulderOffset: Float = joint == .rightShoulder ? 0.15 : -0.15
                return baseDepth + xDepthContribution * 0.3 + shoulderOffset

            case .leftHip, .rightHip:
                // Hips have less depth variation than shoulders
                return baseDepth + xDepthContribution * 0.15

            case .head:
                // Head is behind torso line
                return baseDepth + 0.1 + xDepthContribution * 0.2

            default:
                // Legs are roughly at torso depth
                return baseDepth
            }

        case .faceOn:
            // In face-on view, depth is roughly constant but varies with limb position
            // Arms extending forward (lower y, toward ball) = closer to camera
            //
            // Y position in frame can indicate depth:
            // - Hands low (high y value) = at ball position = closer
            // - Hands high (low y value) = backswing/follow-through = same depth as torso

            switch joint {
            case .leftWrist, .rightWrist:
                // Y < 0.6 (hands high) = same as torso
                // Y > 0.7 (hands low, near ball) = closer to camera
                let yFactor = max(0, (keypoint2D.y - 0.6) / 0.3) // 0 to 1
                return baseDepth - yFactor * 0.3 // Up to 0.3m closer

            case .leftElbow, .rightElbow:
                let yFactor = max(0, (keypoint2D.y - 0.5) / 0.4)
                return baseDepth - yFactor * 0.15

            case .head:
                // Head is slightly behind torso
                return baseDepth + 0.05

            default:
                // Most joints at base depth
                return baseDepth
            }

        case .diagonal:
            // Diagonal (45°) view combines DTL and face-on characteristics
            // Use position for rough estimation
            let xContribution = (keypoint2D.x - 0.5) * 0.5
            let yContribution = max(0, (keypoint2D.y - 0.5) / 0.4) * -0.2

            switch joint {
            case .leftWrist, .rightWrist:
                return baseDepth - 0.3 + xContribution + yContribution

            case .leftElbow, .rightElbow:
                return baseDepth - 0.15 + xContribution * 0.5

            default:
                return baseDepth + xContribution * 0.2
            }

        case .other:
            // Unknown view - use basic anthropometric priors
            switch joint {
            case .leftWrist, .rightWrist:
                return baseDepth - 0.3 // Arms typically in front of torso

            case .leftElbow, .rightElbow:
                return baseDepth - 0.15

            default:
                return baseDepth
            }
        }
    }

    /// Create mapping from COCO KeypointIndex to JointIndex
    private func createKeypointToJointMapping() -> [JointIndex: KeypointIndex] {
        [
            .head: .nose,
            .leftShoulder: .leftShoulder,
            .rightShoulder: .rightShoulder,
            .leftElbow: .leftElbow,
            .rightElbow: .rightElbow,
            .leftWrist: .leftWrist,
            .rightWrist: .rightWrist,
            .leftHip: .leftHip,
            .rightHip: .rightHip,
            .leftKnee: .leftKnee,
            .rightKnee: .rightKnee,
            .leftAnkle: .leftAnkle,
            .rightAnkle: .rightAnkle
        ]
    }

    /// Apply temporal smoothing to depth estimates
    private func applyTemporalDepthSmoothing(
        poses: [[Joint3D]],
        windowSize: Int
    ) -> [[Joint3D]] {
        var smoothedPoses = poses

        for jointIdx in 0 ..< JointIndex.allCases.count {
            // Extract depth values for this joint across all frames
            let depths = poses.map { $0[jointIdx].position.z }

            // Apply moving average smoothing
            let halfWindow = windowSize / 2
            var smoothedDepths: [Float] = []

            for i in 0 ..< depths.count {
                let startIdx = max(0, i - halfWindow)
                let endIdx = min(depths.count - 1, i + halfWindow)

                var sum: Float = 0
                var count: Float = 0
                for j in startIdx ... endIdx {
                    sum += depths[j]
                    count += 1
                }
                smoothedDepths.append(sum / count)
            }

            // Update poses with smoothed depths
            for i in 0 ..< poses.count {
                var joint = smoothedPoses[i][jointIdx]
                joint = Joint3D(
                    position: SIMD3<Float>(joint.position.x, joint.position.y, smoothedDepths[i]),
                    velocity: joint.velocity,
                    confidence: joint.confidence,
                    isEstimated: joint.isEstimated
                )
                smoothedPoses[i][jointIdx] = joint
            }
        }

        return smoothedPoses
    }

    /// Estimate bone lengths from pose sequence
    private func estimateBoneLengths(
        from poses: [[Joint3D]],
        personHeight: Float?
    ) -> [Bone3DConnection: Float] {
        var lengths: [Bone3DConnection: Float] = [:]

        for bone in skeleton3DConnections {
            // Average bone length across all frames
            var boneLengths: [Float] = []

            for joints in poses {
                guard bone.from.rawValue < joints.count,
                      bone.to.rawValue < joints.count else { continue }

                let fromJoint = joints[bone.from.rawValue]
                let toJoint = joints[bone.to.rawValue]

                // Only use high-confidence joints
                if fromJoint.confidence > 0.5, toJoint.confidence > 0.5 {
                    let length = simd_length(toJoint.position - fromJoint.position)
                    boneLengths.append(length)
                }
            }

            if !boneLengths.isEmpty {
                // Use median for robustness
                let sorted = boneLengths.sorted()
                lengths[bone] = sorted[sorted.count / 2]
            } else {
                // Use reference length
                lengths[bone] = bone.referenceLengthMeters
            }
        }

        // Scale based on known height if provided
        if let height = personHeight {
            let estimatedHeight = estimateHeightFromPoses(poses: poses)
            if estimatedHeight > 0 {
                let scale = height / estimatedHeight
                for (bone, length) in lengths {
                    lengths[bone] = length * scale
                }
            }
        }

        return lengths
    }

    /// Estimate person height from poses
    private func estimateHeightFromPoses(poses: [[Joint3D]]) -> Float {
        // Use ankle to head distance as approximation
        var heights: [Float] = []

        for joints in poses {
            let headIdx = JointIndex.head.rawValue
            let ankleIdx = JointIndex.leftAnkle.rawValue

            guard headIdx < joints.count, ankleIdx < joints.count else { continue }

            let head = joints[headIdx]
            let ankle = joints[ankleIdx]

            if head.confidence > 0.3, ankle.confidence > 0.3 {
                heights.append(abs(head.position.y - ankle.position.y))
            }
        }

        return heights.isEmpty ? 1.7 : heights.sorted()[heights.count / 2]
    }

    /// Iteratively enforce bone length constraints
    private func enforceBoneLengthsIteratively(
        poses: [[Joint3D]],
        references: [Bone3DConnection: Float],
        iterations: Int = 5
    ) -> [[Joint3D]] {
        var adjustedPoses = poses

        for _ in 0 ..< iterations {
            for frameIdx in 0 ..< adjustedPoses.count {
                var joints = adjustedPoses[frameIdx]

                for bone in skeleton3DConnections {
                    guard let targetLength = references[bone],
                          bone.from.rawValue < joints.count,
                          bone.to.rawValue < joints.count else { continue }

                    let fromJoint = joints[bone.from.rawValue]
                    let toJoint = joints[bone.to.rawValue]

                    let currentVector = toJoint.position - fromJoint.position
                    let currentLength = simd_length(currentVector)

                    if currentLength > 0.001 {
                        let error = currentLength - targetLength
                        let correction = simd_normalize(currentVector) * (error / 2)

                        // Move both joints to share the correction
                        let fromConf = fromJoint.confidence
                        let toConf = toJoint.confidence
                        let totalConf = fromConf + toConf

                        if totalConf > 0 {
                            // Weight correction by confidence (more confident = less movement)
                            let fromWeight = toConf / totalConf
                            let toWeight = fromConf / totalConf

                            joints[bone.from.rawValue] = Joint3D(
                                position: fromJoint.position + correction * fromWeight,
                                velocity: fromJoint.velocity,
                                confidence: fromConf,
                                isEstimated: fromJoint.isEstimated
                            )

                            joints[bone.to.rawValue] = Joint3D(
                                position: toJoint.position - correction * toWeight,
                                velocity: toJoint.velocity,
                                confidence: toConf,
                                isEstimated: toJoint.isEstimated
                            )
                        }
                    }
                }

                adjustedPoses[frameIdx] = joints
            }
        }

        return adjustedPoses
    }

    // MARK: - Joint ROM Constraints

    /// Joint angle constraint: parent → joint → child must stay within [minAngle, maxAngle].
    /// Angles are measured as the angle between vectors (parent→joint) and (joint→child),
    /// where 180° = fully extended (straight limb), smaller = more flexed.
    private struct JointROMConstraint {
        let parent: JointIndex
        let joint: JointIndex
        let child: JointIndex
        let minAngleRad: Float // Minimum angle (max flexion)
        let maxAngleRad: Float // Maximum angle (max extension)
    }

    /// Anatomical ROM limits for hinge joints.
    /// Shoulder is a ball-and-socket joint with very wide ROM — not constrained here.
    private static let romConstraints: [JointROMConstraint] = [
        // Elbows: 0-145° flexion → angle range 35°-180° (π/5.1 to π)
        JointROMConstraint(
            parent: .leftShoulder,
            joint: .leftElbow,
            child: .leftWrist,
            minAngleRad: 0.61,
            maxAngleRad: .pi
        ),
        JointROMConstraint(
            parent: .rightShoulder,
            joint: .rightElbow,
            child: .rightWrist,
            minAngleRad: 0.61,
            maxAngleRad: .pi
        ),
        // Knees: 0-140° flexion → angle range 40°-180° (π/4.5 to π)
        JointROMConstraint(
            parent: .leftHip,
            joint: .leftKnee,
            child: .leftAnkle,
            minAngleRad: 0.70,
            maxAngleRad: .pi
        ),
        JointROMConstraint(
            parent: .rightHip,
            joint: .rightKnee,
            child: .rightAnkle,
            minAngleRad: 0.70,
            maxAngleRad: .pi
        )
    ]

    /// Enforce joint range-of-motion limits by clamping joint angles.
    ///
    /// When a joint angle exceeds ROM limits, the child joint is rotated
    /// toward the boundary along the plane defined by parent-joint-child.
    private func enforceJointROMLimits(poses: [[Joint3D]]) -> [[Joint3D]] {
        var adjusted = poses

        for frameIdx in 0 ..< adjusted.count {
            var joints = adjusted[frameIdx]

            for constraint in Self.romConstraints {
                let pIdx = constraint.parent.rawValue
                let jIdx = constraint.joint.rawValue
                let cIdx = constraint.child.rawValue
                guard pIdx < joints.count, jIdx < joints.count, cIdx < joints.count else { continue }

                let parentPos = joints[pIdx].position
                let jointPos = joints[jIdx].position
                let childPos = joints[cIdx].position

                let toParent = parentPos - jointPos
                let toChild = childPos - jointPos

                let lenParent = simd_length(toParent)
                let lenChild = simd_length(toChild)
                guard lenParent > 0.001, lenChild > 0.001 else { continue }

                let cosAngle = simd_dot(toParent, toChild) / (lenParent * lenChild)
                let angle = acosf(simd_clamp(cosAngle, -1, 1))

                // Check if angle is within ROM
                if angle >= constraint.minAngleRad, angle <= constraint.maxAngleRad {
                    continue
                }

                // Clamp to nearest boundary
                let targetAngle = simd_clamp(angle, constraint.minAngleRad, constraint.maxAngleRad)
                let rotationAmount = targetAngle - angle

                // Rotation axis: perpendicular to the plane of the two bone vectors
                let axis = simd_cross(toParent, toChild)
                let axisLen = simd_length(axis)
                guard axisLen > 1e-6 else { continue }

                let normalizedAxis = axis / axisLen
                let rotation = simd_quatf(angle: rotationAmount, axis: normalizedAxis)

                // Rotate the child position around the joint
                let rotatedChild = jointPos + rotation.act(toChild)

                joints[cIdx] = Joint3D(
                    position: rotatedChild,
                    velocity: joints[cIdx].velocity,
                    confidence: joints[cIdx].confidence,
                    isEstimated: joints[cIdx].isEstimated
                )
            }

            adjusted[frameIdx] = joints
        }

        return adjusted
    }

    /// Compute root orientation quaternion from hip vector
    private func computeRootOrientation(hipVector: SIMD3<Float>) -> simd_quatf {
        let normalized = simd_normalize(hipVector)

        // Rotation from X-axis to hip vector
        let xAxis = SIMD3<Float>(1, 0, 0)
        let dot = simd_dot(xAxis, normalized)
        let cross = simd_cross(xAxis, normalized)

        let w = 1 + dot
        return simd_quatf(ix: cross.x, iy: cross.y, iz: cross.z, r: w).normalized
    }

    /// Apply temporal smoothing to 3D positions using One Euro filter.
    ///
    /// The One Euro filter provides adaptive smoothing that:
    /// - Reduces jitter during slow movements
    /// - Preserves rapid movements (downswing) without lag
    ///
    /// - Parameters:
    ///   - frames: Input frames to smooth
    ///   - strength: Smoothing strength (0-1, higher = more smoothing)
    /// - Returns: Smoothed frames
    public func apply3DTemporalSmoothing(
        frames: [FrameKeypoints3D],
        strength: Float
    ) -> [FrameKeypoints3D] {
        guard frames.count > 2 else { return frames }

        // One Euro filter parameters
        // minCutoff: Lower = more smoothing for slow movements
        // beta: Higher = less lag for fast movements
        let minCutoff = 0.5 * (1 - strength) // Range: 0.0 to 0.5 Hz
        let beta = 0.5 + strength * 2.0 // Range: 0.5 to 2.5
        let derivativeCutoff: Float = 1.0

        var smoothedFrames = frames
        let jointCount = JointIndex.allCases.count

        // Process each joint independently
        for jointIdx in 0 ..< jointCount {
            // One Euro filter state for each axis
            var xFiltered: Float = frames[0].joints[jointIdx].position.x
            var yFiltered: Float = frames[0].joints[jointIdx].position.y
            var zFiltered: Float = frames[0].joints[jointIdx].position.z

            var dxFiltered: Float = 0
            var dyFiltered: Float = 0
            var dzFiltered: Float = 0

            var prevTimestamp = frames[0].timestamp

            for frameIdx in 1 ..< frames.count {
                let joint = frames[frameIdx].joints[jointIdx]
                let timestamp = frames[frameIdx].timestamp
                let dt = Float(timestamp - prevTimestamp)

                guard dt > 0 else { continue }

                let rate = 1.0 / dt

                // Current raw values
                let x = joint.position.x
                let y = joint.position.y
                let z = joint.position.z

                // Derivative estimation
                let dx = (x - xFiltered) * rate
                let dy = (y - yFiltered) * rate
                let dz = (z - zFiltered) * rate

                // Smooth derivative with fixed cutoff
                let alphaD = smoothingFactor(rate: rate, cutoff: derivativeCutoff)
                dxFiltered = lerp(dxFiltered, dx, alphaD)
                dyFiltered = lerp(dyFiltered, dy, alphaD)
                dzFiltered = lerp(dzFiltered, dz, alphaD)

                // Adaptive cutoff based on derivative magnitude
                let speed = sqrt(dxFiltered * dxFiltered + dyFiltered * dyFiltered + dzFiltered * dzFiltered)
                let cutoff = minCutoff + beta * speed

                // Smooth position with adaptive cutoff
                let alpha = smoothingFactor(rate: rate, cutoff: cutoff)
                xFiltered = lerp(xFiltered, x, alpha)
                yFiltered = lerp(yFiltered, y, alpha)
                zFiltered = lerp(zFiltered, z, alpha)

                // Update frame
                var newJoints = smoothedFrames[frameIdx].joints
                newJoints[jointIdx] = Joint3D(
                    position: SIMD3<Float>(xFiltered, yFiltered, zFiltered),
                    velocity: joint.velocity,
                    confidence: joint.confidence,
                    isEstimated: joint.isEstimated
                )

                smoothedFrames[frameIdx] = FrameKeypoints3D(
                    keypoints2DId: smoothedFrames[frameIdx].keypoints2DId,
                    frameIndex: smoothedFrames[frameIdx].frameIndex,
                    timestamp: timestamp,
                    joints: newJoints,
                    rootPosition: newJoints[JointIndex.pelvis.rawValue].position,
                    rootOrientation: smoothedFrames[frameIdx].rootOrientation,
                    reconstructionConfidence: smoothedFrames[frameIdx].reconstructionConfidence,
                    isTemporallySmoothed: true,
                    temporalWindowSize: smoothedFrames[frameIdx].temporalWindowSize
                )

                prevTimestamp = timestamp
            }
        }

        return smoothedFrames
    }

    /// Compute One Euro filter smoothing factor
    private func smoothingFactor(rate: Float, cutoff: Float) -> Float {
        let tau = 1.0 / (2.0 * Float.pi * cutoff)
        let te = 1.0 / rate
        return 1.0 / (1.0 + tau / te)
    }

    /// Linear interpolation
    private func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float {
        a + t * (b - a)
    }
}

// MARK: - Factory Extension

@available(iOS 18, macOS 14, watchOS 11, *)
extension Pose3DService where Self == TemporalPose3DService {
    /// Create default temporal lifting service
    public static var temporal: TemporalPose3DService {
        TemporalPose3DService()
    }
}
