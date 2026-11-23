import CoreGraphics
import CoreVideo
@testable import FlushedGolfCore
import Foundation

// MARK: - MockBallDetectionService

/// Mock implementation of BallDetectionService for testing without CoreML.
///
/// This mock simulates ball detection with configurable behavior:
/// - Ball at address (stationary)
/// - Ball disappears at impact
/// - Customizable trajectory
public final class MockBallDetectionService: BallDetectionService, Sendable {
    public let confidenceThreshold: Float

    // Configuration
    private let ballPosition: CGPoint
    private let impactFrame: Int?
    private let shouldFail: Bool
    private let customDetections: [BallDetection]?

    public init(
        confidenceThreshold: Float = 0.35,
        ballPosition: CGPoint = CGPoint(x: 0.5, y: 0.7), // Near golfer's feet
        impactFrame: Int? = nil, // Frame where ball disappears
        shouldFail: Bool = false,
        customDetections: [BallDetection]? = nil
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.ballPosition = ballPosition
        self.impactFrame = impactFrame
        self.shouldFail = shouldFail
        self.customDetections = customDetections
    }

    public func prewarm() async throws {
        if shouldFail {
            throw BallDetectionError.modelLoadFailed(NSError(domain: "MockError", code: 1))
        }
        // No-op for mock
    }

    public func detectBall(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> BallDetection? {
        if shouldFail {
            throw BallDetectionError.predictionFailed(NSError(domain: "MockError", code: 1))
        }

        // Return custom detection if available
        if let customDetections {
            return customDetections.first { $0.frameIndex == frameIndex }
        }

        // Simulate ball disappearing after impact
        if let impactFrame, frameIndex > impactFrame {
            return nil // Ball left frame
        }

        // Return ball at configured position
        // Note: Mock returns coordinates already in display space (simulating Phase 3 behavior)
        return BallDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            boundingBox: CGRect(
                x: ballPosition.x - 0.02,
                y: ballPosition.y - 0.02,
                width: 0.04,
                height: 0.04
            ),
            confidence: 0.85
        )
    }

    public func detectBalls(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation
    ) async throws -> [BallDetection] {
        if shouldFail {
            throw BallDetectionError.predictionFailed(NSError(domain: "MockError", code: 1))
        }

        var detections: [BallDetection] = []

        for (_, frameIndex, timestamp) in frames {
            if let detection = try await detectBall(
                in: CVPixelBuffer.mock(),
                frameIndex: frameIndex,
                timestamp: timestamp,
                displayOrientation: displayOrientation
            ) {
                detections.append(detection)
            }
        }

        return detections
    }

    public func trackBall(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        swingPhases: SwingPhaseInfo?,
        displayOrientation: VideoOrientation
    ) async throws -> BallTrackingResult {
        let detections = try await detectBalls(in: frames, displayOrientation: displayOrientation)

        let addressPosition = detections.first?.center
        let impactPosition: CGPoint?
        let impactFrameIndex: Int?

        if let impactFrame = swingPhases?.impactFrameIndex,
           let detection = detections.first(where: { abs($0.frameIndex - impactFrame) <= 2 }) {
            impactPosition = detection.center
            impactFrameIndex = detection.frameIndex
        } else {
            impactPosition = detections.last?.center
            impactFrameIndex = detections.last?.frameIndex
        }

        let ballLeftFrame = self.impactFrame != nil

        return BallTrackingResult(
            detections: detections,
            impactFrameIndex: impactFrameIndex,
            addressPosition: addressPosition,
            impactPosition: impactPosition,
            ballLeftFrame: ballLeftFrame
        )
    }
}

// MARK: - CVPixelBuffer Mock Helper

extension CVPixelBuffer {
    /// Create a minimal pixel buffer for testing
    static func mock(width: Int = 1, height: Int = 1) -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )
        return pixelBuffer!
    }
}

// MARK: - Factory Extension

extension BallDetectionService where Self == MockBallDetectionService {
    /// Create a mock ball detection service
    public static var mock: MockBallDetectionService {
        MockBallDetectionService()
    }

    /// Create a mock that fails
    public static var mockFailing: MockBallDetectionService {
        MockBallDetectionService(shouldFail: true)
    }

    /// Create a mock with ball disappearing at impact
    public static func mock(impactFrame: Int) -> MockBallDetectionService {
        MockBallDetectionService(impactFrame: impactFrame)
    }

    /// Create a mock with custom detections
    public static func mock(detections: [BallDetection]) -> MockBallDetectionService {
        MockBallDetectionService(customDetections: detections)
    }
}
