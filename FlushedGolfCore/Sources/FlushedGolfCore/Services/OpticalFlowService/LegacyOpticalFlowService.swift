// MARK: - LegacyOpticalFlowService.swift

// FlushedGolfCore
//
// Optical flow service backed by Vision framework's VNGenerateOpticalFlowRequest.
// Universal fallback for when VTFrameProcessor is unavailable (simulator, pre-iOS 26).
// Extracted from OpticalFlowTracker.computeOpticalFlow() for protocol conformance.

import CoreVideo
import Foundation
import OSLog
import Vision

// MARK: - LegacyOpticalFlowService

/// Optical flow service using Apple Vision's `VNGenerateOpticalFlowRequest`.
///
/// This is the universal fallback when VTFrameProcessor is not available.
/// Produces the same 2-channel Float32 flow buffer format as the VT implementation.
///
/// **Performance:** ~15-25ms per frame pair (CPU/GPU, not Neural Engine accelerated).
/// **Quality:** Medium accuracy — adequate for 1-3 frame gap predictions.
public final class LegacyOpticalFlowService: OpticalFlowService, Sendable {

    /// Vision computation accuracy level
    private let accuracy: VNGenerateOpticalFlowRequest.ComputationAccuracy

    // MARK: - Initialization

    /// - Parameter accuracy: Vision flow computation accuracy (default: `.medium`)
    public init(accuracy: VNGenerateOpticalFlowRequest.ComputationAccuracy = .medium) {
        self.accuracy = accuracy
    }

    // MARK: - OpticalFlowService

    public static var isSupported: Bool { true }

    public func prepare(width: Int, height: Int) async throws {
        // No preparation needed — Vision creates requests on-demand
    }

    public func teardown() {
        // No cleanup needed
    }

    public func computeFlow(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer
    ) async throws -> CVPixelBuffer? {
        computeVisionFlow(from: reference, to: current)
    }

    public func computeBidirectionalFlow(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer
    ) async throws -> (forward: CVPixelBuffer, backward: CVPixelBuffer)? {
        guard let forward = computeVisionFlow(from: reference, to: current) else {
            return nil
        }
        guard let backward = computeVisionFlow(from: current, to: reference) else {
            return nil
        }
        return (forward: forward, backward: backward)
    }

    // MARK: - Private

    /// Compute dense optical flow using VNGenerateOpticalFlowRequest.
    ///
    /// The request computes flow from `reference` to `target`. The result is a
    /// CVPixelBuffer with 2-channel Float32 values (dx, dy) per pixel.
    private func computeVisionFlow(
        from reference: CVPixelBuffer,
        to target: CVPixelBuffer
    ) -> CVPixelBuffer? {
        let request = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: target)
        request.computationAccuracy = accuracy

        let handler = VNImageRequestHandler(cvPixelBuffer: reference, options: [:])

        do {
            try handler.perform([request])
        } catch {
            FGLog.flow.debug(
                "LegacyOpticalFlowService: Failed to compute flow: \(error.localizedDescription)"
            )
            return nil
        }

        guard let observation = request.results?.first as? VNPixelBufferObservation else {
            return nil
        }

        return observation.pixelBuffer
    }
}
