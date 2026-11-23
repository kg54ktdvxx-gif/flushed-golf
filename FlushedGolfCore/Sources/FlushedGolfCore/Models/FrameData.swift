// MARK: - FrameData.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Core frame extraction model
// V2: Add support for multi-camera frame synchronization
// V3: Add depth data from LiDAR-equipped devices

import CoreImage
import CoreMedia
import CoreVideo
import Foundation

// MARK: - FrameData

/// Represents a single video frame with associated metadata for analysis.
///
/// FrameData is the foundational data structure that flows through the entire
/// analysis pipeline. It contains the raw image buffer extracted from video
/// along with precise timing information needed for velocity calculations
/// and temporal analysis.
///
/// # Thread Safety
/// FrameData is designed to be immutable once created. The underlying
/// CVPixelBuffer should not be modified after frame creation.
///
/// # Memory Management
/// CVPixelBuffer is reference counted. FrameData retains the buffer
/// for the duration of its lifecycle. For long analysis sessions,
/// consider processing frames in batches to manage memory pressure.
/// Frame data containing video frame information and pixel buffer.
///
/// Note: Uses @unchecked Sendable because CVPixelBuffer is not Sendable in Swift 6.
/// FrameData is a value type (struct). Analysis result fields (`pose`, `pose3D`, `club`,
/// `phase`, `ball`) are `var` to enable copy-and-modify semantics in the pipeline, but
/// this is safe: each pipeline stage works on its own copy of the struct.
/// CVPixelBuffer instances are locked/unlocked properly by CoreML and Vision frameworks.
public struct FrameData: Identifiable, @unchecked Sendable, Codable {
    // MARK: - Properties

    /// Unique identifier for this frame
    public let id: UUID

    /// Frame index in the original video sequence (0-based)
    public let frameIndex: Int

    /// Normalized timestamp in seconds from video start
    /// Precision: microsecond accuracy for velocity calculations
    public let timestamp: TimeInterval

    /// Presentation timestamp from the video container
    /// Used for accurate frame timing and A/V sync
    public let presentationTime: CMTime

    /// The raw pixel buffer containing frame image data
    /// Format: Typically kCVPixelFormatType_32BGRA or kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    /// Note: Optional because cached analysis results don't need the heavy buffer.
    /// Mutable to allow clearing for memory management after processing.
    public var pixelBuffer: CVPixelBuffer?

    /// Frame dimensions in pixels
    public let width: Int
    public let height: Int

    /// Video frame rate (frames per second)
    /// Critical for velocity calculations: velocity = distance / (1/fps)
    public let frameRate: Double

    /// Duration of this frame in seconds
    /// Computed as 1.0 / frameRate for constant frame rate video
    public let frameDuration: TimeInterval

    /// Optional: Camera intrinsic parameters for 3D reconstruction
    /// V2: Populated when camera calibration data is available
    public let cameraIntrinsics: CameraIntrinsics?

    // MARK: - Analysis Results (mutable for pipeline updates)

    // These fields are updated progressively as the pipeline runs.
    // Using `var` allows copy-and-modify semantics (Swift value type),
    // eliminating 22 manual reconstruction sites that previously dropped
    // `ball` and `cameraIntrinsics` fields.

    /// 2D pose keypoints (skeleton)
    public var pose: FrameKeypoints?

    /// 3D pose keypoints (lifted skeleton)
    public var pose3D: FrameKeypoints3D?

    /// Golf club detection (head, shaft, grip)
    public var club: ClubDetection?

    /// Swing phase detection
    public var phase: SwingPhaseDetection?

    /// Per-frame ball detection (position and confidence).
    /// Note: Currently unused by the pipeline — ball tracking goes through
    /// BallFlightService → BallFlightResult on SwingAnalysisResult.
    /// Retained for future per-frame ball position overlay.
    public var ball: BallDetection?

    /// Grip anchor from hand pose detection (21-joint hand model).
    /// More precise than body-pose wrist for club crop guidance and wrist lag metrics.
    public var gripAnchor: GripAnchor?

    /// Whether this frame was synthesized via ML frame interpolation.
    /// Detections from synthetic frames receive a confidence penalty.
    public let isSynthetic: Bool

    // MARK: - Initialization

