// MARK: - Club3DTrackingService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Enhanced 3D club tracking using hand pose anchoring, swing plane projection,
// constant length enforcement, and angular momentum extrapolation for occlusion.

import CoreGraphics
import Foundation
import simd

// MARK: - Club3DTrackingService

/// Enhanced 3D club tracking service for accurate club position and orientation.
///
/// # Improvements over Basic Tracking
///
/// 1. **Hand Pose Anchoring**: Uses MCP joints from hand pose detection for precise
///    grip position instead of body-pose wrists (which are less accurate).
///
/// 2. **Swing Plane Projection**: Projects 2D shaft angle onto the 3D swing plane
///    to resolve depth ambiguity.
///
/// 3. **Constant Length Enforcement**: Club length is constant (driver ~45", iron ~37"),
///    so we enforce this constraint for more stable tracking.
///
/// 4. **Occlusion Handling**: When club is behind body, extrapolates using angular
///    momentum instead of freezing at last known position.
///
/// # Usage
///
/// ```swift
/// let service = Club3DTrackingService(clubLengthMeters: 1.14) // Driver
///
/// for (frame2D, frame3D, handPose) in frames {
///     let club3D = service.track(
///         clubDetection2D: frame2D.clubDetection,
///         pose3D: frame3D,
///         handPoses: handPose,
///         swingPlane: frame3D.swingPlane,
///         phase: detectedPhase
///     )
/// }
/// ```
@available(iOS 17, macOS 14, *)
public final class Club3DTrackingService: Sendable {
    // MARK: - Configuration

    /// Club shaft length in meters (constant for a given club)
    public let clubLengthMeters: Float

    /// Whether golfer is right-handed (affects lead/trail hand detection)
    public let isRightHanded: Bool

    /// Maximum frames to extrapolate during occlusion
    private let maxExtrapolationFrames: Int = 8

    // MARK: - Standard Club Lengths (meters)

    public enum ClubType: Sendable {
        case driver
        case fairwayWood
        case hybrid
        case longIron // 3-5 iron
        case midIron // 6-7 iron
        case shortIron // 8-PW
        case wedge // SW, LW
        case putter

        /// Standard club length in meters
        public var lengthMeters: Float {
            switch self {
            case .driver: 1.143 // 45 inches
            case .fairwayWood: 1.092 // 43 inches
            case .hybrid: 1.016 // 40 inches
            case .longIron: 0.991 // 39 inches
            case .midIron: 0.940 // 37 inches
            case .shortIron: 0.914 // 36 inches
            case .wedge: 0.889 // 35 inches
            case .putter: 0.864 // 34 inches
            }
        }
    }

    // MARK: - Initialization

    /// Create club 3D tracking service.
    ///
    /// - Parameters:
    ///   - clubLengthMeters: Club shaft length in meters
    ///   - isRightHanded: Whether golfer is right-handed (default true)
    public init(clubLengthMeters: Float, isRightHanded: Bool = true) {
        self.clubLengthMeters = clubLengthMeters
        self.isRightHanded = isRightHanded
    }

    /// Create from club type.
    public init(clubType: ClubType, isRightHanded: Bool = true) {
        self.clubLengthMeters = clubType.lengthMeters
        self.isRightHanded = isRightHanded
    }

    // MARK: - Tracking State

    /// Internal tracking state for temporal continuity
    public struct TrackingState: Sendable {
        /// Last valid club orientation (quaternion)
        public var lastOrientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

        /// Angular velocity (radians/second around each axis)
        public var angularVelocity: SIMD3<Float> = .zero

        /// Consecutive frames without valid detection
        public var occlusionFrameCount: Int = 0

        /// Last valid grip position
        public var lastGripPosition: SIMD3<Float>?

        /// Last valid head position
        public var lastHeadPosition: SIMD3<Float>?

        /// Frame timestamps for velocity calculation
        public var lastTimestamp: TimeInterval = 0

