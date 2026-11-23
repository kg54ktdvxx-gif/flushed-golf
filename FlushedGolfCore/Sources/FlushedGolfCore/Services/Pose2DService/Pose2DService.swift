// MARK: - Pose2DService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Core 2D pose estimation service protocol
// V2: Add golf club keypoint detection
// V3: Add confidence calibration per model type

import Foundation
import ImageIO

// MARK: - Pose2DService

/// Service protocol for 2D pose estimation from video frames.
///
/// Pose2DService is responsible for:
/// 1. Running pose estimation models on extracted frames
/// 2. Detecting body keypoints with confidence scores
/// 3. Optional golf club keypoint detection
/// 4. Filtering and smoothing detections
///
/// # Supported Models
/// - Apple Vision Framework (VNDetectHumanBodyPoseRequest)
/// - MoveNet via CoreML
/// - YOLOv8-Pose via CoreML
/// - MediaPipe BlazePose (via custom CoreML conversion)
///
/// # Performance Requirements
/// - Target: <15ms per frame on A15+ chips
/// - Minimum: <30ms per frame for 30fps real-time
///
/// # Coordinate System
/// Output keypoints are in normalized coordinates (0-1):
/// - Origin (0, 0) at top-left of image
/// - (1, 1) at bottom-right
public protocol Pose2DService: Sendable {
    /// The pose estimation model being used
    var modelType: PoseModelType { get }

    /// Pre-warm the model by loading it into memory/Neural Engine.
    /// This should be called before analysis starts to avoid latency spikes or concurrent loading issues.
    func prewarm() async throws

    /// Perform pose estimation on a batch of frames.
    ///
    /// **Phase 3**: Keypoint coordinates are transformed to display orientation before return.
    ///
    /// - Parameters:
    ///   - frames: Array of FrameData to process
    ///   - options: Processing options
    ///   - imageOrientation: EXIF orientation metadata from the video file
    ///   - displayOrientation: Display orientation for coordinate transformation (.portrait, .landscapeLeft, etc.)
    /// - Returns: Array of FrameKeypoints in display space (already transformed)
    /// - Throws: Pose2DServiceError on failure
    func inferKeypoints(
        frames: [FrameData],
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) async throws -> [FrameKeypoints]

    /// Perform pose estimation on a single frame.
    ///
    /// **Phase 3**: Keypoint coordinates are transformed to display orientation before return.
    ///
    /// - Parameters:
    ///   - frame: Single FrameData to process
    ///   - options: Processing options
    ///   - imageOrientation: EXIF orientation metadata from the video file
    ///   - displayOrientation: Display orientation for coordinate transformation (.portrait, .landscapeLeft, etc.)
    /// - Returns: FrameKeypoints for the frame in display space (already transformed)
    func inferKeypoints(
        frame: FrameData,
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) async throws -> FrameKeypoints

    /// Apply temporal smoothing to a sequence of keypoint detections.
    ///
    /// Uses a configurable smoothing filter to reduce frame-to-frame jitter
    /// while preserving rapid motion (important for golf downswing).
    ///
    /// - Parameters:
    ///   - keypoints: Sequence of keypoint detections
    ///   - options: Smoothing options
    /// - Returns: Smoothed keypoint sequence
    func applyTemporalSmoothing(
        keypoints: [FrameKeypoints],
        options: SmoothingOptions
    ) -> [FrameKeypoints]
}

// MARK: - PoseModelType

/// Supported pose estimation models
public enum PoseModelType: String, Codable, Sendable {
    /// Apple Vision Framework built-in pose detection
    case appleVision = "apple_vision"

    /// Google MoveNet (Thunder or Lightning) via CoreML
    case moveNet = "movenet"

    /// YOLO-Pose via CoreML
    case yolov8Pose = "yolov8_pose"

    /// MediaPipe BlazePose via CoreML conversion
    case blazePose = "blazepose"

    /// Custom golf-specific pose model
    case golfPose = "golf_pose"

