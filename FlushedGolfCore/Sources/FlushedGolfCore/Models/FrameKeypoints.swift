// MARK: - FrameKeypoints.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Core 2D keypoint model
// V2: Add golf club keypoints (grip, shaft, clubhead)
// V3: Add ball position tracking

import Foundation
import simd

// MARK: - FrameKeypoints

/// 2D pose keypoints extracted from a single video frame.
///
/// Contains body joint positions in normalized image coordinates (0-1)
/// along with confidence scores for each detection. This structure
/// is the output of Pose2DService and input to Pose3DService.
///
/// # Coordinate System
/// - Origin (0, 0) is top-left of image
/// - X increases rightward, Y increases downward
/// - All coordinates normalized to [0, 1] range
///
/// # Keypoint Layout
/// Follows COCO 17-keypoint format with golf-specific extensions:
/// 0: nose, 1: left_eye, 2: right_eye, 3: left_ear, 4: right_ear,
/// 5: left_shoulder, 6: right_shoulder, 7: left_elbow, 8: right_elbow,
/// 9: left_wrist, 10: right_wrist, 11: left_hip, 12: right_hip,
/// 13: left_knee, 14: right_knee, 15: left_ankle, 16: right_ankle
public struct FrameKeypoints: Identifiable, Codable, Sendable {
    // MARK: - Properties

    /// Unique identifier
    public let id: UUID

    /// Reference to the source frame
    public let frameId: UUID

    /// Frame index in sequence
    public let frameIndex: Int

    /// Timestamp from source frame
    public let timestamp: TimeInterval

    /// Array of 2D keypoint positions
    /// Index corresponds to joint type (see KeypointIndex)
    public let keypoints: [Keypoint2D]

    /// Overall detection confidence (0-1)
    /// Computed as mean of individual keypoint confidences
    public let overallConfidence: Float

    /// Bounding box of detected person in normalized coordinates
    public let boundingBox: NormalizedRect

    /// Optional: Golf club keypoints
    /// V2: Populated when club detection model is available
    public let clubKeypoints: ClubKeypoints?

    /// Whether this frame has been smoothed/filtered
    public let isSmoothed: Bool

    /// Body scale factor (reference width in normalized units)
    /// Used to normalize linear distances (e.g. hand speed) relative to body size.
    /// Typically derived from shoulder width or hip width.
    /// Default is 1.0 if no reference keypoints are available.
    public let bodyScaleFactor: Float

    // MARK: - Initialization

    public init(
        frameId: UUID,
        frameIndex: Int,
        timestamp: TimeInterval,
        keypoints: [Keypoint2D],
        boundingBox: NormalizedRect,
        clubKeypoints: ClubKeypoints? = nil,
        isSmoothed: Bool = false
    ) {
        self.id = UUID()
        self.frameId = frameId
        self.frameIndex = frameIndex
        self.timestamp = timestamp
        self.keypoints = keypoints
        self.overallConfidence = keypoints.isEmpty ? 0 :
            keypoints.map(\.confidence).reduce(0, +) / Float(keypoints.count)
        self.boundingBox = boundingBox
        self.isSmoothed = isSmoothed

        // Auto-extract club keypoints from 22-joint array if not provided explicitly
        if clubKeypoints == nil, keypoints.count >= 22 {
            let shaft = keypoints[KeypointIndex.clubShaft.rawValue]
            let hosel = keypoints[KeypointIndex.clubHosel.rawValue]
            let heel = keypoints[KeypointIndex.clubHeel.rawValue]
            let toeDown = keypoints[KeypointIndex.clubToeDown.rawValue]
            let toeUp = keypoints[KeypointIndex.clubToeUp.rawValue]

            // Confidence is average of the five club keypoints
            let clubConf = (shaft.confidence + hosel.confidence + heel.confidence + toeDown.confidence + toeUp
                .confidence) / 5.0

            self.clubKeypoints = ClubKeypoints(
                shaft: shaft,
                hosel: hosel,
                heel: heel,
                toeDown: toeDown,
                toeUp: toeUp,
                confidence: clubConf
            )
        } else {
            self.clubKeypoints = clubKeypoints
        }

        // Calculate Body Scale Factor
        // Priority 1: Shoulder Width
        // Priority 2: Hip Width
        // Fallback: 1.0

        let lsIndex = KeypointIndex.leftShoulder.rawValue
        let rsIndex = KeypointIndex.rightShoulder.rawValue
        let lhIndex = KeypointIndex.leftHip.rawValue
        let rhIndex = KeypointIndex.rightHip.rawValue

        var scale: Float = 1.0

        /// Helper to get valid point
        func getPoint(_ index: Int) -> SIMD2<Float>? {
            guard index < keypoints.count else { return nil }
            let kp = keypoints[index]
            return kp.confidence > 0.3 ? kp.position : nil
        }

        if let ls = getPoint(lsIndex), let rs = getPoint(rsIndex) {
            scale = simd_distance(ls, rs)
        } else if let lh = getPoint(lhIndex), let rh = getPoint(rhIndex) {
            scale = simd_distance(lh, rh)
        }

        // Prevent zero or tiny scale causing division by zero downstream
        self.bodyScaleFactor = scale > 0.01 ? scale : 1.0
    }

