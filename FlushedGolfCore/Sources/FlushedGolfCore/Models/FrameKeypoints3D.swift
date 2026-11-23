// MARK: - FrameKeypoints3D.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Core 3D keypoint model with temporal lifting
// V2: Add biomechanical bone length constraints
// V3: Add multi-view fusion support

import Foundation
import simd

// MARK: - FrameKeypoints3D

/// 3D pose keypoints lifted from 2D detections using temporal context.
///
/// This structure represents the golfer's body in 3D space, enabling
/// accurate biomechanical analysis including rotation measurements,
/// spine angles, and swing plane calculations.
///
/// # Coordinate System
/// - Right-handed coordinate system
/// - X: Positive toward target (down the line)
/// - Y: Positive upward (against gravity)
/// - Z: Positive toward camera (face-on view)
/// - Origin: Ground level at the ball position (when available) or mid-stance
///
/// # Temporal Lifting
/// 3D positions are estimated from 2D keypoints using temporal context.
/// Single-frame 2D→3D lifting is inherently ambiguous (depth is unknown).
/// By analyzing motion patterns across multiple frames, we can resolve
/// depth ambiguity and produce more accurate 3D reconstructions.
///
/// Uses temporal transformer-based architecture for 2D-to-3D pose lifting.
public struct FrameKeypoints3D: Identifiable, Codable, Sendable {
    // MARK: - Properties

    /// Unique identifier
    public let id: UUID

    /// Reference to the source 2D keypoints
    public let keypoints2DId: UUID

    /// Frame index in sequence
    public let frameIndex: Int

    /// Timestamp from source frame
    public let timestamp: TimeInterval

    /// Array of 3D joint positions in world coordinates (meters)
    /// Index corresponds to JointIndex enum
    public let joints: [Joint3D]

    /// Global body position (pelvis/root position)
    public let rootPosition: SIMD3<Float>

    /// Global body orientation as quaternion
    public let rootOrientation: simd_quatf

    /// Confidence score for the 3D reconstruction (0-1)
    public let reconstructionConfidence: Float

    /// 3D Club data (if available)
    public var club: Club3D?

    /// 3D Swing Plane (if available)
    public var swingPlane: SwingPlane3D?

    /// Whether temporal smoothing has been applied
    public let isTemporallySmoothed: Bool

    /// Number of frames used for temporal context
    public let temporalWindowSize: Int

    // MARK: - Initialization

    public init(
        keypoints2DId: UUID,
        frameIndex: Int,
        timestamp: TimeInterval,
        joints: [Joint3D],
        rootPosition: SIMD3<Float>,
        rootOrientation: simd_quatf,
        reconstructionConfidence: Float,
        club: Club3D? = nil,
        swingPlane: SwingPlane3D? = nil,
        isTemporallySmoothed: Bool = false,
        temporalWindowSize: Int = 1
    ) {
        self.id = UUID()
        self.keypoints2DId = keypoints2DId
        self.frameIndex = frameIndex
        self.timestamp = timestamp
        self.joints = joints
        self.rootPosition = rootPosition
        self.rootOrientation = rootOrientation
        self.reconstructionConfidence = reconstructionConfidence
        self.club = club
        self.swingPlane = swingPlane
        self.isTemporallySmoothed = isTemporallySmoothed
        self.temporalWindowSize = temporalWindowSize
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case id
        case keypoints2DId
        case frameIndex
        case timestamp
        case joints
        case rootPosition
        case rootOrientation
        case reconstructionConfidence
        case club
        case swingPlane
        case isTemporallySmoothed
        case temporalWindowSize
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        keypoints2DId = try container.decode(UUID.self, forKey: .keypoints2DId)
        frameIndex = try container.decode(Int.self, forKey: .frameIndex)
        timestamp = try container.decode(TimeInterval.self, forKey: .timestamp)
        joints = try container.decode([Joint3D].self, forKey: .joints)

        let posRaw = try container.decode([Float].self, forKey: .rootPosition)
        let s = Joint3D.sanitize
        rootPosition = SIMD3<Float>(s(posRaw[0]), s(posRaw[1]), s(posRaw[2]))

        let quatRaw = try container.decode([Float].self, forKey: .rootOrientation)
        // simd_quatf(vector:) takes (x, y, z, w)
        rootOrientation = simd_quatf(vector: SIMD4<Float>(s(quatRaw[0]), s(quatRaw[1]), s(quatRaw[2]), s(quatRaw[3])))

        reconstructionConfidence = try s(container.decode(Float.self, forKey: .reconstructionConfidence))
        club = try container.decodeIfPresent(Club3D.self, forKey: .club)
        swingPlane = try container.decodeIfPresent(SwingPlane3D.self, forKey: .swingPlane)
        isTemporallySmoothed = try container.decode(Bool.self, forKey: .isTemporallySmoothed)
        temporalWindowSize = try container.decode(Int.self, forKey: .temporalWindowSize)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(keypoints2DId, forKey: .keypoints2DId)
        try container.encode(frameIndex, forKey: .frameIndex)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(joints, forKey: .joints)

        // Sanitize NaN/Inf in SIMD values — broken CoreML execution plans can
        // produce NaN that propagates through root displacement and orientation.
        let s = Joint3D.sanitize
        let posArray = [s(rootPosition.x), s(rootPosition.y), s(rootPosition.z)]
        try container.encode(posArray, forKey: .rootPosition)

        let quatVec = rootOrientation.vector
        let quatArray = [s(quatVec.x), s(quatVec.y), s(quatVec.z), s(quatVec.w)]
        try container.encode(quatArray, forKey: .rootOrientation)

        try container.encode(s(reconstructionConfidence), forKey: .reconstructionConfidence)
        try container.encodeIfPresent(club, forKey: .club)
        try container.encodeIfPresent(swingPlane, forKey: .swingPlane)
        try container.encode(isTemporallySmoothed, forKey: .isTemporallySmoothed)
        try container.encode(temporalWindowSize, forKey: .temporalWindowSize)
    }

