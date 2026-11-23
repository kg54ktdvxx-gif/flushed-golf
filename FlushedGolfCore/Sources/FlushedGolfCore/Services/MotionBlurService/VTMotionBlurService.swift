// MARK: - VTMotionBlurService.swift

// FlushedGolfCore
//
// Hardware-accelerated motion blur using VTFrameProcessor (iOS 26+).
// Applies cinematic slow-shutter blur for video export.

#if !targetEnvironment(simulator)

import CoreMedia
import CoreVideo
import Foundation
import OSLog
import VideoToolbox

// MARK: - VTMotionBlurService

/// Motion blur service backed by VTFrameProcessor's ML-based motion blur.
///
/// Simulates slow-shutter-speed blur using motion estimation from adjacent frames.
/// Designed for export pipeline — not for real-time processing or analysis.
@available(macOS 15.4, iOS 26.0, *)
public final class VTMotionBlurService: MotionBlurService, Sendable {

    private let session = BlurSessionManager()

    public init() {}

    public static var isSupported: Bool {
        VTMotionBlurConfiguration.isSupported
    }

    public func prepare(width: Int, height: Int) async throws {
        try await session.startSession(width: width, height: height)
    }

    public func teardown() {
        Task { await session.endSession() }
    }

    public func applyBlur(
        previous: CVPixelBuffer?,
        current: CVPixelBuffer,
        next: CVPixelBuffer?,
        strength: Int
    ) async throws -> CVPixelBuffer {
        if await !session.isActive {
            let w = CVPixelBufferGetWidth(current)
            let h = CVPixelBufferGetHeight(current)
            try await prepare(width: w, height: h)
        }
        return try await session.blur(
            previous: previous, current: current, next: next,
            strength: max(1, min(100, strength))
        )
    }

    deinit {
        Task { [session] in await session.endSession() }
    }
}

// MARK: - BlurSessionManager

@available(macOS 15.4, iOS 26.0, *)
private actor BlurSessionManager {
    private var processor: VTFrameProcessor?
    private var configuration: VTMotionBlurConfiguration?

    var isActive: Bool { processor != nil }

    func startSession(width: Int, height: Int) throws {
        endSessionInternal()

        guard let config = VTMotionBlurConfiguration(
            frameWidth: width,
            frameHeight: height,
            usePrecomputedFlow: false,
            qualityPrioritization: .quality,
            revision: .revision1
        ) else {
            throw MotionBlurError.configurationFailed(width: width, height: height)
        }

        let proc = VTFrameProcessor()
        try proc.startSession(configuration: config)
        self.processor = proc
        self.configuration = config

        FGLog.flow.info("VTMotionBlurService: Session started (\(width)x\(height))")
    }

    func endSession() {
        endSessionInternal()
    }

    func blur(
        previous: CVPixelBuffer?,
        current: CVPixelBuffer,
        next: CVPixelBuffer?,
        strength: Int
    ) async throws -> CVPixelBuffer {
        guard let processor, let configuration else {
            throw MotionBlurError.sessionNotActive
        }

        guard let sourceFrame = VTFrameProcessorFrame(
            buffer: current, presentationTimeStamp: .zero
        ) else {
            throw MotionBlurError.invalidBuffer
        }

        let prevFrame: VTFrameProcessorFrame? = previous.flatMap {
            VTFrameProcessorFrame(buffer: $0, presentationTimeStamp: CMTime(value: -1, timescale: 30))
        }
        let nextFrame: VTFrameProcessorFrame? = next.flatMap {
            VTFrameProcessorFrame(buffer: $0, presentationTimeStamp: CMTime(value: 1, timescale: 30))
        }

        // Allocate destination
        var destBuf: CVPixelBuffer?
        let attrs = configuration.destinationPixelBufferAttributes as CFDictionary
        CVPixelBufferCreate(
            nil,
            CVPixelBufferGetWidth(current),
            CVPixelBufferGetHeight(current),
            CVPixelBufferGetPixelFormatType(current),
            attrs,
            &destBuf
        )

        guard let dest = destBuf,
              let destFrame = VTFrameProcessorFrame(
                  buffer: dest, presentationTimeStamp: .zero
              ) else {
            throw MotionBlurError.bufferAllocationFailed
        }

        guard let params = VTMotionBlurParameters(
            sourceFrame: sourceFrame,
            nextFrame: nextFrame,
            previousFrame: prevFrame,
            nextOpticalFlow: nil,
            previousOpticalFlow: nil,
            motionBlurStrength: strength,
            submissionMode: .sequential,
            destinationFrame: destFrame
        ) else {
            throw MotionBlurError.parameterCreationFailed
        }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            processor.process(parameters: params) { _, error in
                if let error { cont.resume(throwing: error) }
                else { cont.resume() }
            }
        }

        return dest
    }

    private func endSessionInternal() {
        processor?.endSession()
        processor = nil
        configuration = nil
    }
}

// MARK: - Errors

public enum MotionBlurError: LocalizedError, Sendable {
    case configurationFailed(width: Int, height: Int)
    case sessionNotActive
    case invalidBuffer
    case bufferAllocationFailed
    case parameterCreationFailed

    public var errorDescription: String? {
        switch self {
        case .configurationFailed(let w, let h):
            "Failed to create VTMotionBlurConfiguration for \(w)x\(h)"
        case .sessionNotActive:
            "Motion blur session not started"
        case .invalidBuffer:
            "Failed to wrap pixel buffer (not IOSurface-backed?)"
        case .bufferAllocationFailed:
            "Failed to allocate destination buffer"
        case .parameterCreationFailed:
            "Failed to create VTMotionBlurParameters"
        }
    }
}

#endif // !targetEnvironment(simulator)
