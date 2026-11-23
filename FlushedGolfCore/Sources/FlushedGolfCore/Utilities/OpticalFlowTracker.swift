// MARK: - OpticalFlowTracker.swift

// FlushedGolfCore
//
// Predicts club head position using dense optical flow when both YOLO and
// VisionClubTracker fail. Acts as the third fallback tier in Pass 1.
//
// Delegates flow computation to an injected OpticalFlowService:
// - VTOpticalFlowService: Hardware-accelerated ML flow (iOS 26+, device only)
// - LegacyOpticalFlowService: Vision VNGenerateOpticalFlowRequest (universal fallback)

import CoreGraphics
import CoreVideo
import Foundation
import os
import OSLog
import Vision

// MARK: - OpticalFlowTracker

/// Predicts object positions between frames using dense optical flow.
///
/// When YOLO keypoint detection and Vision object tracking both fail,
/// this tracker uses an ``OpticalFlowService`` to compute per-pixel
/// motion vectors and predict where the club head moved.
///
/// **Usage:**
/// 1. Call `updateReference(_:)` with each processed frame's pixel buffer
/// 2. When detection fails, call `predictPosition(in:lastKnownPosition:)` to
///    estimate the new position from optical flow vectors
/// 3. Predicted positions are tagged with lower confidence (0.3-0.5)
///
/// **Performance:** Only computes flow when `predictPosition` is called.
/// The reference frame is retained cheaply.
///
/// # Thread Safety
/// Mutable state is guarded by `OSAllocatedUnfairLock`. The async
/// `flowService.computeFlow(...)` call runs OUTSIDE the lock — callers
/// reading reference/prediction state during inference will not block.
/// `@unchecked Sendable` is required because `CVPixelBuffer` is non-Sendable.
@available(iOS 18, macOS 14, watchOS 11, *)
public final class OpticalFlowTracker: @unchecked Sendable {
    // MARK: - Configuration

    /// Maximum consecutive frames to predict before giving up
    public let maxConsecutivePredictions: Int

    /// Confidence assigned to flow-predicted positions (scales down with gap length)
    public let baseConfidence: Float

    // MARK: - Dependencies

    /// Optical flow computation backend (VT or Legacy)
    private let flowService: any OpticalFlowService

    // MARK: - State

    private let lock = OSAllocatedUnfairLock()
    private var referenceBuffer: CVPixelBuffer?
    private var consecutivePredictions: Int = 0

    // MARK: - Initialization

    /// - Parameters:
    ///   - flowService: Optical flow computation backend (default: `.legacy`)
    ///   - maxConsecutivePredictions: Max frames to predict without a fresh detection (default 3)
    ///   - baseConfidence: Confidence for first predicted frame (default 0.45)
    public init(
        flowService: any OpticalFlowService = LegacyOpticalFlowService(),
        maxConsecutivePredictions: Int = 3,
        baseConfidence: Float = 0.45
    ) {
        self.flowService = flowService
        self.maxConsecutivePredictions = maxConsecutivePredictions
        self.baseConfidence = baseConfidence
    }

    // MARK: - Public Methods

    /// Store the current frame as the reference for future flow computation
    /// AND reset the prediction counter (use when a real detection was made).
    ///
    /// - Note: Holds a strong reference to the pixel buffer until the next call.
    ///   This is intentional — the flow service needs the previous frame's buffer.
    ///   The pipeline processes frames sequentially, so at most one previous buffer
    ///   is retained at a time.
    public func updateReference(_ pixelBuffer: CVPixelBuffer) {
        lock.lock()
        referenceBuffer = pixelBuffer
        consecutivePredictions = 0
        lock.unlock()
    }

    /// Update reference frame WITHOUT resetting prediction counter.
    ///
    /// Use when no detection was made but we still want the flow tracker
    /// to have the latest frame for accurate motion vectors. Without this,
    /// the reference goes stale during long gaps, causing larger displacements
    /// that exceed the flow model's search radius.
    public func updateReferenceOnly(_ pixelBuffer: CVPixelBuffer) {
        lock.lock()
        referenceBuffer = pixelBuffer
        lock.unlock()
    }