    // MARK: - Keypoint Accessors

    /// Get keypoint by index type
    public func keypoint(at index: KeypointIndex) -> Keypoint2D? {
        guard index.rawValue < keypoints.count else { return nil }
        return keypoints[index.rawValue]
    }

    /// Left shoulder position
    public var leftShoulder: Keypoint2D? {
        keypoint(at: .leftShoulder)
    }

    /// Right shoulder position
    public var rightShoulder: Keypoint2D? {
        keypoint(at: .rightShoulder)
    }

    /// Left hip position
    public var leftHip: Keypoint2D? {
        keypoint(at: .leftHip)
    }

    /// Right hip position
    public var rightHip: Keypoint2D? {
        keypoint(at: .rightHip)
    }

    /// Left wrist position
    public var leftWrist: Keypoint2D? {
        keypoint(at: .leftWrist)
    }

    /// Right wrist position
    public var rightWrist: Keypoint2D? {
        keypoint(at: .rightWrist)
    }

    /// Mid-shoulder point (average of left and right shoulder)
    public var midShoulder: SIMD2<Float>? {
        guard let left = leftShoulder, let right = rightShoulder else { return nil }
        return (left.position + right.position) / 2.0
    }

    /// Mid-hip point (average of left and right hip)
    public var midHip: SIMD2<Float>? {
        guard let left = leftHip, let right = rightHip else { return nil }
        return (left.position + right.position) / 2.0
    }

    /// Mid-hand point (average of left and right wrist)
    /// Used for swing plane calculations
    public var midHand: SIMD2<Float>? {
        guard let left = leftWrist, let right = rightWrist else { return nil }
        return (left.position + right.position) / 2.0
    }

    /// Spine vector (mid-hip to mid-shoulder)
    public var spineVector: SIMD2<Float>? {
        guard let shoulder = midShoulder, let hip = midHip else { return nil }
        return shoulder - hip
    }

    // MARK: - Codable

    enum CodingKeys: String, CodingKey {
        case id
        case frameId
        case frameIndex
        case timestamp
        case keypoints
        case overallConfidence
        case boundingBox
        case clubKeypoints
        case isSmoothed
        case bodyScaleFactor
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        frameId = try container.decode(UUID.self, forKey: .frameId)
        frameIndex = try container.decode(Int.self, forKey: .frameIndex)
        timestamp = try container.decode(TimeInterval.self, forKey: .timestamp)
        keypoints = try container.decode([Keypoint2D].self, forKey: .keypoints)
        overallConfidence = try container.decode(Float.self, forKey: .overallConfidence)
        boundingBox = try container.decode(NormalizedRect.self, forKey: .boundingBox)
        clubKeypoints = try container.decodeIfPresent(ClubKeypoints.self, forKey: .clubKeypoints)
        isSmoothed = try container.decode(Bool.self, forKey: .isSmoothed)
        // Backward compatibility: default to 1.0 if missing
        bodyScaleFactor = try container.decodeIfPresent(Float.self, forKey: .bodyScaleFactor) ?? 1.0
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(frameId, forKey: .frameId)
        try container.encode(frameIndex, forKey: .frameIndex)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(keypoints, forKey: .keypoints)
        try container.encode(overallConfidence, forKey: .overallConfidence)
        try container.encode(boundingBox, forKey: .boundingBox)
        try container.encodeIfPresent(clubKeypoints, forKey: .clubKeypoints)
        try container.encode(isSmoothed, forKey: .isSmoothed)
        try container.encode(bodyScaleFactor, forKey: .bodyScaleFactor)
    }
}