        /// Whether tracking is initialized
        public var isInitialized: Bool = false

        public init() {}
    }

    // MARK: - Tracking Result

    /// Result from 3D club tracking
    public struct TrackingResult: Sendable {
        /// 3D club data
        public let club: Club3D

        /// Confidence in the tracking (0-1)
        public let confidence: Float

        /// Source of grip anchor
        public let gripSource: GripSource

        /// Whether position was extrapolated due to occlusion
        public let isExtrapolated: Bool

        /// Angular velocity at this frame
        public let angularVelocity: SIMD3<Float>

        public enum GripSource: String, Sendable {
            case handPoseBoth = "hand_both"
            case handPoseLead = "hand_lead"
            case handPoseTrail = "hand_trail"
            case bodyPoseWrists = "body_wrists"
            case extrapolated
        }
    }

    // MARK: - Main Tracking Method

    /// Track club in 3D using all available data sources.
    ///
    /// - Parameters:
    ///   - clubDetection2D: 2D club detection (head position, shaft angle)
    ///   - pose3D: 3D body pose for this frame
    ///   - handPoses: Detected hand poses (from HandPoseService)
    ///   - swingPlane: Current swing plane estimate
    ///   - timestamp: Frame timestamp
    ///   - state: Tracking state (mutable, pass by reference)
    /// - Returns: 3D club tracking result
    public func track(
        clubDetection2D: ClubDetection2D?,
        pose3D: FrameKeypoints3D,
        handPoses: [HandPoseData],
        swingPlane: SwingPlane3D?,
        timestamp: TimeInterval,
        state: inout TrackingState
    ) -> TrackingResult? {
        // Step 1: Determine grip position (hand pose > body pose > extrapolate)
        let (gripPosition, gripSource) = calculateGripPosition(
            handPoses: handPoses,
            pose3D: pose3D,
            state: state
        )

        guard let grip = gripPosition else {
            // Cannot determine grip - no tracking possible
            return nil
        }

        // Step 2: Calculate club head position
        let dt = state.isInitialized ? Float(timestamp - state.lastTimestamp) : 0
        let (headPosition, isExtrapolated) = calculateHeadPosition(
            clubDetection2D: clubDetection2D,
            gripPosition: grip,
            swingPlane: swingPlane,
            state: state,
            dt: dt
        )

        // Step 3: Update angular velocity for future extrapolation
        updateAngularVelocity(
            newGrip: grip,
            newHead: headPosition,
            state: &state,
            dt: dt
        )

        // Step 4: Update state
        state.lastGripPosition = grip
        state.lastHeadPosition = headPosition
        state.lastTimestamp = timestamp
        state.isInitialized = true

        if !isExtrapolated {
            state.occlusionFrameCount = 0
        } else {
            state.occlusionFrameCount += 1
        }

        // Step 5: Calculate confidence
        let confidence = calculateConfidence(
            clubDetection2D: clubDetection2D,
            gripSource: gripSource,
            isExtrapolated: isExtrapolated,
            occlusionFrames: state.occlusionFrameCount
        )

        // Step 6: Build result
        let club = Club3D(
            head: headPosition,
            grip: grip,
            heel: nil,
            toe: nil
        )

        return TrackingResult(
            club: club,
            confidence: confidence,
            gripSource: gripSource,
            isExtrapolated: isExtrapolated,
            angularVelocity: state.angularVelocity
        )
    }

    // MARK: - Grip Position Calculation