    /// Predict a new position for the object using optical flow.
    ///
    /// Computes dense optical flow between the stored reference frame and the
    /// current frame via the injected ``OpticalFlowService``, then samples the
    /// flow vector at `lastKnownPosition`.
    ///
    /// - Parameters:
    ///   - currentBuffer: The current frame's pixel buffer
    ///   - lastKnownPosition: Last detected position in normalized coordinates (0-1, top-left origin)
    /// - Returns: Predicted position and confidence, or nil if flow computation fails
    ///   or max consecutive predictions exceeded
    public func predictPosition(
        in currentBuffer: CVPixelBuffer,
        lastKnownPosition: CGPoint
    ) async -> (position: CGPoint, confidence: Float)? {
        let (refBuffer, predCount): (CVPixelBuffer?, Int) = lock.withLock {
            guard consecutivePredictions < maxConsecutivePredictions else {
                return (nil, 0)
            }
            return (referenceBuffer, consecutivePredictions)
        }

        guard let refBuffer else { return nil }

        // Compute optical flow via injected service
        let flowBuffer: CVPixelBuffer?
        do {
            flowBuffer = try await flowService.computeFlow(from: refBuffer, to: currentBuffer)
        } catch {
            FGLog.flow.debug("OpticalFlowTracker: Flow computation failed: \(error.localizedDescription)")
            return nil
        }

        guard let flowBuffer else { return nil }

        // Sample flow vector at the last known position
        guard let flowVector = Self.sampleFlow(flowBuffer, at: lastKnownPosition) else {
            return nil
        }

        // Apply flow to predict new position
        let predicted = CGPoint(
            x: lastKnownPosition.x + CGFloat(flowVector.dx),
            y: lastKnownPosition.y + CGFloat(flowVector.dy)
        )

        // Clamp to frame bounds
        let clamped = CGPoint(
            x: max(0, min(1, predicted.x)),
            y: max(0, min(1, predicted.y))
        )

        // Confidence decreases with each consecutive prediction
        let confidence = baseConfidence * Float(1.0 - Double(predCount) * 0.15)

        // Update state: use current frame as new reference for next prediction
        lock.withLock {
            referenceBuffer = currentBuffer
            consecutivePredictions = predCount + 1
        }

        return (position: clamped, confidence: max(0.1, confidence))
    }

    /// Reset tracker state for a new video
    public func reset() {
        lock.withLock {
            referenceBuffer = nil
            consecutivePredictions = 0
        }
    }

    // MARK: - Flow Sampling (Static)

    /// Sample the flow vector at a normalized position.
    ///
    /// The flow buffer contains 2-channel float32 data (dx, dy) in pixels.
    /// We convert the normalized position to pixel coordinates, sample, then
    /// convert the flow back to normalized coordinates.
    ///
    /// Static so it can be reused outside the tracker
    /// and other consumers of optical flow data.
    public static func sampleFlow(
        _ flowBuffer: CVPixelBuffer,
        at normalizedPosition: CGPoint
    ) -> (dx: Float, dy: Float)? {
        CVPixelBufferLockBaseAddress(flowBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(flowBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(flowBuffer)
        let height = CVPixelBufferGetHeight(flowBuffer)

        guard width > 0, height > 0 else { return nil }

        // Convert normalized position to pixel coordinates in flow buffer
        let px = Int(normalizedPosition.x * CGFloat(width - 1))
        let py = Int(normalizedPosition.y * CGFloat(height - 1))

        guard px >= 0, px < width, py >= 0, py < height else { return nil }

        guard let baseAddress = CVPixelBufferGetBaseAddress(flowBuffer) else { return nil }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(flowBuffer)
        let floatPtr = (baseAddress + py * bytesPerRow).assumingMemoryBound(to: Float.self)

        // Flow buffer has 2 floats per pixel: (dx, dy) in pixel units
        let dxPixels = floatPtr[px * 2]
        let dyPixels = floatPtr[px * 2 + 1]

        // Convert pixel flow to normalized flow
        let dxNorm = dxPixels / Float(width)
        let dyNorm = dyPixels / Float(height)

        return (dx: dxNorm, dy: dyNorm)
    }
}
