// MARK: - PipelineStageContext.swift

// FlushedGolfCore
// Shared read-only context and result types for Pass 2 pipeline stages.

import Foundation

// MARK: - PipelineStageContext

/// Shared read-only context for all Pass 2 stages.
///
/// Created once at the start of Pass 2 from the pipeline's accumulated state.
/// Individual stages receive this context plus any stage-specific service dependencies.
struct PipelineStageContext: Sendable {
    /// Frame indices sorted in temporal order.
    let sortedIndices: [Int]

    /// Video frame rate in FPS.
    let frameRate: Double

    /// Video width / height ratio (e.g. 1.78 for 16:9).
    let videoAspectRatio: Float

    /// Display orientation for coordinate transforms.
    let displayOrientation: VideoOrientation

    /// Club type being analyzed.
    let clubType: ClubType

    /// Whether the golfer is right-handed.
    let isRightHanded: Bool

    /// Adaptive detection configuration (confidence thresholds, frame skip, etc.).
    let detectionConfig: AdaptiveDetectionConfig

    /// Optional person height in meters for skeleton normalization.
    let personHeight: Float?

    /// The swing found from the club, when there is one. Phases then come from it and its impact
    /// is the head's arrival at address or the strike sound, so the velocity refinement is not
    /// run. `var` with a default so existing call sites (tests) keep compiling.
    var clubSwing: SwingFinder.Swing? = nil

    /// The view the golfer picked on the camera (from behind or face on); nil for imports, whose
    /// view is detected from the body pose
    var knownCameraView: DetectedCameraView? = nil
}

// MARK: - BiomechanicsStageResult

/// Output from the biomechanics stage needed by downstream stages.
struct BiomechanicsStageResult: Sendable {
    /// Detected camera view angle (DTL vs Face-On).
    let cameraView: DetectedCameraView

    /// Swing view type derived from camera view.
    let detectedViewType: SwingViewType

    /// Computed swing biomechanics metrics (nil if 3D lifting failed).
    let metrics: SwingMetrics?

    /// 3D pose sequence (empty if lifting failed).
    let poses3D: [FrameKeypoints3D]
}