    /// Calculate grip position from hand poses or body pose.
    private func calculateGripPosition(
        handPoses: [HandPoseData],
        pose3D: FrameKeypoints3D,
        state: TrackingState
    ) -> (SIMD3<Float>?, TrackingResult.GripSource) {
        let leadChirality: HandPoseData.Chirality = isRightHanded ? .left : .right
        let trailChirality: HandPoseData.Chirality = isRightHanded ? .right : .left

        let leadHand = handPoses.first { $0.chirality == leadChirality && $0.confidence > 0.3 }
        let trailHand = handPoses.first { $0.chirality == trailChirality && $0.confidence > 0.3 }

        // Priority 1: Both hands detected
        if let lead = leadHand, let trail = trailHand {
            // Convert 2D grip centers to 3D using body pose depth estimation
            let grip2D = (lead.gripCenter + trail.gripCenter) / 2.0

            if let grip3D = project2DGripTo3D(grip2D: grip2D, pose3D: pose3D) {
                return (grip3D, .handPoseBoth)
            }
        }

        // Priority 2: Lead hand only
        if let lead = leadHand {
            if let grip3D = project2DGripTo3D(grip2D: lead.gripCenter, pose3D: pose3D) {
                return (grip3D, .handPoseLead)
            }
        }

        // Priority 3: Trail hand only
        if let trail = trailHand {
            if let grip3D = project2DGripTo3D(grip2D: trail.gripCenter, pose3D: pose3D) {
                return (grip3D, .handPoseTrail)
            }
        }

        // Priority 4: Body pose wrist midpoint
        if let leftWrist = pose3D.leftWrist,
           let rightWrist = pose3D.rightWrist,
           leftWrist.confidence > 0.3,
           rightWrist.confidence > 0.3 {
            let midpoint = (leftWrist.position + rightWrist.position) / 2.0
            return (midpoint, .bodyPoseWrists)
        }

        // Priority 5: Extrapolate from last known position
        if let lastGrip = state.lastGripPosition {
            return (lastGrip, .extrapolated)
        }

        return (nil, .extrapolated)
    }

    /// Project 2D grip position to 3D using body pose depth estimation.
    private func project2DGripTo3D(
        grip2D: SIMD2<Float>,
        pose3D: FrameKeypoints3D
    ) -> SIMD3<Float>? {
        // Use wrist positions from 3D pose to estimate depth
        guard let leftWrist = pose3D.leftWrist,
              let rightWrist = pose3D.rightWrist else {
            return nil
        }

        // Average wrist depth as grip depth estimate
        let avgDepth = (leftWrist.position.z + rightWrist.position.z) / 2.0

        // Scale 2D normalized coordinates to world coordinates
        // Assuming a 2m viewing window for normalization
        let worldX = (grip2D.x - 0.5) * 2.0 // Center at 0, range -1 to 1
        let worldY = (0.5 - grip2D.y) * 2.0 // Flip Y, center at 0

        return SIMD3<Float>(worldX, worldY, avgDepth)
    }

    // MARK: - Club Head Position Calculation

    /// Calculate club head position using 2D detection, swing plane projection, and length constraint.
    private func calculateHeadPosition(
        clubDetection2D: ClubDetection2D?,
        gripPosition: SIMD3<Float>,
        swingPlane: SwingPlane3D?,
        state: TrackingState,
        dt: Float
    ) -> (SIMD3<Float>, Bool) {
        // If we have 2D detection, use it with swing plane projection
        if let detection = clubDetection2D, detection.confidence > 0.3 {
            let headPosition = projectHeadTo3D(
                detection2D: detection,
                gripPosition: gripPosition,
                swingPlane: swingPlane
            )
            return (headPosition, false)
        }

        // No detection - extrapolate using angular momentum
        if state.occlusionFrameCount < maxExtrapolationFrames,
           let lastHead = state.lastHeadPosition,
           let lastGrip = state.lastGripPosition,
           dt > 0 {
            let extrapolatedHead = extrapolateHeadPosition(
                lastGrip: lastGrip,
                lastHead: lastHead,
                currentGrip: gripPosition,
                angularVelocity: state.angularVelocity,
                dt: dt
            )
            return (extrapolatedHead, true)
        }

        // Fallback: place head directly below grip (address-like position)
        let defaultOffset = SIMD3<Float>(0, -clubLengthMeters, 0)
        return (gripPosition + defaultOffset, true)
    }