// MARK: - Keypoint2D

/// A single 2D keypoint with position and confidence.
///
/// # Coordinate Space
/// - COORDINATE SPACE: Display space [0,1] normalized, top-left origin, AFTER orientation transform.
/// - After Pass 1, all keypoint positions are in display space.
public struct Keypoint2D: Codable, Sendable {
    /// Position in display-space normalized image coordinates [0,1] after Pass 1.
    /// COORDINATE SPACE: Display space — post-orientation transform.
    public let position: SIMD2<Float>

    /// Detection confidence (0-1)
    public let confidence: Float

    /// X coordinate in display space (convenience accessor)
    public var x: Float {
        position.x
    }

    /// Y coordinate in display space (convenience accessor)
    public var y: Float {
        position.y
    }

    public init(x: Float, y: Float, confidence: Float) {
        self.position = SIMD2<Float>(x, y)
        self.confidence = confidence
    }

    public init(position: SIMD2<Float>, confidence: Float) {
        self.position = position
        self.confidence = confidence
    }

    /// Check if keypoint is valid (confidence above threshold)
    public func isValid(threshold: Float = 0.3) -> Bool {
        confidence >= threshold
    }

    /// Convert to pixel coordinates
    public func toPixels(width: Int, height: Int) -> CGPoint {
        CGPoint(
            x: CGFloat(position.x) * CGFloat(width),
            y: CGFloat(position.y) * CGFloat(height)
        )
    }

    // MARK: - Custom Codable (NaN/Inf sanitization)

    enum CodingKeys: String, CodingKey {
        case position
        case confidence
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Sanitize SIMD2<Float> to prevent JSONEncoder crash on NaN/Inf
        let safePosition = SIMD2<Float>(
            position.x.isFinite ? position.x : 0,
            position.y.isFinite ? position.y : 0
        )
        try container.encode(safePosition, forKey: .position)
        try container.encode(confidence.isFinite ? confidence : 0, forKey: .confidence)
    }
}

// MARK: - KeypointIndex

/// COCO-format keypoint indices
public enum KeypointIndex: Int, CaseIterable, Codable, Sendable {
    case nose = 0
    case leftEye = 1
    case rightEye = 2
    case leftEar = 3
    case rightEar = 4
    case leftShoulder = 5
    case rightShoulder = 6
    case leftElbow = 7
    case rightElbow = 8
    case leftWrist = 9
    case rightWrist = 10
    case leftHip = 11
    case rightHip = 12
    case leftKnee = 13
    case rightKnee = 14
    case leftAnkle = 15
    case rightAnkle = 16
    case clubShaft = 17
    case clubHosel = 18
    case clubHeel = 19
    case clubToeDown = 20
    case clubToeUp = 21

    /// Human-readable name for the keypoint
    public var name: String {
        switch self {
        case .nose: "Nose"
        case .leftEye: "Left Eye"
        case .rightEye: "Right Eye"
        case .leftEar: "Left Ear"
        case .rightEar: "Right Ear"
        case .leftShoulder: "Left Shoulder"
        case .rightShoulder: "Right Shoulder"
        case .leftElbow: "Left Elbow"
        case .rightElbow: "Right Elbow"
        case .leftWrist: "Left Wrist"
        case .rightWrist: "Right Wrist"
        case .leftHip: "Left Hip"
        case .rightHip: "Right Hip"
        case .leftKnee: "Left Knee"
        case .rightKnee: "Right Knee"
        case .leftAnkle: "Left Ankle"
        case .rightAnkle: "Right Ankle"
        case .clubShaft: "Club Shaft"
        case .clubHosel: "Club Hosel"
        case .clubHeel: "Club Heel"
        case .clubToeDown: "Club Toe Down"
        case .clubToeUp: "Club Toe Up"
        }
    }
}

// MARK: - ClubKeypoints

/// Golf club keypoint positions
/// V2: Extended from basic detection
/// V3: Pro-Level 22-joint support (Shaft, Hosel, Heel, ToeDown, ToeUp)
public struct ClubKeypoints: Codable, Sendable {
    /// Club shaft (near hands/grip)
    public let shaft: Keypoint2D?