    // MARK: - Joint Accessors

    /// Get joint by index
    public func joint(at index: JointIndex) -> Joint3D? {
        guard index.rawValue < joints.count else { return nil }
        return joints[index.rawValue]
    }

    /// Pelvis (root) joint
    public var pelvis: Joint3D? {
        joint(at: .pelvis)
    }

    /// Spine joint
    public var spine: Joint3D? {
        joint(at: .spine)
    }

    /// Chest/thorax joint
    public var chest: Joint3D? {
        joint(at: .chest)
    }

    /// Neck joint
    public var neck: Joint3D? {
        joint(at: .neck)
    }

    /// Head joint
    public var head: Joint3D? {
        joint(at: .head)
    }

    /// Left shoulder
    public var leftShoulder: Joint3D? {
        joint(at: .leftShoulder)
    }

    /// Right shoulder
    public var rightShoulder: Joint3D? {
        joint(at: .rightShoulder)
    }

    /// Left elbow
    public var leftElbow: Joint3D? {
        joint(at: .leftElbow)
    }

    /// Right elbow
    public var rightElbow: Joint3D? {
        joint(at: .rightElbow)
    }

    /// Left wrist
    public var leftWrist: Joint3D? {
        joint(at: .leftWrist)
    }

    /// Right wrist
    public var rightWrist: Joint3D? {
        joint(at: .rightWrist)
    }

    /// Left hip
    public var leftHip: Joint3D? {
        joint(at: .leftHip)
    }

    /// Right hip
    public var rightHip: Joint3D? {
        joint(at: .rightHip)
    }

    /// Left knee
    public var leftKnee: Joint3D? {
        joint(at: .leftKnee)
    }

    /// Right knee
    public var rightKnee: Joint3D? {
        joint(at: .rightKnee)
    }

    /// Left ankle
    public var leftAnkle: Joint3D? {
        joint(at: .leftAnkle)
    }

    /// Right ankle
    public var rightAnkle: Joint3D? {
        joint(at: .rightAnkle)
    }

    // MARK: - Derived Measurements

    /// Mid-shoulder position
    public var midShoulder: SIMD3<Float>? {
        guard let left = leftShoulder, let right = rightShoulder else { return nil }
        return (left.position + right.position) / 2.0
    }

    /// Mid-hip (pelvis center) position
    public var midHip: SIMD3<Float>? {
        guard let left = leftHip, let right = rightHip else { return nil }
        return (left.position + right.position) / 2.0
    }

    /// Mid-hand position (for swing plane calculations)
    public var midHand: SIMD3<Float>? {
        guard let left = leftWrist, let right = rightWrist else { return nil }
        return (left.position + right.position) / 2.0
    }

