@testable import FlushedGolfCore
import Foundation
import simd

// MARK: - MockBiomechanicsService

/// Mock implementation of BiomechanicsService for testing without complex calculations.
///
/// This mock returns pre-configured or simple biomechanics metrics,
/// allowing tests to run quickly without full kinematic analysis.
public final class MockBiomechanicsService: BiomechanicsService, Sendable {
    // Configuration
    private let customMetrics: SwingMetrics?
    private let shouldFail: Bool

    public init(
        customMetrics: SwingMetrics? = nil,
        shouldFail: Bool = false
    ) {
        self.customMetrics = customMetrics
        self.shouldFail = shouldFail
    }

    public func computeMetrics(frames: [FrameData]) -> SwingMetrics {
        // Return custom metrics if provided
        if let customMetrics {
            return customMetrics
        }

        // Generate simple test metrics
        return generateTestMetrics(frameCount: frames.count)
    }

    public func refineImpactFrame(frames: [FrameData]) -> Int? {
        // Return mid frame as mock impact
        guard !frames.isEmpty else { return nil }
        return frames.count / 2
    }

    // MARK: - Private Helpers

    /// Generate realistic test metrics.
    private func generateTestMetrics(frameCount: Int) -> SwingMetrics {
        let phases = SwingPhases(
            address: 0,
            toeUp: frameCount / 8,
            midBackswing: frameCount / 4,
            top: frameCount * 3 / 8,
            midDownswing: frameCount / 2,
            impact: frameCount * 5 / 8,
            followThrough: frameCount * 3 / 4,
            finish: frameCount - 1
        )

        return SwingMetrics(
            phases: phases,
            totalDuration: 1.5,
            hipRotationAtAddress: 0,
            hipRotationAtTop: 45,
            hipRotationAtImpact: 35,
            peakHipRotationalVelocity: 500,
            peakHipVelocityFrame: frameCount / 2,
            shoulderRotationAtAddress: 0,
            shoulderRotationAtTop: 90,
            shoulderRotationAtImpact: 15,
            peakShoulderRotationalVelocity: 800,
            peakShoulderVelocityFrame: frameCount / 2 + 5,
            xFactorAtAddress: 0,
            xFactorAtTop: 45,
            xFactorStretch: 50,
            xFactorAtImpact: 20,
            spineTiltAtAddress: 35,
            spineTiltAtImpact: 35,
            spineSideBendAtAddress: 5,
            spineSideBendAtImpact: 15,
            swayAtTop: 2,
            slideAtImpact: 3,
            hipLiftAtImpact: 1,
            backswingDuration: 0.8,
            downswingDuration: 0.3,
            hipLeadTime: 0.12,
            shoulderLeadTime: 0.08,
            kinematicSequenceScore: 90,
            peakVelocityOrder: [.hips, .torso, .arms, .club]
        )
    }
}

// MARK: - Factory Extension

extension BiomechanicsService where Self == MockBiomechanicsService {
    /// Create a mock biomechanics service
    public static var mock: MockBiomechanicsService {
        MockBiomechanicsService()
    }

    /// Create a mock with custom metrics
    public static func mock(metrics: SwingMetrics) -> MockBiomechanicsService {
        MockBiomechanicsService(customMetrics: metrics)
    }
}
