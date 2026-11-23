// MARK: - VideoIngestionService.swift

// FlushedGolfCore

import AVFoundation
import Foundation
import OSLog

/// Service responsible for ingesting, validating, and normalizing video inputs.
/// Acts as the gatekeeper before analysis, ensuring all videos meet the pipeline's expectations.
public final class VideoIngestionService: Sendable {
    private let logger = Logger(subsystem: "com.flushedgolf.core", category: "VideoIngestion")

    public init() {}

    /// Ingests a video from a URL, inspecting its properties and normalizing if necessary.
    /// - Parameter url: The file URL of the video to ingest.
    /// - Returns: An `IngestedSwingAsset` containing the validated URL and metadata.
    /// - Throws: `IngestionError` if the video is invalid or cannot be processed.
    public func ingestVideo(at url: URL) async throws -> IngestedSwingAsset {
        let asset = AVURLAsset(url: url)

        // 1. Validate simple properties
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
            throw IngestionError.noVideoTrack
        }

        let duration = try await asset.load(.duration).seconds
        let nominalFrameRate = try await track.load(.nominalFrameRate)
        let naturalSize = try await track.load(.naturalSize)
        let preferredTransform = try await track.load(.preferredTransform)

        // 2. Detect Orientation (The Truth)
        // Debug: Log the raw transform matrix values for diagnostics
        logger.notice("""
        🎬 VideoIngestion: Transform Matrix Debug
           naturalSize: \(naturalSize.width)x\(naturalSize.height)
           transform: [a=\(preferredTransform.a), b=\(preferredTransform.b), c=\(preferredTransform
            .c), d=\(preferredTransform.d)]
           translation: [tx=\(preferredTransform.tx), ty=\(preferredTransform.ty)]
        """)

        let orientation = VideoOrientation.detect(from: preferredTransform)

        logger
            .notice(
                "🎬 VideoIngestion: Detected orientation = \(String(describing: orientation)), fps=\(nominalFrameRate), duration=\(duration)s"
            )

        // 3. Construct Metadata
        let metadata = SwingVideoMetadata(
            orientation: orientation,
            physicalResolution: naturalSize,
            frameRate: Double(nominalFrameRate),
            duration: duration,
            wasNormalized: false // For now, we are pass-through (step 1 of plan)
        )

        // 4. Future: Normalization Logic (Transcoding) would go here
        // If we implement transcoding, we would generate a new URL and set wasNormalized = true

        return IngestedSwingAsset(videoURL: url, metadata: metadata)
    }

    public enum IngestionError: Error {
        case noVideoTrack
        case invalidFormat
        case fileReadError
    }
}