    /// Shoulder vector (left to right shoulder)
    /// Used for calculating shoulder rotation
    public var shoulderVector: SIMD3<Float>? {
        guard let left = leftShoulder, let right = rightShoulder else { return nil }
        return right.position - left.position
    }

    /// Hip vector (left to right hip)
    /// Used for calculating hip rotation
    public var hipVector: SIMD3<Float>? {
        guard let left = leftHip, let right = rightHip else { return nil }
        return right.position - left.position
    }

    /// Spine vector (pelvis to chest)
    /// Used for calculating spine angle and posture
    public var spineVector: SIMD3<Float>? {
        guard let hip = midHip, let shoulder = midShoulder else { return nil }
        return shoulder - hip
    }

    /// Calculate shoulder rotation angle relative to target line (degrees)
    /// Positive = open (facing target), Negative = closed (facing away)
    ///
    /// The shoulder line is projected onto the ground plane (XZ),
    /// then the angle to the target line (X-axis) is measured.
    ///
    /// Research: TPI (Titleist Performance Institute) defines shoulder
    /// turn at top of backswing as ~90° for professionals.
    public var shoulderRotationDegrees: Float? {
        guard let shoulderVec = shoulderVector else { return nil }
        // Project onto ground plane (XZ)
        let projected = SIMD2<Float>(shoulderVec.x, shoulderVec.z)
        // Angle to X-axis (target line)
        return atan2(projected.y, projected.x) * (180.0 / .pi)
    }

    /// Calculate hip rotation angle relative to target line (degrees)
    /// Same convention as shoulder rotation.
    ///
    /// Research: TPI shows professionals achieve ~45° hip turn at top,
    /// with 36° open at impact vs 19.5° for amateurs.
    public var hipRotationDegrees: Float? {
        guard let hipVec = hipVector else { return nil }
        let projected = SIMD2<Float>(hipVec.x, hipVec.z)
        return atan2(projected.y, projected.x) * (180.0 / .pi)
    }

    /// X-Factor: Shoulder turn minus hip turn (degrees)
    /// This separation creates torque for power generation.
    ///
    /// Research: TPI data shows professionals average 45° X-factor
    /// at top of backswing, amateurs average 25°.
    /// X-Factor: shoulder rotation minus hip rotation (signed, degrees).
    /// - Positive: shoulders more rotated than hips (typical at top of backswing)
    /// - Negative: hips more rotated than shoulders (typical in downswing/follow-through)
    public var xFactor: Float? {
        guard let shoulder = shoulderRotationDegrees,
              let hip = hipRotationDegrees else { return nil }
        return shoulder - hip
    }

    /// Spine tilt angle from vertical (degrees)
    /// Measured in the sagittal plane (side view).
    ///
    /// Research: Address spine tilt is typically 30-40° forward.
    /// Maintaining this angle through impact is critical.
    public var spineTiltDegrees: Float? {
        guard let spineVec = spineVector else { return nil }
        // Guard against zero-length spine vector which would produce NaN
        let length = simd_length(spineVec)
        guard length > 1e-6 else { return nil }
        let normalized = spineVec / length
        let vertical = SIMD3<Float>(0, 1, 0)
        let dot = simd_dot(normalized, vertical)
        // Clamp dot product to valid acos range to prevent NaN from floating point errors
        let clampedDot = max(-1.0, min(1.0, dot))
        let result = acos(clampedDot) * (180.0 / .pi)
        // Final NaN check
        return result.isNaN ? nil : result
    }

    /// Spine side bend angle (degrees)
    /// Positive = leaning toward target, Negative = leaning away
    ///
    /// Research: At impact, professionals have 5-10° of side bend
    /// away from target to maintain posture.
    public var spineSideBendDegrees: Float? {
        guard let spineVec = spineVector else { return nil }
        // Guard against zero-length spine vector
        guard simd_length(spineVec) > 1e-6 else { return nil }
        // Project spine onto frontal plane (XY) — lateral tilt toward/away from target.
        // X = toward target, Y = up.
        // atan2(y:, x:) with y=spineVec.x (lateral), x=spineVec.y (vertical):
        //   Upright spine (x=0, y>0) → atan2(0, +) = 0°
        //   Leaning toward target (x>0) → positive angle
        //   Leaning away from target (x<0) → negative angle
        // (Previous code used YZ plane which measured tilt toward/away from camera — wrong axis.)
        let result = atan2(spineVec.x, spineVec.y) * (180.0 / .pi)
        return result.isNaN ? nil : result
    }