    /// Project 2D club head detection to 3D using swing plane.
    private func projectHeadTo3D(
        detection2D: ClubDetection2D,
        gripPosition: SIMD3<Float>,
        swingPlane: SwingPlane3D?
    ) -> SIMD3<Float> {
        // Get 2D shaft direction
        let shaftAngle = detection2D.shaftAngle ?? estimateShaftAngleFromHead(
            headPosition2D: detection2D.headPosition,
            gripPosition3D: gripPosition
        )

        // Create 2D shaft direction vector
        let dir2D = SIMD2<Float>(cos(shaftAngle), sin(shaftAngle))

        // If we have a swing plane, project onto it
        if let plane = swingPlane {
            return projectOntoSwingPlane(
                gripPosition: gripPosition,
                shaftDirection2D: dir2D,
                swingPlane: plane
            )
        }

        // Without swing plane, use simple depth estimation
        // Assume shaft lies in the vertical plane through grip
        let headOffset = SIMD3<Float>(
            dir2D.x * clubLengthMeters,
            dir2D.y * clubLengthMeters,
            0 // No depth change without swing plane
        )

        return gripPosition + headOffset
    }

    /// Estimate shaft angle from 2D head position when explicit angle not available.
    private func estimateShaftAngleFromHead(
        headPosition2D: SIMD2<Float>,
        gripPosition3D: SIMD3<Float>
    ) -> Float {
        // Project grip to 2D (assuming orthographic for simplicity)
        let grip2D = SIMD2<Float>(gripPosition3D.x, gripPosition3D.y)
        let direction = headPosition2D - grip2D
        return atan2(direction.y, direction.x)
    }

    /// Project club onto swing plane to resolve depth ambiguity.
    private func projectOntoSwingPlane(
        gripPosition: SIMD3<Float>,
        shaftDirection2D: SIMD2<Float>,
        swingPlane: SwingPlane3D
    ) -> SIMD3<Float> {
        // The swing plane normal defines the plane the club moves through
        // We need to find where a ray from grip in the 2D shaft direction
        // intersects the plane at distance clubLength

        let planeNormal = simd_normalize(swingPlane.normal)

        // Create a 3D shaft direction that lies in the swing plane
        // Start with the 2D direction in XY, then adjust Z to lie on plane
        var shaftDir3D = SIMD3<Float>(shaftDirection2D.x, shaftDirection2D.y, 0)

        // Project onto plane by removing component along normal
        let normalComponent = simd_dot(shaftDir3D, planeNormal)
        shaftDir3D -= normalComponent * planeNormal

        // Normalize and scale to club length
        let dirLength = simd_length(shaftDir3D)
        if dirLength > 0.001 {
            shaftDir3D = (shaftDir3D / dirLength) * clubLengthMeters
        } else {
            // Degenerate case - fall back to simple projection
            shaftDir3D = SIMD3<Float>(shaftDirection2D.x, shaftDirection2D.y, 0) * clubLengthMeters
        }

        return gripPosition + shaftDir3D
    }

    /// Extrapolate head position during occlusion using angular momentum.
    private func extrapolateHeadPosition(
        lastGrip: SIMD3<Float>,
        lastHead: SIMD3<Float>,
        currentGrip: SIMD3<Float>,
        angularVelocity: SIMD3<Float>,
        dt: Float
    ) -> SIMD3<Float> {
        // Calculate rotation from angular velocity
        let angularSpeed = simd_length(angularVelocity)

        if angularSpeed < 0.001 {
            // No rotation - maintain same relative position
            let offset = lastHead - lastGrip
            return currentGrip + offset
        }

        // Rotation axis and angle
        let axis = angularVelocity / angularSpeed
        let angle = angularSpeed * dt

        // Create rotation quaternion
        let rotation = simd_quatf(angle: angle, axis: axis)

        // Rotate the shaft vector
        let lastShaft = lastHead - lastGrip
        let rotatedShaft = rotation.act(lastShaft)

        // Enforce constant length
        let normalizedShaft = simd_normalize(rotatedShaft) * clubLengthMeters

        return currentGrip + normalizedShaft
    }

