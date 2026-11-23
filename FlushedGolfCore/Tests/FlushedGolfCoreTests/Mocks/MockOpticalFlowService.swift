import CoreVideo
@testable import FlushedGolfCore
import Foundation

// MARK: - MockOpticalFlowService

/// Mock optical flow service for testing without VTFrameProcessor or Vision.
///
/// Configurable to return synthetic flow (constant displacement), nil (failure),
/// or throw errors. Useful for testing OpticalFlowTracker.
public final class MockOpticalFlowService: OpticalFlowService, Sendable {
    private let displacement: (dx: Float, dy: Float)?
    private let shouldFail: Bool
    private let error: Error?

    /// Create a mock that returns synthetic flow with constant displacement.
    ///
    /// - Parameter displacement: (dx, dy) in normalized coordinates to apply everywhere.
    ///   If nil, `computeFlow` returns nil (simulates flow computation failure).
    public init(
        displacement: (dx: Float, dy: Float)? = (dx: 0.01, dy: -0.005),
        shouldFail: Bool = false,
        error: Error? = nil
    ) {
        self.displacement = displacement
        self.shouldFail = shouldFail
        self.error = error
    }

    public static var isSupported: Bool { true }

    public func prepare(width: Int, height: Int) async throws {
        if shouldFail {
            throw error ?? OpticalFlowServiceError.configurationFailed(width: width, height: height)
        }
    }

    public func teardown() {}

    public func computeFlow(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer
    ) async throws -> CVPixelBuffer? {
        if shouldFail {
            throw error ?? OpticalFlowServiceError.processingTimeout
        }
        guard let displacement else { return nil }

        let width = CVPixelBufferGetWidth(reference)
        let height = CVPixelBufferGetHeight(reference)
        return createSyntheticFlowBuffer(
            width: width, height: height,
            dx: displacement.dx * Float(width),
            dy: displacement.dy * Float(height)
        )
    }

    public func computeBidirectionalFlow(
        from reference: CVPixelBuffer,
        to current: CVPixelBuffer
    ) async throws -> (forward: CVPixelBuffer, backward: CVPixelBuffer)? {
        if shouldFail {
            throw error ?? OpticalFlowServiceError.processingTimeout
        }
        guard let displacement else { return nil }

        let width = CVPixelBufferGetWidth(reference)
        let height = CVPixelBufferGetHeight(reference)

        let forward = createSyntheticFlowBuffer(
            width: width, height: height,
            dx: displacement.dx * Float(width),
            dy: displacement.dy * Float(height)
        )
        let backward = createSyntheticFlowBuffer(
            width: width, height: height,
            dx: -displacement.dx * Float(width),
            dy: -displacement.dy * Float(height)
        )

        guard let forward, let backward else { return nil }
        return (forward: forward, backward: backward)
    }

    // MARK: - Private

    /// Create a synthetic flow buffer with uniform displacement.
    private func createSyntheticFlowBuffer(
        width: Int, height: Int,
        dx: Float, dy: Float
    ) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ]
        let status = CVPixelBufferCreate(
            nil, width, height,
            kCVPixelFormatType_TwoComponent32Float,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)

        for y in 0..<height {
            let rowPtr = (baseAddress + y * bytesPerRow).assumingMemoryBound(to: Float.self)
            for x in 0..<width {
                rowPtr[x * 2] = dx
                rowPtr[x * 2 + 1] = dy
            }
        }

        return buffer
    }
}

// MARK: - Factory Extensions

extension OpticalFlowService where Self == MockOpticalFlowService {
    /// Mock with default small displacement
    static var mock: MockOpticalFlowService { .init() }

    /// Mock that always fails
    static var mockFailing: MockOpticalFlowService {
        .init(shouldFail: true)
    }

    /// Mock with specific displacement
    static func mockWithDisplacement(dx: Float, dy: Float) -> MockOpticalFlowService {
        .init(displacement: (dx: dx, dy: dy))
    }

    /// Mock that returns nil flow (computation "succeeded" but no result)
    static var mockNoFlow: MockOpticalFlowService {
        .init(displacement: nil)
    }
}