    /// Creates a new FrameData instance
    ///
    /// - Parameters:
    ///   - frameIndex: Zero-based index of this frame in the video
    ///   - timestamp: Time in seconds from video start
    ///   - presentationTime: CMTime from the video container
    ///   - pixelBuffer: Raw pixel data for the frame (optional)
    ///   - frameRate: Video frame rate in FPS
    ///   - cameraIntrinsics: Optional camera calibration data
    ///   - pose: Optional 2D pose keypoints
    ///   - pose3D: Optional 3D pose keypoints
    ///   - club: Optional club detection
    ///   - phase: Optional phase detection
    ///   - ball: Optional ball detection
    public init(
        frameIndex: Int,
        timestamp: TimeInterval,
        presentationTime: CMTime,
        pixelBuffer: CVPixelBuffer?,
        frameRate: Double,
        cameraIntrinsics: CameraIntrinsics? = nil,
        pose: FrameKeypoints? = nil,
        pose3D: FrameKeypoints3D? = nil,
        club: ClubDetection? = nil,
        phase: SwingPhaseDetection? = nil,
        ball: BallDetection? = nil,
        gripAnchor: GripAnchor? = nil,
        isSynthetic: Bool = false
    ) {
        self.id = UUID()
        self.frameIndex = frameIndex
        self.timestamp = timestamp
        self.presentationTime = presentationTime
        self.pixelBuffer = pixelBuffer
        self.width = pixelBuffer.map { CVPixelBufferGetWidth($0) } ?? 0
        self.height = pixelBuffer.map { CVPixelBufferGetHeight($0) } ?? 0
        self.frameRate = frameRate
        self.frameDuration = frameRate > 0 ? 1.0 / frameRate : 0
        self.cameraIntrinsics = cameraIntrinsics
        self.pose = pose
        self.pose3D = pose3D
        self.club = club
        self.phase = phase
        self.ball = ball
        self.gripAnchor = gripAnchor
        self.isSynthetic = isSynthetic
    }

    // MARK: - Codable

    enum CodingKeys: String, CodingKey {
        case id
        case frameIndex
        case timestamp
        case presentationTime
        case width
        case height
        case frameRate
        case presentationTimeScale
        case frameDuration
        case cameraIntrinsics
        case pose
        case pose3D
        case club
        case phase
        case ball
        case gripAnchor
        // `poseAnchor` (removed Oct 2026) may still be present in old caches and is ignored
        case isSynthetic
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        frameIndex = try container.decode(Int.self, forKey: .frameIndex)
        timestamp = try container.decode(TimeInterval.self, forKey: .timestamp)

        let timeValue = try container.decode(Int64.self, forKey: .presentationTime)
        // B16: Preserve actual timescale instead of hardcoding 600.
        // Old caches only stored the value (no timescale key), so fall back to 600 for backward compat.
        let timeScale = try container.decodeIfPresent(Int32.self, forKey: .presentationTimeScale) ?? 600
        presentationTime = CMTime(value: timeValue, timescale: timeScale)

        pixelBuffer = nil // Decoded frames don't have pixel buffers
        width = try container.decode(Int.self, forKey: .width)
        height = try container.decode(Int.self, forKey: .height)
        frameRate = try container.decode(Double.self, forKey: .frameRate)
        frameDuration = try container.decode(TimeInterval.self, forKey: .frameDuration)
        cameraIntrinsics = try container.decodeIfPresent(CameraIntrinsics.self, forKey: .cameraIntrinsics)
        pose = try container.decodeIfPresent(FrameKeypoints.self, forKey: .pose)
        pose3D = try container.decodeIfPresent(FrameKeypoints3D.self, forKey: .pose3D)
        club = try container.decodeIfPresent(ClubDetection.self, forKey: .club)
        phase = try container.decodeIfPresent(SwingPhaseDetection.self, forKey: .phase)
        ball = try container.decodeIfPresent(BallDetection.self, forKey: .ball)
        gripAnchor = try container.decodeIfPresent(GripAnchor.self, forKey: .gripAnchor)
        isSynthetic = try container.decodeIfPresent(Bool.self, forKey: .isSynthetic) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(frameIndex, forKey: .frameIndex)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(presentationTime.value, forKey: .presentationTime)
        try container.encode(presentationTime.timescale, forKey: .presentationTimeScale)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(frameRate, forKey: .frameRate)
        try container.encode(frameDuration, forKey: .frameDuration)
        try container.encodeIfPresent(cameraIntrinsics, forKey: .cameraIntrinsics)
        try container.encodeIfPresent(pose, forKey: .pose)
        try container.encodeIfPresent(pose3D, forKey: .pose3D)
        try container.encodeIfPresent(club, forKey: .club)
        try container.encodeIfPresent(phase, forKey: .phase)
        try container.encodeIfPresent(ball, forKey: .ball)
        try container.encodeIfPresent(gripAnchor, forKey: .gripAnchor)
        if isSynthetic { try container.encode(isSynthetic, forKey: .isSynthetic) }
    }

    // MARK: - Computed Properties

