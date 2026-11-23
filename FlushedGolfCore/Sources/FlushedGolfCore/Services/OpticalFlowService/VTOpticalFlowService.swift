// MARK: - VTOpticalFlowService.swift

// FlushedGolfCore
//
// Hardware-accelerated optical flow using VTFrameProcessor (iOS 26+).
// Computes dense bidirectional flow fields between consecutive frames
// for image-evidence-based club head tracking through detection gaps.
//
// Not available on simulator — VTFrameProcessor effects require Apple Silicon.

import Foundation

#if !targetEnvironment(simulator)

import CoreMedia
import CoreVideo
import OSLog
import VideoToolbox

// MARK: - VTOpticalFlowService

/// Optical flow service backed by VTFrameProcessor's ML-based optical flow.
///
/// Hardware-accelerated on Apple Silicon Neural Engine. Produces higher quality
/// flow fields than Vision's VNGenerateOpticalFlowRequest, especially for
/// fast-moving objects like golf club heads during downswing.
///
/// **Session lifecycle:**
/// 1. Call ``prepare(width:height:)`` once before processing
/// 2. Call ``computeFlow`` or ``computeBidirectionalFlow`` per frame pair
/// 3. Call ``teardown()`` when done
///
/// **Threading:** Uses an internal actor for session state. All public methods are async.
///
/// **Memory:** Each flow buffer is ~(width x height x 8) bytes (2 x Float32 per pixel).
/// At 1080p: ~16MB per flow buffer, ~32MB per bidirectional pair.
@available(macOS 15.4, iOS 26.0, *)
public final class VTOpticalFlowService: OpticalFlowService, Sendable {

    // MARK: - Session State (Actor-Isolated)

    private let session = SessionManager()

    // MARK: - Initialization

    public init() {}

    // MARK: - OpticalFlowService

    public static var isSupported: Bool {
        VTOpticalFlowConfiguration.isSupported
    }

    public func prepare(width: Int, height: Int) async throws {
        try await session.startSession(width: width, height: height)
    }

    public func teardown() {
        Task { await session.endSession() }
    }

    public func computeFlow(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer
    ) async throws -> CVPixelBuffer? {
        try await ensureActive(reference: reference)
        return try await session.computeForwardFlow(from: reference, to: current)
    }

    public func computeBidirectionalFlow(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer
    ) async throws -> (forward: CVPixelBuffer, backward: CVPixelBuffer)? {
        try await ensureActive(reference: reference)
        // Single process() call produces both forward and backward flow.
        // VTOpticalFlowParameters always computes bidirectional flow — we just
        // read both output buffers instead of discarding the backward one.
        return try await session.computeBidirectionalFlowInternal(from: reference, to: current)
    }

    deinit {
        Task { [session] in await session.endSession() }
    }

    // MARK: - Private

    private func ensureActive(reference: CVPixelBuffer) async throws {
        if await !session.isActive {
            let width = CVPixelBufferGetWidth(reference)
            let height = CVPixelBufferGetHeight(reference)
            try await prepare(width: width, height: height)
        }
    }
}

// MARK: - SessionManager (Actor)