    // MARK: - Angular Velocity Update

    /// Update angular velocity estimate for future extrapolation.
    private func updateAngularVelocity(
        newGrip: SIMD3<Float>,
        newHead: SIMD3<Float>,
        state: inout TrackingState,
        dt: Float
    ) {
        guard dt > 0.001,
              let lastGrip = state.lastGripPosition,
              let lastHead = state.lastHeadPosition else {
            return
        }

        // Previous and current shaft vectors
        let prevShaft = simd_normalize(lastHead - lastGrip)
        let currShaft = simd_normalize(newHead - newGrip)

        // Calculate rotation between them
        let dot = simd_dot(prevShaft, currShaft)
        let clampedDot = max(-1.0, min(1.0, dot))
        let angle = acos(clampedDot)

        if angle < 0.001 {
            // Negligible rotation - decay existing velocity
            state.angularVelocity *= 0.9
            return
        }

        // Rotation axis
        let cross = simd_cross(prevShaft, currShaft)
        let crossLength = simd_length(cross)

        if crossLength < 0.001 {
            // Parallel or anti-parallel - use previous axis
            state.angularVelocity *= 0.9
            return
        }

        let axis = cross / crossLength

        // Angular velocity = angle / time
        let newAngularVelocity = axis * (angle / dt)

        // Smooth with previous estimate (low-pass filter)
        state.angularVelocity = state.angularVelocity * 0.3 + newAngularVelocity * 0.7

        // Update orientation
        state.lastOrientation = simd_quatf(angle: angle, axis: axis) * state.lastOrientation
    }

    // MARK: - Confidence Calculation

    /// Calculate tracking confidence based on data sources.
    private func calculateConfidence(
        clubDetection2D: ClubDetection2D?,
        gripSource: TrackingResult.GripSource,
        isExtrapolated: Bool,
        occlusionFrames: Int
    ) -> Float {
        var confidence: Float = 1.0

        // Detection confidence
        if let detection = clubDetection2D {
            confidence *= detection.confidence
        } else {
            confidence *= 0.5 // No detection
        }

        // Grip source confidence
        switch gripSource {
        case .handPoseBoth:
            confidence *= 1.0
        case .handPoseLead:
            confidence *= 0.9
        case .handPoseTrail:
            confidence *= 0.8
        case .bodyPoseWrists:
            confidence *= 0.7
        case .extrapolated:
            confidence *= 0.4
        }

        // Extrapolation decay
        if isExtrapolated {
            let decayFactor = max(0.2, 1.0 - Float(occlusionFrames) * 0.1)
            confidence *= decayFactor
        }

        return confidence
    }
}

// MARK: - ClubDetection2D

/// 2D club detection data for 3D lifting
public struct ClubDetection2D: Sendable {
    /// Club head center position (normalized 0-1)
    public let headPosition: SIMD2<Float>

    /// Shaft angle in radians (0 = right, π/2 = up)
    public let shaftAngle: Float?

    /// Detection confidence (0-1)
    public let confidence: Float

    /// Bounding box of club head (normalized)
    public let headBoundingBox: CGRect?

    public init(
        headPosition: SIMD2<Float>,
        shaftAngle: Float? = nil,
        confidence: Float,
        headBoundingBox: CGRect? = nil
    ) {
        self.headPosition = headPosition
        self.shaftAngle = shaftAngle
        self.confidence = confidence
        self.headBoundingBox = headBoundingBox
    }
}

// MARK: - Batch Processing

