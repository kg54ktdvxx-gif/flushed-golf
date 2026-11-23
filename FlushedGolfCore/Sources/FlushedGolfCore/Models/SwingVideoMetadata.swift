// MARK: - SwingVideoMetadata.swift

// FlushedGolfCore
//
// Defines the "Truth" about a video file after ingestion.

import CoreGraphics
import Foundation

// MARK: - SwingVideoMetadata

/// Metadata describing a video file that has been ingested and validated.
/// This serves as the single source of truth for downstream components.
public struct SwingVideoMetadata: Codable, Sendable, Equatable {
    /// The detected orientation of the video content.
    public let orientation: VideoOrientation

    /// The physical resolution of the video file (e.g., 1920x1080).
    public let physicalResolution: CGSize

    /// The nominal frame rate of the video.
    public let frameRate: Double

    /// The duration of the video in seconds.
    public let duration: TimeInterval

    /// Whether the video required normalization (e.g., transcoding) during ingestion.
    public let wasNormalized: Bool

    /// The resolution after applying the video's orientation transform.
    ///
    /// `physicalResolution` stores `AVAssetTrack.naturalSize` — the raw encoded
    /// dimensions BEFORE the `preferredTransform` is applied. For portrait-captured
    /// video with a 90° rotation transform, width and height must be swapped to get
    /// the actual display dimensions.
    ///
    /// Use this instead of `physicalResolution` when computing aspect ratio or any
    /// metric that should match the coordinate space of Vision framework keypoints.
    public var displayResolution: CGSize {
        switch orientation {
        case .landscapeRight, .landscapeLeft:
            // 90° rotation swaps width and height
            CGSize(width: physicalResolution.height, height: physicalResolution.width)
        case .portrait, .portraitUpsideDown:
            // No dimension change (identity or 180°)
            physicalResolution
        }
    }

    public init(
        orientation: VideoOrientation,
        physicalResolution: CGSize,
        frameRate: Double,
        duration: TimeInterval,
        wasNormalized: Bool
    ) {
        self.orientation = orientation
        self.physicalResolution = physicalResolution
        self.frameRate = frameRate
        self.duration = duration
        self.wasNormalized = wasNormalized
    }
}

// MARK: - IngestedSwingAsset

/// The result of the ingestion process.
/// Contains the URL to the video (potentially normalized) and its verified metadata.
public struct IngestedSwingAsset: Sendable {
    /// The URL of the video to be used for analysis.
    /// This might be different from the input URL if normalization occurred.
    public let videoURL: URL

    /// The verified metadata for this video.
    public let metadata: SwingVideoMetadata

    public init(videoURL: URL, metadata: SwingVideoMetadata) {
        self.videoURL = videoURL
        self.metadata = metadata
    }
}