    /// Center of Mass (Approximate)
    /// Calculated using simplified Zatsiorsky metadata for golfer position
    ///
    /// Weights:
    /// - Pelvis/Torso: 50%
    /// - Legs: 30% (15% each)
    /// - Arms: 10% (5% each)
    /// - Head: 10%
    public var centerOfMass: SIMD3<Float>? {
        guard let pelvis = pelvis?.position,
              let chest = chest?.position,
              let head = head?.position,
              let lHip = leftHip?.position,
              let rHip = rightHip?.position,
              let lKnee = leftKnee?.position,
              let rKnee = rightKnee?.position,
              let lAnkle = leftAnkle?.position,
              let rAnkle = rightAnkle?.position,
              let lShoulder = leftShoulder?.position,
              let rShoulder = rightShoulder?.position,
              let lElbow = leftElbow?.position,
              let rElbow = rightElbow?.position else {
            return nil
        }

        // Segment Centers
        let torsoCenter = (pelvis + chest) / 2.0
        let headCenter = head

        let lLegCenter = (lHip + lKnee + lAnkle) / 3.0
        let rLegCenter = (rHip + rKnee + rAnkle) / 3.0

        let lArmCenter = (lShoulder + lElbow) / 2.0 // Hands often move fast, ignore for stability base
        let rArmCenter = (rShoulder + rElbow) / 2.0

        // Weighted Sum
        // Torso (50%)
        let torsoPart = torsoCenter * 0.50

        // Head (10%)
        let headPart = headCenter * 0.10

        // Legs (30%)
        let legsPart = (lLegCenter * 0.15) + (rLegCenter * 0.15)

        // Arms (10%)
        let armsPart = (lArmCenter * 0.05) + (rArmCenter * 0.05)

        return torsoPart + headPart + legsPart + armsPart
    }

    // MARK: - Validation and Sanitization Utilities

    /// Checks whether a joint's position is considered a fallback point.
    ///
    /// Fallback points are defined as having positions exactly at (1.0, 0.0)
    /// which indicates a default or invalid detection.
    /// - Parameter joint: The Joint3D to check.
    /// - Returns: True if the joint position is the fallback point, false otherwise.
    public static func isFallbackPoint(_ joint: Joint3D) -> Bool {
        // Position fallback check for 2D fallback (x=1.0, y=0.0 in 3D XY plane)
        // We check XY components only as fallback is defined in 2D coordinates.
        joint.position.x == 1.0 && joint.position.y == 0.0
    }

    /// Validates whether the current FrameKeypoints3D instance
    /// is suitable for biomechanical analysis.
    ///
    /// Checks include:
    /// - At least 14 joints with confidence > 0.3 and not fallback points.
    /// - Both shoulders and both wrists must be present and valid.
    ///
    /// Invalid joints are those with:
    /// - Confidence == 0
    /// - Confidence ≤ 0.3
    /// - Position == fallback (1.0, 0.0)
    public var isValidForBiomechanics: Bool {
        // Count joints with confidence > 0.3 and not fallback points
        let validJointCount = joints.count(where: {
            $0.confidence > 0.3 && !FrameKeypoints3D.isFallbackPoint($0)
        })

        if validJointCount < 14 {
            return false
        }

        // Check both shoulders
        guard let leftShoulder = joint(at: .leftShoulder),
              let rightShoulder = joint(at: .rightShoulder),
              leftShoulder.confidence > 0.3,
              rightShoulder.confidence > 0.3,
              !FrameKeypoints3D.isFallbackPoint(leftShoulder),
              !FrameKeypoints3D.isFallbackPoint(rightShoulder) else {
            return false
        }

        // Check both wrists
        guard let leftWrist = joint(at: .leftWrist),
              let rightWrist = joint(at: .rightWrist),
              leftWrist.confidence > 0.3,
              rightWrist.confidence > 0.3,
              !FrameKeypoints3D.isFallbackPoint(leftWrist),
              !FrameKeypoints3D.isFallbackPoint(rightWrist) else {
            return false
        }

        return true
    }