@available(iOS 17, macOS 14, *)
extension Club3DTrackingService {
    /// Process a sequence of frames for smooth 3D club tracking.
    ///
    /// - Parameters:
    ///   - frames: Array of (clubDetection2D, pose3D, handPoses, swingPlane, timestamp)
    /// - Returns: Array of tracking results
    public func trackSequence(
        frames: [(ClubDetection2D?, FrameKeypoints3D, [HandPoseData], SwingPlane3D?, TimeInterval)]
    ) -> [TrackingResult?] {
        var state = TrackingState()
        var results: [TrackingResult?] = []

        for (detection, pose, hands, plane, time) in frames {
            let result = track(
                clubDetection2D: detection,
                pose3D: pose,
                handPoses: hands,
                swingPlane: plane,
                timestamp: time,
                state: &state
            )
            results.append(result)
        }

        return results
    }

    /// Process frames with bidirectional smoothing (for replay analysis).
    ///
    /// Runs forward pass, then backward pass, and blends results for
    /// smoother tracking especially around occlusion regions.
    public func trackSequenceBidirectional(
        frames: [(ClubDetection2D?, FrameKeypoints3D, [HandPoseData], SwingPlane3D?, TimeInterval)]
    ) -> [TrackingResult?] {
        guard frames.count >= 3 else {
            return trackSequence(frames: frames)
        }

        // Forward pass
        let forwardResults = trackSequence(frames: frames)

        // Backward pass (reverse frame order)
        let reversedFrames = frames.reversed().map { ($0.0, $0.1, $0.2, $0.3, $0.4) }
        let backwardResultsReversed = trackSequence(frames: Array(reversedFrames))
        let backwardResults = Array(backwardResultsReversed.reversed())

        // Blend results, preferring non-extrapolated data
        var blendedResults: [TrackingResult?] = []

        for i in 0 ..< frames.count {
            let forward = forwardResults[i]
            let backward = backwardResults[i]

            // Choose based on extrapolation status and confidence
            if let f = forward, let b = backward {
                if f.isExtrapolated, !b.isExtrapolated {
                    blendedResults.append(b)
                } else if !f.isExtrapolated, b.isExtrapolated {
                    blendedResults.append(f)
                } else {
                    // Both same status - blend based on confidence
                    let blendWeight = f.confidence / (f.confidence + b.confidence + 0.001)
                    let blendedHead = f.club.head * blendWeight + b.club.head * (1 - blendWeight)
                    let blendedGrip = f.club.grip * blendWeight + b.club.grip * (1 - blendWeight)

                    // Enforce constant length on blended result
                    let shaft = blendedHead - blendedGrip
                    let normalizedShaft = simd_normalize(shaft) * clubLengthMeters
                    let adjustedHead = blendedGrip + normalizedShaft

                    let blendedClub = Club3D(
                        head: adjustedHead,
                        grip: blendedGrip,
                        heel: nil,
                        toe: nil
                    )

                    let blendedConfidence = max(f.confidence, b.confidence)

                    blendedResults.append(TrackingResult(
                        club: blendedClub,
                        confidence: blendedConfidence,
                        gripSource: f.gripSource,
                        isExtrapolated: f.isExtrapolated && b.isExtrapolated,
                        angularVelocity: (f.angularVelocity + b.angularVelocity) / 2.0
                    ))
                }
            } else {
                blendedResults.append(forward ?? backward)
            }
        }

        return blendedResults
    }
}

// MARK: - Factory

@available(iOS 17, macOS 14, *)
extension Club3DTrackingService {
    /// Create service for driver tracking
    public static var driver: Club3DTrackingService {
        Club3DTrackingService(clubType: .driver)
    }

    /// Create service for iron tracking
    public static var iron: Club3DTrackingService {
        Club3DTrackingService(clubType: .midIron)
    }

    /// Create service for wedge tracking
    public static var wedge: Club3DTrackingService {
        Club3DTrackingService(clubType: .wedge)
    }
}
