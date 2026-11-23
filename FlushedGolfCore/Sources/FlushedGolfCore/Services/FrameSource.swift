// MARK: - FrameSource.swift

// FlushedGolfCore
// Architecture: V2 - Decoupled frame extraction

import CoreMedia
import Foundation

/// A protocol defining a source that provides a stream of video frames.
///
/// This abstraction allows the analysis pipeline to be agnostic of the video source,
/// whether it's live camera output or a library video file.
public protocol FrameSource: Sendable {
    /// Provides an asynchronous stream of video frames for analysis.
    ///
    /// - Returns: An AsyncSequence of VideoFrame objects.
    func frames() async throws -> any AsyncSequence<VideoFrame, any Error>

    /// Provides a stream of frames within a specific time range.
    func frames(in range: CMTimeRange) async throws -> any AsyncSequence<VideoFrame, any Error>
}