    /// Club hosel (where shaft meets head)
    public let hosel: Keypoint2D?

    /// Club heel
    public let heel: Keypoint2D?

    /// Club toe (bottom/down position)
    public let toeDown: Keypoint2D?

    /// Club toe (top/up position)
    public let toeUp: Keypoint2D?

    /// Detection confidence for club as a whole
    public let confidence: Float

    public init(
        shaft: Keypoint2D?,
        hosel: Keypoint2D?,
        heel: Keypoint2D?,
        toeDown: Keypoint2D?,
        toeUp: Keypoint2D?,
        confidence: Float
    ) {
        self.shaft = shaft
        self.hosel = hosel
        self.heel = heel
        self.toeDown = toeDown
        self.toeUp = toeUp
        self.confidence = confidence
    }

    /// Legacy grip accessor (maps to shaft)
    public var grip: Keypoint2D? {
        shaft
    }

    /// Legacy club head accessor (maps to hosel or heel)
    public var clubHead: Keypoint2D? {
        hosel ?? heel
    }

    /// Club shaft vector (grip to head)
    public var shaftVector: SIMD2<Float>? {
        guard let g = shaft, let h = clubHead else { return nil }
        return h.position - g.position
    }

    /// Estimated club length in normalized units
    public var estimatedLength: Float? {
        guard let g = shaft, let h = clubHead else { return nil }
        return simd_length(h.position - g.position)
    }
}

// MARK: - NormalizedRect

/// Rectangle in normalized coordinates (0-1).
///
/// COORDINATE SPACE: Display space [0,1] after Pass 1 orientation transform.
public struct NormalizedRect: Codable, Sendable {
    /// Top-left X coordinate (display space)
    public let x: Float

    /// Top-left Y coordinate (display space)
    public let y: Float

    /// Width
    public let width: Float

    /// Height
    public let height: Float

    public init(x: Float, y: Float, width: Float, height: Float) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Center point of the rectangle
    public var center: SIMD2<Float> {
        SIMD2<Float>(x + width / 2, y + height / 2)
    }

    /// Area of the rectangle
    public var area: Float {
        width * height
    }

    /// Convert to CGRect in pixel coordinates
    public func toPixels(width imageWidth: Int, height imageHeight: Int) -> CGRect {
        CGRect(
            x: CGFloat(x) * CGFloat(imageWidth),
            y: CGFloat(y) * CGFloat(imageHeight),
            width: CGFloat(width) * CGFloat(imageWidth),
            height: CGFloat(height) * CGFloat(imageHeight)
        )
    }
}

// MARK: - BoneConnection

/// Defines bone connections for skeleton visualization
public struct BoneConnection: Sendable {
    public let from: KeypointIndex
    public let to: KeypointIndex

    public init(from: KeypointIndex, to: KeypointIndex) {
        self.from = from
        self.to = to
    }
}

/// Standard COCO skeleton connections
public let cocoSkeletonConnections: [BoneConnection] = [
    // Head
    BoneConnection(from: .nose, to: .leftEye),
    BoneConnection(from: .nose, to: .rightEye),
    BoneConnection(from: .leftEye, to: .leftEar),
    BoneConnection(from: .rightEye, to: .rightEar),
    // Torso
    BoneConnection(from: .leftShoulder, to: .rightShoulder),
    BoneConnection(from: .leftShoulder, to: .leftHip),
    BoneConnection(from: .rightShoulder, to: .rightHip),
    BoneConnection(from: .leftHip, to: .rightHip),
    // Left arm
    BoneConnection(from: .leftShoulder, to: .leftElbow),
    BoneConnection(from: .leftElbow, to: .leftWrist),
    // Right arm
    BoneConnection(from: .rightShoulder, to: .rightElbow),
    BoneConnection(from: .rightElbow, to: .rightWrist),
    // Left leg
    BoneConnection(from: .leftHip, to: .leftKnee),
    BoneConnection(from: .leftKnee, to: .leftAnkle),
    // Right leg
    BoneConnection(from: .rightHip, to: .rightKnee),
    BoneConnection(from: .rightKnee, to: .rightAnkle)
]