    /// Sanitizes an array of FrameKeypoints3D by removing invalid or incomplete frames.
    ///
    /// Filtering criteria:
    /// - Remove frames with fewer than 14 joints having confidence > 0.3 and not fallback.
    /// - Remove frames where both shoulders or both wrists are missing or invalid.
    /// - A joint is invalid if:
    ///   - Confidence is 0
    ///   - Confidence ≤ 0.3
    ///   - Position equals fallback point (1.0, 0.0)
    ///
    /// - Parameter input: An array of FrameKeypoints3D frames to sanitize.
    /// - Returns: An array of frames that pass the validation checks.
    public static func sanitizedFrames(_ input: [FrameKeypoints3D]) -> [FrameKeypoints3D] {
        input.filter(\.isValidForBiomechanics)
    }
}

// MARK: - Joint3D

/// A single 3D joint with position, velocity, and confidence.
public struct Joint3D: Codable, Sendable {
    /// Position in world coordinates (meters).
    /// COORDINATE SPACE: World3D space — Y-up, Z-toward-camera (RealityKit convention).
    /// Absolute: root displacement applied, pelvis tracks camera-space XY motion.
    public let position: SIMD3<Float>

    /// Velocity in world coordinates (meters/second)
    /// Computed from temporal differences when available
    public let velocity: SIMD3<Float>?

    /// Confidence score (0-1)
    public let confidence: Float

    /// Whether this joint was occluded and estimated
    public let isEstimated: Bool

    public init(
        position: SIMD3<Float>,
        velocity: SIMD3<Float>? = nil,
        confidence: Float,
        isEstimated: Bool = false
    ) {
        self.position = position
        self.velocity = velocity
        self.confidence = confidence
        self.isEstimated = isEstimated
    }

    // MARK: - Custom Codable (NaN safety)

    // JSONEncoder crashes on NaN/Inf ("Unable to encode Float.nan directly in JSON").
    // Broken CoreML execution plans can produce NaN values that propagate through
    // the 3D pose pipeline into Joint3D positions. Sanitize on encode as a safety net.

    private enum CodingKeys: String, CodingKey {
        case position
        case velocity
        case confidence
        case isEstimated
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let posRaw = try container.decode([Float].self, forKey: .position)
        position = SIMD3<Float>(
            Self.sanitize(posRaw[0]),
            Self.sanitize(posRaw[1]),
            Self.sanitize(posRaw[2])
        )
        if let velRaw = try container.decodeIfPresent([Float].self, forKey: .velocity) {
            velocity = SIMD3<Float>(
                Self.sanitize(velRaw[0]),
                Self.sanitize(velRaw[1]),
                Self.sanitize(velRaw[2])
            )
        } else {
            velocity = nil
        }
        confidence = try Self.sanitize(container.decode(Float.self, forKey: .confidence))
        isEstimated = try container.decode(Bool.self, forKey: .isEstimated)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(
            [Self.sanitize(position.x), Self.sanitize(position.y), Self.sanitize(position.z)],
            forKey: .position
        )
        if let vel = velocity {
            try container.encode(
                [Self.sanitize(vel.x), Self.sanitize(vel.y), Self.sanitize(vel.z)],
                forKey: .velocity
            )
        }
        try container.encode(Self.sanitize(confidence), forKey: .confidence)
        try container.encode(isEstimated, forKey: .isEstimated)
    }

    /// Replace NaN/Inf with 0 to prevent JSON encoding crashes.
    @inline(__always)
    static func sanitize(_ value: Float) -> Float {
        value.isFinite ? value : 0
    }

    /// Speed magnitude (meters/second)
    public var speed: Float? {
        guard let vel = velocity else { return nil }
        return simd_length(vel)
    }

    /// Speed in miles per hour
    public var speedMPH: Float? {
        guard let s = speed else { return nil }
        return s * 2.236_94 // m/s to mph
    }
}

// MARK: - JointIndex

/// 3D skeleton joint indices
/// Based on Human3.6M / SMPL format with 17 core joints
public enum JointIndex: Int, CaseIterable, Codable, Sendable {
    case pelvis = 0 // Root/hips center
    case leftHip = 1
    case rightHip = 2
    case spine = 3 // Lower back
    case leftKnee = 4
    case rightKnee = 5
    case chest = 6 // Mid-spine/thorax
    case leftAnkle = 7
    case rightAnkle = 8
    case neck = 9 // Upper spine
    case leftToe = 10
    case rightToe = 11
    case head = 12
    case leftShoulder = 13
    case rightShoulder = 14
    case leftElbow = 15
    case rightElbow = 16
    case leftWrist = 17
    case rightWrist = 18
    case clubShaft = 19
    case clubHosel = 20
    case clubHeel = 21
    case clubToeDown = 22
    case clubToeUp = 23