/// Actor-isolated manager for VTFrameProcessor session state.
///
/// VTFrameProcessor is not Sendable, so all access is serialized through this actor.
/// The session is started once per pipeline run and reused across all frame pairs.
@available(macOS 15.4, iOS 26.0, *)
private actor SessionManager {
    private var processor: VTFrameProcessor?
    private var configuration: VTOpticalFlowConfiguration?
    private var destinationPool: CVPixelBufferPool?

    var isActive: Bool { processor != nil }

    func startSession(width: Int, height: Int) throws {
        // End any existing session
        endSessionInternal()

        guard let config = VTOpticalFlowConfiguration(
            frameWidth: width,
            frameHeight: height,
            qualityPrioritization: .quality,
            revision: .revision1
        ) else {
            FGLog.flow.error("VTOpticalFlowService: Failed to create configuration (\(width)x\(height))")
            throw OpticalFlowServiceError.configurationFailed(width: width, height: height)
        }

        let proc = VTFrameProcessor()
        try proc.startSession(configuration: config)

        // Create destination buffer pool for flow output
        let destPool = createDestinationPool(from: config)

        self.processor = proc
        self.configuration = config
        self.destinationPool = destPool

        FGLog.flow.info("VTOpticalFlowService: Session started (\(width)x\(height), quality prioritization)")
    }

    func endSession() {
        endSessionInternal()
    }

    /// Compute forward-only flow (reference -> current).
    /// Uses `.sequential` submission mode for chronologically ordered frames.
    func computeForwardFlow(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer
    ) async throws -> CVPixelBuffer? {
        let result = try await processFlow(
            from: reference,
            to: current,
            submissionMode: .sequential
        )
        return result?.forward
    }

    /// Compute bidirectional flow in a single process() call.
    /// VTOpticalFlowParameters always produces both forward and backward flow.
    func computeBidirectionalFlowInternal(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer
    ) async throws -> (forward: CVPixelBuffer, backward: CVPixelBuffer)? {
        return try await processFlow(
            from: reference,
            to: current,
            submissionMode: .sequential
        )
    }

    // MARK: - Private

    private func endSessionInternal() {
        processor?.endSession()
        processor = nil
        configuration = nil
        destinationPool = nil
    }

    /// Core processing method: creates parameters, processes, and returns both flow buffers.
    ///
    /// Uses `withCheckedThrowingContinuation` to properly suspend the Task without
    /// blocking the cooperative thread pool (unlike DispatchSemaphore which would deadlock).
    private func processFlow(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer,
        submissionMode: VTOpticalFlowParameters.SubmissionMode
    ) async throws -> (forward: CVPixelBuffer, backward: CVPixelBuffer)? {
        guard let processor, let configuration else {
            FGLog.flow.debug("VTOpticalFlowService: No active session")
            return nil
        }

        // Create VTFrameProcessorFrame wrappers (require IOSurface-backed buffers)
        guard let sourceFrame = VTFrameProcessorFrame(
            buffer: reference,
            presentationTimeStamp: .zero
        ) else {
            FGLog.flow.debug("VTOpticalFlowService: Failed to wrap reference buffer (not IOSurface-backed?)")
            return nil
        }

        guard let nextFrame = VTFrameProcessorFrame(
            buffer: current,
            presentationTimeStamp: CMTime(value: 1, timescale: 30)
        ) else {
            FGLog.flow.debug("VTOpticalFlowService: Failed to wrap current buffer (not IOSurface-backed?)")
            return nil
        }

        // Allocate destination flow buffers
        guard let (forwardBuf, backwardBuf) = allocateFlowBuffers(config: configuration) else {
            FGLog.flow.debug("VTOpticalFlowService: Failed to allocate destination flow buffers")
            return nil
        }

        guard let destFlow = VTFrameProcessorOpticalFlow(
            forwardFlow: forwardBuf,
            backwardFlow: backwardBuf
        ) else {
            FGLog.flow.debug("VTOpticalFlowService: Failed to create VTFrameProcessorOpticalFlow")
            return nil
        }

        guard let params = VTOpticalFlowParameters(
            sourceFrame: sourceFrame,
            nextFrame: nextFrame,
            submissionMode: submissionMode,
            destinationOpticalFlow: destFlow
        ) else {
            FGLog.flow.debug("VTOpticalFlowService: Failed to create parameters")
            return nil
        }

        // Process asynchronously using withCheckedThrowingContinuation.
        // This properly suspends the Task (yielding the thread) instead of blocking
        // the cooperative thread pool, which would risk deadlock.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            processor.process(parameters: params) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }

        // Read both forward and backward flow from the single process() call
        let fwd = params.destinationOpticalFlow.forwardFlow
        let bwd = params.destinationOpticalFlow.backwardFlow
        return (forward: fwd, backward: bwd)
    }

    private func allocateFlowBuffers(
        config: VTOpticalFlowConfiguration
    ) -> (forward: CVPixelBuffer, backward: CVPixelBuffer)? {
        let attrs = config.destinationPixelBufferAttributes

        var forwardBuf: CVPixelBuffer?
        var backwardBuf: CVPixelBuffer?

        // Use pool if available, otherwise create directly
        if let pool = destinationPool {
            let fwdStatus = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &forwardBuf)
            let bwdStatus = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &backwardBuf)
            if fwdStatus == kCVReturnSuccess, bwdStatus == kCVReturnSuccess,
               let fwd = forwardBuf, let bwd = backwardBuf {
                return (fwd, bwd)
            }
        }

        // Fallback: create from attributes
        let width = config.frameWidth
        let height = config.frameHeight

        let cfAttrs = attrs as CFDictionary
        let fwdStatus = CVPixelBufferCreate(
            nil, width, height,
            kCVPixelFormatType_TwoComponent32Float,
            cfAttrs, &forwardBuf
        )
        let bwdStatus = CVPixelBufferCreate(
            nil, width, height,
            kCVPixelFormatType_TwoComponent32Float,
            cfAttrs, &backwardBuf
        )

        guard fwdStatus == kCVReturnSuccess, bwdStatus == kCVReturnSuccess,
              let fwd = forwardBuf, let bwd = backwardBuf else {
            return nil
        }

        return (fwd, bwd)
    }

    private func createDestinationPool(
        from config: VTOpticalFlowConfiguration
    ) -> CVPixelBufferPool? {
        let attrs = config.destinationPixelBufferAttributes as CFDictionary
        let poolAttrs: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: 4
        ]

        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(
            nil,
            poolAttrs as CFDictionary,
            attrs,
            &pool
        )

        if status != kCVReturnSuccess {
            FGLog.flow.debug("VTOpticalFlowService: Failed to create buffer pool (status \(status))")
            return nil
        }

        return pool
    }
}

#endif // !targetEnvironment(simulator)

// MARK: - Errors

/// Errors from VTFrameProcessor-backed optical flow processing.
public enum OpticalFlowServiceError: LocalizedError, Sendable {
    case configurationFailed(width: Int, height: Int)
    case processingTimeout
    case sessionNotActive

    public var errorDescription: String? {
        switch self {
        case .configurationFailed(let w, let h):
            "Failed to create VTOpticalFlowConfiguration for \(w)x\(h)"
        case .processingTimeout:
            "VTFrameProcessor optical flow processing timed out"
        case .sessionNotActive:
            "Optical flow session not started — call prepare() first"
        }
    }
}
