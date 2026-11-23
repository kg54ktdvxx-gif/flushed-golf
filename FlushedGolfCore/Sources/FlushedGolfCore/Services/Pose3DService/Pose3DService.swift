// MARK: - Pose3DService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Core 3D pose lifting service
// V2: Add multi-view fusion support
// V3: Add SMPL body model fitting

import Foundation
import simd

// MARK: - Pose3DService

/// Service protocol for lifting 2D keypoints to 3D joint positions.
///
/// Pose3DService is responsible for:
/// 1. Converting 2D keypoints to 3D world coordinates
/// 2. Enforcing biomechanical constraints (bone lengths)
/// 3. Temporal smoothing for consistent 3D reconstruction
/// 4. Handling depth ambiguity using motion priors
///
/// # Why Temporal Lifting Improves Depth Estimates
///
/// Single-frame 2D→3D lifting is inherently ambiguous because depth
/// information is lost in the camera projection. A 2D pose could
/// correspond to infinitely many 3D configurations.
///
/// Temporal context resolves this ambiguity through:
///
/// 1. **Motion Continuity** - The body can't teleport between frames.
///    If frame N-1 shows the arm at depth Z, frame N's arm should be
///    near Z unless there's clear motion.
///
/// 2. **Velocity Consistency** - Limb velocities should be smooth.
///    Sudden depth changes that create unrealistic velocities are
///    penalized during optimization.
///
/// 3. **Biomechanical Priors** - Golf swings follow predictable
///    patterns. During downswing, hands move toward the ball
///    (increasing Z-depth toward camera in down-the-line view).
///
/// 4. **Bone Length Constraints** - Upper arm length is constant.
///    If elbow appears closer to shoulder in 2D, it must have moved
///    in depth (Z) rather than actually shortened.
///
/// Uses transformer-based architecture for robust 2D-to-3D pose lifting.
public protocol Pose3DService: Sendable {
    /// Lift 2D keypoints to 3D for a sequence of frames.
    ///
    /// - Parameters:
    ///   - frames2D: Array of 2D keypoint detections
    ///   - options: Lifting options
    /// - Returns: Array of 3D keypoints in same order
    /// - Throws: Pose3DServiceError on failure
    func liftTo3D(
        frames2D: [FrameKeypoints],
        options: Pose3DLiftingOptions
    ) async throws -> [FrameKeypoints3D]

    /// Lift a single frame to 3D (less accurate without temporal context)
    ///
    /// - Parameters:
    ///   - frame2D: Single 2D keypoint frame
    ///   - options: Lifting options
    /// - Returns: 3D keypoints for the frame
    func liftTo3D(
        frame2D: FrameKeypoints,
        options: Pose3DLiftingOptions
    ) async throws -> FrameKeypoints3D

    /// The input normalization mode used by the active 3D model.
    ///
    /// Different models normalize 2D input coordinates differently.
    /// This property must return the normalization that matches the model
    /// actually used during `liftTo3D()`. The reprojection optimizer
    /// needs this to convert 2D observations to the same coordinate space.
    ///
    /// Call after `liftTo3D()` to ensure the model has been loaded and
    /// the correct normalization is known.
    var activeNormalization: Pose3DInputNormalization { get async }

    /// Pre-warm the 3D pose model (compile/load from cache).
    ///
    /// Call before `liftTo3D()` to avoid lazy-loading latency
    /// during analysis. The default implementation is a no-op.
    func prewarm() async throws

    /// Apply bone length constraints to 3D poses
    ///
    /// Ensures anatomically plausible poses by enforcing
    /// consistent bone lengths across frames.
    ///
    /// - Parameters:
    ///   - frames3D: 3D keypoint sequence
    ///   - personHeight: Optional known height in meters
    /// - Returns: Constrained 3D poses
    func applyBoneLengthConstraints(
        frames3D: [FrameKeypoints3D],
        personHeight: Float?
    ) -> [FrameKeypoints3D]
}

// MARK: - Pose3DLiftingOptions

/// Options for 2D to 3D pose lifting
public struct Pose3DLiftingOptions: Sendable {
    /// Temporal window size for lifting (frames on each side)
    /// Larger = more context = better depth estimates
    /// But also more latency for real-time applications
    public let temporalWindowSize: Int

    /// Whether to apply temporal smoothing to output
    public let applyTemporalSmoothing: Bool

    /// Smoothing strength (0 = none, 1 = maximum)
    public let smoothingStrength: Float

    /// Whether to enforce bone length constraints
    public let enforceBoneLengths: Bool

    /// Camera intrinsic parameters (if known)
    public let cameraIntrinsics: CameraIntrinsics?

    /// Known person height in meters (improves scale accuracy)
    public let personHeight: Float?

    /// View type for lifting priors
    public let viewType: SwingViewType

    /// Optional: Key swing phase indices for plane calculation
    public let addressFrameIndex: Int?
    public let topFrameIndex: Int?
    public let impactFrameIndex: Int?

    /// Video aspect ratio (width / height) for coordinate correction.
    /// Apple Vision outputs 0-1 normalized coordinates that destroy aspect ratio.
    /// This parameter allows MotionBERT to restore correct proportions.
    /// Default: 16/9 (standard landscape video).
    public let videoAspectRatio: Float