    /// Human-readable name
    public var name: String {
        switch self {
        case .pelvis: "Pelvis"
        case .leftHip: "Left Hip"
        case .rightHip: "Right Hip"
        case .spine: "Spine"
        case .leftKnee: "Left Knee"
        case .rightKnee: "Right Knee"
        case .chest: "Chest"
        case .leftAnkle: "Left Ankle"
        case .rightAnkle: "Right Ankle"
        case .neck: "Neck"
        case .leftToe: "Left Toe"
        case .rightToe: "Right Toe"
        case .head: "Head"
        case .leftShoulder: "Left Shoulder"
        case .rightShoulder: "Right Shoulder"
        case .leftElbow: "Left Elbow"
        case .rightElbow: "Right Elbow"
        case .leftWrist: "Left Wrist"
        case .rightWrist: "Right Wrist"
        case .clubShaft: "Club Shaft"
        case .clubHosel: "Club Hosel"
        case .clubHeel: "Club Heel"
        case .clubToeDown: "Club Toe Down"
        case .clubToeUp: "Club Toe Up"
        }
    }
}

// MARK: - StandardBoneLengths

/// Reference bone lengths for adults (in meters)
/// Used for enforcing anatomical constraints during 3D reconstruction
///
/// Research: Based on NASA anthropometric data and Human3.6M dataset statistics
public enum StandardBoneLengths {
    /// Upper arm (shoulder to elbow)
    public static let upperArm: Float = 0.28

    /// Forearm (elbow to wrist)
    public static let forearm: Float = 0.25

    /// Upper leg (hip to knee)
    public static let upperLeg: Float = 0.42

    /// Lower leg (knee to ankle)
    public static let lowerLeg: Float = 0.40

    /// Torso (pelvis to chest)
    public static let torso: Float = 0.45

    /// Shoulder width
    public static let shoulderWidth: Float = 0.40

    /// Hip width
    public static let hipWidth: Float = 0.28

    /// Scale factor range for individual variation (0.8 to 1.2)
    public static let scaleRange: ClosedRange<Float> = 0.8 ... 1.2
}

// MARK: - Bone3DConnection

/// Bone connections for 3D skeleton visualization
public struct Bone3DConnection: Sendable, Hashable, Equatable {
    public let from: JointIndex
    public let to: JointIndex
    public let referenceLengthMeters: Float

    public init(from: JointIndex, to: JointIndex, length: Float) {
        self.from = from
        self.to = to
        self.referenceLengthMeters = length
    }

    /// Equality based on joint connections only (not reference length)
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.from == rhs.from && lhs.to == rhs.to
    }

    /// Hash based on joint connections only
    public func hash(into hasher: inout Hasher) {
        hasher.combine(from)
        hasher.combine(to)
    }
}

/// Standard 3D skeleton bone connections
public let skeleton3DConnections: [Bone3DConnection] = [
    // Spine
    Bone3DConnection(from: .pelvis, to: .spine, length: 0.20),
    Bone3DConnection(from: .spine, to: .chest, length: 0.20),
    Bone3DConnection(from: .chest, to: .neck, length: 0.15),
    Bone3DConnection(from: .neck, to: .head, length: 0.12),
    // Crossbars (shoulder plane and hip plane for body width readability)
    Bone3DConnection(from: .leftShoulder, to: .rightShoulder, length: 0.36),
    Bone3DConnection(from: .leftHip, to: .rightHip, length: 0.24),
    // Left arm
    Bone3DConnection(from: .chest, to: .leftShoulder, length: 0.18),
    Bone3DConnection(from: .leftShoulder, to: .leftElbow, length: StandardBoneLengths.upperArm),
    Bone3DConnection(from: .leftElbow, to: .leftWrist, length: StandardBoneLengths.forearm),
    // Right arm
    Bone3DConnection(from: .chest, to: .rightShoulder, length: 0.18),
    Bone3DConnection(from: .rightShoulder, to: .rightElbow, length: StandardBoneLengths.upperArm),
    Bone3DConnection(from: .rightElbow, to: .rightWrist, length: StandardBoneLengths.forearm),
    // Left leg
    Bone3DConnection(from: .pelvis, to: .leftHip, length: 0.12),
    Bone3DConnection(from: .leftHip, to: .leftKnee, length: StandardBoneLengths.upperLeg),
    Bone3DConnection(from: .leftKnee, to: .leftAnkle, length: StandardBoneLengths.lowerLeg),
    Bone3DConnection(from: .leftAnkle, to: .leftToe, length: 0.18),
    // Right leg
    Bone3DConnection(from: .pelvis, to: .rightHip, length: 0.12),
    Bone3DConnection(from: .rightHip, to: .rightKnee, length: StandardBoneLengths.upperLeg),
    Bone3DConnection(from: .rightKnee, to: .rightAnkle, length: StandardBoneLengths.lowerLeg),
    Bone3DConnection(from: .rightAnkle, to: .rightToe, length: 0.18),
]

