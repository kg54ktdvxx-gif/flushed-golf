// MARK: - OpticalFlowService.swift

// FlushedGolfCore
//
// Protocol for computing dense optical flow between video frames.
// Used for club head tracking through detection gaps — provides
// pixel-level motion vectors as image evidence instead of mathematical interpolation.

import CoreVideo
import Foundation

// MARK: - OpticalFlowService

/// Computes dense optical flow between consecutive video frames.
///
/// Optical flow provides per-pixel motion vectors showing where each pixel moved
/// between two frames. For club head tracking, this enables image-evidence-based
/// position prediction through YOLO detection gaps, replacing mathematical
/// interpolation (Hermite splines, Kalman prediction) with actual pixel motion data.
///
/// Two implementations:
/// - ``VTOpticalFlowService``: Hardware-accelerated ML flow via VTFrameProcessor (iOS 26+, device only)
/// - ``LegacyOpticalFlowService``: Vision framework flow via VNGenerateOpticalFlowRequest (fallback)
///
/// Flow buffers contain 2-channel Float32 data: (dx, dy) in pixel units per pixel.
///
/// # Thread Safety
/// All implementations must be `Sendable`. Session lifecycle is managed internally.
public protocol OpticalFlowService: Sendable {
    /// Compute forward optical flow from a reference frame to a current frame.
    ///
    /// The returned CVPixelBuffer contains 2-channel Float32 data where each pixel
    /// has (dx, dy) values in pixel units, indicating where that pixel in the
    /// reference frame moved to in the current frame.
    ///
    /// - Parameters:
    ///   - reference: The earlier frame's pixel buffer
    ///   - current: The later frame's pixel buffer
    /// - Returns: Flow buffer, or nil if computation fails or is unavailable
    func computeFlow(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer
    ) async throws -> CVPixelBuffer?

    /// Compute bidirectional optical flow between two frames.
    ///
    /// Forward flow: where each pixel in `reference` moved to in `current`.
    /// Backward flow: where each pixel in `current` came from in `reference`.
    ///
    /// Bidirectional flow enables endpoint-blended gap filling: forward-propagate
    /// from the last known detection, backward-propagate from the next detection,
    /// and blend the two estimates for higher accuracy.
    ///
    /// - Parameters:
    ///   - reference: The earlier frame's pixel buffer
    ///   - current: The later frame's pixel buffer
    /// - Returns: Tuple of (forward, backward) flow buffers, or nil if computation fails
    func computeBidirectionalFlow(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer
    ) async throws -> (forward: CVPixelBuffer, backward: CVPixelBuffer)?

    /// Prepare the service for processing frames of the given dimensions.
    ///
    /// Call once before processing a sequence of frames. Loads ML models and
    /// configures internal session state. This may take 100-200ms on first call.
    ///
    /// - Parameters:
    ///   - width: Frame width in pixels
    ///   - height: Frame height in pixels
    func prepare(width: Int, height: Int) async throws

    /// Release internal resources and end any active session.
    ///
    /// Call when done processing a video. Safe to call multiple times.
    func teardown()

    /// Whether this optical flow implementation is available on the current device.
    ///
    /// Check this before attempting to use the service. VT-backed implementation
    /// requires Apple Silicon and is unavailable on simulator.
    static var isSupported: Bool { get }
}

// MARK: - Factory Extensions

#if !targetEnvironment(simulator)
@available(macOS 15.4, iOS 26.0, *)
public extension OpticalFlowService where Self == VTOpticalFlowService {
    /// VTFrameProcessor-backed optical flow (hardware-accelerated, iOS 26+ device only)
    static var vt: VTOpticalFlowService { .init() }
}
#endif

public extension OpticalFlowService where Self == LegacyOpticalFlowService {
    /// Vision framework-backed optical flow (VNGenerateOpticalFlowRequest, universal fallback)
    static var legacy: LegacyOpticalFlowService { .init() }
}