    /// Display name
    public var displayName: String {
        switch self {
        case .appleVision: "Apple Vision"
        case .moveNet: "MoveNet"
        case .yolov8Pose: "YOLOv8-Pose"
        case .blazePose: "BlazePose"
        case .golfPose: "GolfPose"
        }
    }

    /// Number of keypoints detected by model
    public var keypointCount: Int {
        switch self {
        case .appleVision: 17 // COCO format
        case .moveNet: 17
        case .yolov8Pose: 17
        case .blazePose: 33 // Full body
        case .golfPose: 17
        }
    }

    /// Whether model includes golf club detection
    public var hasClubDetection: Bool {
        switch self {
        case .golfPose: true
        default: false
        }
    }
}

// MARK: - PoseEstimationOptions

/// Options for pose estimation processing
public struct PoseEstimationOptions: Sendable {
    /// Minimum confidence threshold for keypoint detection (0-1)
    /// Keypoints below this threshold are marked as invalid
    public let confidenceThreshold: Float

    /// Whether to detect golf club keypoints
    /// Requires separate club detection model
    public let detectClub: Bool

    /// Maximum number of persons to detect
    /// For golf analysis, typically 1
    public let maxPersons: Int

    /// Whether to apply spatial smoothing within frame
    /// Helps with noisy detections but may reduce accuracy
    public let applySpatialSmoothing: Bool

    /// Input image size for model (if model requires specific size)
    public let inputSize: (width: Int, height: Int)?

    public init(
        confidenceThreshold: Float = 0.3,
        detectClub: Bool = false,
        maxPersons: Int = 1,
        applySpatialSmoothing: Bool = false,
        inputSize: (width: Int, height: Int)? = nil
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.detectClub = detectClub
        self.maxPersons = maxPersons
        self.applySpatialSmoothing = applySpatialSmoothing
        self.inputSize = inputSize
    }

    /// Default options for golf swing analysis
    public static let `default` = Self()

    /// Options with club detection enabled
    public static let withClub = Self(detectClub: true)

    /// High confidence options for competition/pro analysis
    public static let highConfidence = Self(
        confidenceThreshold: 0.5,
        applySpatialSmoothing: false
    )
}

// MARK: - SmoothingOptions

/// Options for temporal keypoint smoothing
public struct SmoothingOptions: Sendable {
    /// Type of smoothing filter
    public let filterType: SmoothingFilterType

    /// Window size for moving average/median filters
    public let windowSize: Int

    /// Cutoff frequency for low-pass filter (Hz)
    /// Lower values = more smoothing
    public let cutoffFrequency: Double

    /// Whether to preserve rapid motions (important for downswing)
    /// When true, uses adaptive smoothing based on velocity
    public let preserveRapidMotion: Bool

    /// Velocity threshold above which smoothing is reduced (normalized units/second)
    public let rapidMotionThreshold: Float

    public init(
        filterType: SmoothingFilterType = .oneEuro,
        windowSize: Int = 5,
        cutoffFrequency: Double = 10.0,
        preserveRapidMotion: Bool = true,
        rapidMotionThreshold: Float = 0.5
    ) {
        self.filterType = filterType
        self.windowSize = windowSize
        self.cutoffFrequency = cutoffFrequency
        self.preserveRapidMotion = preserveRapidMotion
        self.rapidMotionThreshold = rapidMotionThreshold
    }

    /// Default smoothing for golf analysis
    /// Uses One Euro filter with rapid motion preservation
    public static let `default` = Self()

    /// Aggressive smoothing (more stable but may lose detail)
    public static let aggressive = Self(
        filterType: .savitzkyGolay,
        windowSize: 9,
        cutoffFrequency: 5.0
    )

    /// Minimal smoothing (preserves detail but more jitter)
    public static let minimal = Self(
        filterType: .movingAverage,
        windowSize: 3,
        cutoffFrequency: 20.0
    )
}

// MARK: - SmoothingFilterType