// MARK: - Club3D

/// 3D representation of the golf club
public struct Club3D: Codable, Sendable {
    /// Club head position in world coordinates (meters)
    public let head: SIMD3<Float>

    /// Grip/Hand position in world coordinates (meters)
    public let grip: SIMD3<Float>

    /// Heel position (optional)
    public let heel: SIMD3<Float>?

    /// Toe position (optional)
    public let toe: SIMD3<Float>?

    public init(
        head: SIMD3<Float>,
        grip: SIMD3<Float>,
        heel: SIMD3<Float>? = nil,
        toe: SIMD3<Float>? = nil
    ) {
        self.head = head
        self.grip = grip
        self.heel = heel
        self.toe = toe
    }

    // MARK: - Custom Codable (NaN safety)

    private enum CodingKeys: String, CodingKey {
        case head
        case grip
        case heel
        case toe
    }

    static func encodeSIMD3(_ v: SIMD3<Float>) -> [Float] {
        let s = Joint3D.sanitize
        return [s(v.x), s(v.y), s(v.z)]
    }

    static func decodeSIMD3(_ arr: [Float]) -> SIMD3<Float> {
        let s = Joint3D.sanitize
        return SIMD3<Float>(s(arr[0]), s(arr[1]), s(arr[2]))
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        head = try Self.decodeSIMD3(container.decode([Float].self, forKey: .head))
        grip = try Self.decodeSIMD3(container.decode([Float].self, forKey: .grip))
        heel = try container.decodeIfPresent([Float].self, forKey: .heel).map(Self.decodeSIMD3)
        toe = try container.decodeIfPresent([Float].self, forKey: .toe).map(Self.decodeSIMD3)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.encodeSIMD3(head), forKey: .head)
        try container.encode(Self.encodeSIMD3(grip), forKey: .grip)
        try container.encodeIfPresent(heel.map(Self.encodeSIMD3), forKey: .heel)
        try container.encodeIfPresent(toe.map(Self.encodeSIMD3), forKey: .toe)
    }

    /// Shaft vector (grip to head)
    public var shaftVector: SIMD3<Float> {
        head - grip
    }

    /// Shaft length in meters
    public var length: Float {
        simd_length(shaftVector)
    }
}

// MARK: - SwingPlane3D

/// 3D representation of the swing plane
public struct SwingPlane3D: Codable, Sendable {
    /// Center point of the plane (centroid of hand path)
    public let centroid: SIMD3<Float>

    /// Normal vector of the plane (pointing toward target)
    public let normal: SIMD3<Float>

    /// Radius of the plane visual (meters)
    public let radius: Float

    /// Confidence of the plane fit (0-1)
    public let confidence: Float

    public init(centroid: SIMD3<Float>, normal: SIMD3<Float>, radius: Float = 1.25, confidence: Float = 1.0) {
        self.centroid = centroid
        self.normal = normal
        self.radius = radius
        self.confidence = confidence
    }

    // MARK: - Custom Codable (NaN safety)

    private enum CodingKeys: String, CodingKey {
        case centroid
        case normal
        case radius
        case confidence
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let s = Joint3D.sanitize
        centroid = try Club3D.decodeSIMD3(container.decode([Float].self, forKey: .centroid))
        normal = try Club3D.decodeSIMD3(container.decode([Float].self, forKey: .normal))
        radius = try s(container.decode(Float.self, forKey: .radius))
        confidence = try s(container.decode(Float.self, forKey: .confidence))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let s = Joint3D.sanitize
        try container.encode(Club3D.encodeSIMD3(centroid), forKey: .centroid)
        try container.encode(Club3D.encodeSIMD3(normal), forKey: .normal)
        try container.encode(s(radius), forKey: .radius)
        try container.encode(s(confidence), forKey: .confidence)
    }
}