    /// Actual frame rate of the input 2D pose sequence (after frame skipping).
    /// When set, LearnedPose3DService will resample to the model's training fps
    /// before inference (e.g., 30fps → 50fps for MotionBERT trained on Human3.6M).
    /// Default: nil = no resampling (backward compatible).
    public let inputFrameRate: Float?

    public init(
        temporalWindowSize: Int = 27,
        applyTemporalSmoothing: Bool = true,
        smoothingStrength: Float = 0.5,
        enforceBoneLengths: Bool = true,
        cameraIntrinsics: CameraIntrinsics? = nil,
        personHeight: Float? = nil,
        viewType: SwingViewType = .downTheLine,
        addressFrameIndex: Int? = nil,
        topFrameIndex: Int? = nil,
        impactFrameIndex: Int? = nil,
        videoAspectRatio: Float = 16.0 / 9.0,
        inputFrameRate: Float? = nil
    ) {
        self.temporalWindowSize = temporalWindowSize
        self.applyTemporalSmoothing = applyTemporalSmoothing
        self.smoothingStrength = smoothingStrength
        self.enforceBoneLengths = enforceBoneLengths
        self.cameraIntrinsics = cameraIntrinsics
        self.personHeight = personHeight
        self.viewType = viewType
        self.addressFrameIndex = addressFrameIndex
        self.topFrameIndex = topFrameIndex
        self.impactFrameIndex = impactFrameIndex
        self.videoAspectRatio = videoAspectRatio
        self.inputFrameRate = inputFrameRate
    }

    /// Default options for golf swing analysis
    public static let `default` = Self()

    /// Fast options with smaller temporal window
    public static let fast = Self(
        temporalWindowSize: 9,
        smoothingStrength: 0.3
    )

    /// High accuracy options with larger temporal window
    public static let highAccuracy = Self(
        temporalWindowSize: 61,
        smoothingStrength: 0.7
    )
}

// MARK: - SwingViewType

/// Camera view type for the golf swing video
public enum SwingViewType: String, Codable, Sendable {
    /// Camera behind golfer, looking at target (face-on)
    case faceOn = "face_on"

    /// Camera perpendicular to target line (down the line)
    case downTheLine = "down_the_line"

    /// Camera at 45° angle
    case diagonal

    /// Unknown or other angle
    case other

    public var displayName: String {
        switch self {
        case .faceOn: "Face-On"
        case .downTheLine: "Down the Line"
        case .diagonal: "Diagonal"
        case .other: "Other"
        }
    }

    /// Primary depth axis for this view
    /// Returns which world axis corresponds to depth (distance from camera)
    public var depthAxis: Int {
        switch self {
        case .faceOn:
            2 // Z-axis (toward/away from camera)

        case .downTheLine:
            0 // X-axis (target line direction)

        case .diagonal, .other:
            2
        }
    }
}

// MARK: - Pose3DServiceError

/// Errors that can occur during 3D pose lifting
public enum Pose3DServiceError: Error, LocalizedError, Sendable {
    /// No 2D keypoints provided
    case emptyInput

    /// Insufficient keypoints for reliable 3D reconstruction
    case insufficientKeypoints(Int, Int)

    /// Camera calibration required but not provided
    case missingCameraCalibration

    /// Bone length constraint violation too severe
    case unrealisticPose(String)

    /// Temporal window too large for input sequence
    case temporalWindowTooLarge(Int, Int)

    /// Processing failed
    case processingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            "No 2D keypoints provided for 3D lifting"

        case let .insufficientKeypoints(have, need):
            "Insufficient keypoints: have \(have), need \(need)"

        case .missingCameraCalibration:
            "Camera calibration required but not provided"

        case let .unrealisticPose(reason):
            "Unrealistic pose detected: \(reason)"

        case let .temporalWindowTooLarge(window, frames):
            "Temporal window (\(window)) larger than input (\(frames) frames)"

        case let .processingFailed(reason):
            "3D lifting failed: \(reason)"
        }
    }
}

// MARK: - Default Implementation Extension

extension Pose3DService {
    /// Default no-op prewarm for services that don't need it.
    public func prewarm() async throws {}

    /// Default normalization mode for services that don't use learned models.
    /// Overridden by `LearnedPose3DService` to return the normalization
    /// matching whichever model (MotionAGFormer or MotionBERT) was loaded.
    public var activeNormalization: Pose3DInputNormalization {
        get async { .motionAGFormer }
    }

    /// Lift with default options
    public func liftTo3D(frames2D: [FrameKeypoints]) async throws -> [FrameKeypoints3D] {
        try await liftTo3D(frames2D: frames2D, options: .default)
    }

    /// Lift single frame with default options
    public func liftTo3D(frame2D: FrameKeypoints) async throws -> FrameKeypoints3D {
        try await liftTo3D(frame2D: frame2D, options: .default)
    }

    /// Apply bone constraints with unknown height
    public func applyBoneLengthConstraints(frames3D: [FrameKeypoints3D]) -> [FrameKeypoints3D] {
        applyBoneLengthConstraints(frames3D: frames3D, personHeight: nil)
    }
}