    /// Aspect ratio of the frame (width / height)
    public var aspectRatio: Double {
        guard height > 0 else { return 0 }
        return Double(width) / Double(height)
    }

    /// Returns a CIImage representation of the frame
    /// Useful for Core Image processing pipelines
    public var ciImage: CIImage? {
        guard let pixelBuffer else { return nil }
        return CIImage(cvPixelBuffer: pixelBuffer)
    }

    /// Frame size as CGSize
    public var size: CGSize {
        CGSize(width: width, height: height)
    }

    /// Returns a copy with the pixel buffer released, preserving all analysis fields.
    /// Use this instead of constructing a new FrameData when you only need to free memory.
    public func strippingPixelBuffer() -> FrameData {
        var copy = self
        copy.pixelBuffer = nil
        return copy
    }
}

// MARK: - CameraIntrinsics

/// Camera intrinsic parameters for 3D reconstruction
/// Based on pinhole camera model: K = [[fx, 0, cx], [0, fy, cy], [0, 0, 1]]
///
/// V2: Extended with distortion coefficients for lens correction
public struct CameraIntrinsics: Codable, Sendable {
    /// Focal length in pixels (x-axis)
    public let focalLengthX: Double

    /// Focal length in pixels (y-axis)
    public let focalLengthY: Double

    /// Principal point x-coordinate (typically image center)
    public let principalPointX: Double

    /// Principal point y-coordinate (typically image center)
    public let principalPointY: Double

    /// Image width used for calibration
    public let imageWidth: Int

    /// Image height used for calibration
    public let imageHeight: Int

    public init(
        focalLengthX: Double,
        focalLengthY: Double,
        principalPointX: Double,
        principalPointY: Double,
        imageWidth: Int,
        imageHeight: Int
    ) {
        self.focalLengthX = focalLengthX
        self.focalLengthY = focalLengthY
        self.principalPointX = principalPointX
        self.principalPointY = principalPointY
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
    }

    /// Default intrinsics assuming standard iPhone camera
    /// Based on typical iPhone 12/13/14 rear camera parameters
    public static func defaultiPhone(width: Int, height: Int) -> Self {
        // Typical iPhone focal length is ~26mm equivalent
        // Sensor pixel size ~1.4 microns, sensor width ~5.6mm
        // Focal length in pixels ≈ (focal_mm / sensor_width_mm) * image_width
        let focalLength = Double(max(width, height)) * 0.8 // Approximate
        return Self(
            focalLengthX: focalLength,
            focalLengthY: focalLength,
            principalPointX: Double(width) / 2.0,
            principalPointY: Double(height) / 2.0,
            imageWidth: width,
            imageHeight: height
        )
    }
}

// MARK: - FrameExtractionOptions

/// Configuration options for video frame extraction
public struct FrameExtractionOptions: Sendable {
    /// Target frame rate for extraction (nil = use video's native rate)
    /// For high-speed swing analysis, 120fps is recommended
    public let targetFrameRate: Double?

    /// Maximum number of frames to extract (nil = all frames)
    public let maxFrames: Int?

    /// Time range to extract (nil = entire video)
    public let timeRange: CMTimeRange?

    /// Whether to extract camera intrinsics from video metadata
    public let extractCameraIntrinsics: Bool

    /// Pixel format for extracted frames
    public let pixelFormat: OSType

    public init(
        targetFrameRate: Double? = nil,
        maxFrames: Int? = nil,
        timeRange: CMTimeRange? = nil,
        extractCameraIntrinsics: Bool = true,
        pixelFormat: OSType = kCVPixelFormatType_32BGRA
    ) {
        self.targetFrameRate = targetFrameRate
        self.maxFrames = maxFrames
        self.timeRange = timeRange
        self.extractCameraIntrinsics = extractCameraIntrinsics
        self.pixelFormat = pixelFormat
    }

    /// Default options for golf swing analysis
    /// Extracts all frames at native rate with BGRA format
    public static let `default` = Self()

    /// Options optimized for real-time preview (lower frame rate)
    public static let preview = Self(targetFrameRate: 30.0)

    /// Options for detailed analysis (full frame rate)
    public static let detailed = Self(
        targetFrameRate: 120.0,
        extractCameraIntrinsics: true
    )
}

// MARK: - FrameData + CustomStringConvertible

extension FrameData: CustomStringConvertible {
    public var description: String {
        "FrameData(index: \(frameIndex), time: \(String(format: "%.3f", timestamp))s, size: \(width)x\(height))"
    }
}

// MARK: - FrameData + Equatable

extension FrameData: Equatable {
    public static func == (lhs: FrameData, rhs: FrameData) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - FrameData + Hashable

extension FrameData: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