/// Types of temporal smoothing filters
public enum SmoothingFilterType: String, Codable, Sendable {
    /// Simple moving average
    case movingAverage = "moving_average"

    /// Moving median (more robust to outliers)
    case movingMedian = "moving_median"

    /// Savitzky-Golay filter (polynomial smoothing)
    /// Good balance of smoothing and edge preservation
    case savitzkyGolay = "savitzky_golay"

    /// One Euro filter (adaptive low-pass)
    /// Excellent for real-time with varying motion speeds
    case oneEuro = "one_euro"

    /// Butterworth low-pass filter
    case butterworth

    /// Kalman filter (prediction-based)
    case kalman

    public var displayName: String {
        switch self {
        case .movingAverage: "Moving Average"
        case .movingMedian: "Moving Median"
        case .savitzkyGolay: "Savitzky-Golay"
        case .oneEuro: "One Euro"
        case .butterworth: "Butterworth"
        case .kalman: "Kalman"
        }
    }
}

// MARK: - Pose2DServiceError

/// Errors that can occur during pose estimation
public enum Pose2DServiceError: Error, LocalizedError, Sendable {
    /// Model file not found
    case modelNotFound(String)

    /// Failed to load model
    case modelLoadFailed(String)

    /// Frame processing failed
    case processingFailed(Int, String)

    /// No person detected in frame
    case noPersonDetected(Int)

    /// Multiple persons detected when single expected
    case multiplePersonsDetected(Int, Int)

    /// Insufficient keypoints detected
    case insufficientKeypoints(Int, Int, Int)

    /// Invalid input frame format
    case invalidFrameFormat(String)

    /// Model inference timeout
    case inferenceTimeout

    /// Memory error during processing
    case memoryError

    public var errorDescription: String? {
        switch self {
        case let .modelNotFound(name):
            "Pose model not found: \(name)"

        case let .modelLoadFailed(reason):
            "Failed to load pose model: \(reason)"

        case let .processingFailed(frame, reason):
            "Processing failed at frame \(frame): \(reason)"

        case let .noPersonDetected(frame):
            "No person detected in frame \(frame)"

        case let .multiplePersonsDetected(frame, count):
            "Multiple persons (\(count)) detected in frame \(frame), expected 1"

        case let .insufficientKeypoints(frame, detected, required):
            "Insufficient keypoints in frame \(frame): \(detected)/\(required)"

        case let .invalidFrameFormat(format):
            "Invalid frame format: \(format)"

        case .inferenceTimeout:
            "Model inference timed out"

        case .memoryError:
            "Memory error during pose estimation"
        }
    }
}

// MARK: - Default Implementation Extension

extension Pose2DService {
    /// Process frames with default options
    ///
    /// **Phase 3**: Requires displayOrientation to be explicitly provided for proper coordinate transformation.
    public func inferKeypoints(
        frames: [FrameData],
        imageOrientation: CGImagePropertyOrientation? = nil,
        displayOrientation: VideoOrientation
    ) async throws -> [FrameKeypoints] {
        try await inferKeypoints(
            frames: frames,
            options: .default,
            imageOrientation: imageOrientation,
            displayOrientation: displayOrientation
        )
    }

    /// Process single frame with default options
    ///
    /// **Phase 3**: Requires displayOrientation to be explicitly provided for proper coordinate transformation.
    public func inferKeypoints(
        frame: FrameData,
        imageOrientation: CGImagePropertyOrientation? = nil,
        displayOrientation: VideoOrientation
    ) async throws -> FrameKeypoints {
        try await inferKeypoints(
            frame: frame,
            options: .default,
            imageOrientation: imageOrientation,
            displayOrientation: displayOrientation
        )
    }

    /// Apply smoothing with default options
    public func applyTemporalSmoothing(keypoints: [FrameKeypoints]) -> [FrameKeypoints] {
        applyTemporalSmoothing(keypoints: keypoints, options: .default)
    }
}
