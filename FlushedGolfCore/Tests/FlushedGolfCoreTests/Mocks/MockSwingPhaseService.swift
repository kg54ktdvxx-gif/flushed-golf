import CoreGraphics
import CoreVideo
@testable import FlushedGolfCore
import Foundation

// MARK: - MockSwingPhaseService

/// Mock implementation of SwingPhaseService for testing without CoreML.
///
/// This mock simulates swing phase detection with a realistic phase sequence.
public final class MockSwingPhaseService: SwingPhaseService, Sendable {
    public let confidenceThreshold: Float

    // Configuration
    private let shouldFail: Bool
    private let customSequence: SwingPhaseSequence?
    private let totalFrames: Int

    public init(
        confidenceThreshold: Float = 0.05,
        shouldFail: Bool = false,
        customSequence: SwingPhaseSequence? = nil,
        totalFrames: Int = 120 // Typical swing ~2 seconds at 60fps
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.shouldFail = shouldFail
        self.customSequence = customSequence
        self.totalFrames = totalFrames
    }

    public func prewarm() async throws {
        if shouldFail {
            throw SwingPhaseServiceError.modelLoadFailed(NSError(domain: "MockError", code: 1))
        }
        // No-op for mock
    }

    public func detectPhase(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> SwingPhaseDetection {
        if shouldFail {
            throw SwingPhaseServiceError.noDetection(frameIndex)
        }

        // Calculate phase based on frame position in sequence
        let phase = calculatePhaseForFrame(frameIndex, totalFrames: totalFrames)

        return SwingPhaseDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            phase: phase,
            confidence: 0.85,
            boundingBox: CGRect(x: 0.3, y: 0.1, width: 0.4, height: 0.85),
            allConfidences: generateAllConfidences(for: phase)
        )
    }

    public func detectSequence(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation,
        options: SwingPhaseDetectionOptions
    ) async throws -> SwingPhaseSequence {
        if shouldFail {
            throw SwingPhaseServiceError.invalidSequence("Mock failure")
        }

        // Return custom sequence if provided
        if let customSequence {
            return customSequence
        }

        // Generate realistic phase sequence
        var detections: [SwingPhaseDetection] = []

        for (_, frameIndex, timestamp) in frames {
            let detection = try await detectPhase(
                in: CVPixelBuffer.mock(),
                frameIndex: frameIndex,
                timestamp: timestamp,
                displayOrientation: displayOrientation
            )
            detections.append(detection)
        }

        return refineSequence(detections: detections, options: options)
    }

    public func refineSequence(
        detections: [SwingPhaseDetection],
        options: SwingPhaseDetectionOptions
    ) -> SwingPhaseSequence {
        // Mock refinement just returns what we have, seemingly smoothed
        let keyFrames = extractKeyFrames(from: detections)
        let avgConfidence = detections.reduce(0) { $0 + $1.confidence } / Float(detections.count)

        return SwingPhaseSequence(
            detections: detections,
            keyFrames: keyFrames,
            averageConfidence: avgConfidence,
            isValidSequence: true
        )
    }

    // MARK: - Private Helpers

    /// Calculate realistic phase for a given frame in the swing sequence.
    private func calculatePhaseForFrame(_ frameIndex: Int, totalFrames: Int) -> SwingPhase {
        let progress = Float(frameIndex) / Float(totalFrames)

        // Typical golf swing phase timing (percentage of total swing):
        // Address: 0-15%
        // Toe Up: 15-25%
        // Mid Backswing: 25-35%
        // Top: 35-45%
        // Mid Downswing: 45-55%
        // Impact: 55-65%
        // Follow Through: 65-80%
        // Finish: 80-100%

        switch progress {
        case 0 ..< 0.15:
            return .address
        case 0.15 ..< 0.25:
            return .toeUp
        case 0.25 ..< 0.35:
            return .midBackswing
        case 0.35 ..< 0.45:
            return .top
        case 0.45 ..< 0.55:
            return .midDownswing
        case 0.55 ..< 0.65:
            return .impact
        case 0.65 ..< 0.80:
            return .followThrough
        default:
            return .finish
        }
    }

    /// Generate confidence scores for all phases.
    private func generateAllConfidences(for detectedPhase: SwingPhase) -> [SwingPhase: Float] {
        var confidences: [SwingPhase: Float] = [:]

        for phase in SwingPhase.allCases {
            if phase == detectedPhase {
                confidences[phase] = 0.85
            } else if abs(phase.rawValue - detectedPhase.rawValue) == 1 {
                // Adjacent phases have some confidence
                confidences[phase] = 0.10
            } else {
                confidences[phase] = 0.01
            }
        }

        return confidences
    }

    /// Extract key frame indices from detections.
    private func extractKeyFrames(from detections: [SwingPhaseDetection]) -> SwingPhases {
        func findBestFrame(for phase: SwingPhase) -> Int? {
            detections
                .filter { $0.phase == phase }
                .max { $0.confidence < $1.confidence }?
                .frameIndex
        }

        func findFirstFrame(for phase: SwingPhase) -> Int? {
            detections.first { $0.phase == phase }?.frameIndex
        }

        func findLastFrame(for phase: SwingPhase) -> Int? {
            detections.last { $0.phase == phase }?.frameIndex
        }

        let address = findFirstFrame(for: .address) ?? detections.first?.frameIndex ?? 0
        let top = findBestFrame(for: .top) ?? address + totalFrames / 3
        let impact = findBestFrame(for: .impact) ?? top + totalFrames / 6

        return SwingPhases(
            address: address,
            toeUp: findBestFrame(for: .toeUp),
            midBackswing: findBestFrame(for: .midBackswing),
            top: top,
            midDownswing: findBestFrame(for: .midDownswing),
            impact: impact,
            followThrough: findBestFrame(for: .followThrough),
            finish: findLastFrame(for: .finish)
        )
    }
}

// MARK: - Factory Extension

extension SwingPhaseService where Self == MockSwingPhaseService {
    /// Create a mock swing phase service
    public static var mock: MockSwingPhaseService {
        MockSwingPhaseService()
    }

    /// Create a mock that fails
    public static var mockFailing: MockSwingPhaseService {
        MockSwingPhaseService(shouldFail: true)
    }

    /// Create a mock with custom sequence
    public static func mock(sequence: SwingPhaseSequence) -> MockSwingPhaseService {
        MockSwingPhaseService(customSequence: sequence)
    }

    /// Create a mock for a specific total frame count
    public static func mock(totalFrames: Int) -> MockSwingPhaseService {
        MockSwingPhaseService(totalFrames: totalFrames)
    }
}
