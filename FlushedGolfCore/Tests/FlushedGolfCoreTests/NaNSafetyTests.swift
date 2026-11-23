// MARK: - NaNSafetyTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Tests the NaN propagation chain that caused a production crash (Feb 28, 2026):
// NaN in 3D pose → biomechanics → validation → JSONEncoder fatal crash.
// Verifies every link in the chain now handles NaN safely.

@testable import FlushedGolfCore
import Foundation
import simd
import Testing

// MARK: - Joint3D NaN Safety

@Suite("Joint3D NaN Safety")
struct Joint3DNaNSafetyTests {
    @Test("Joint3D with NaN position encodes without crash")
    func nanPositionEncodes() throws {
        let joint = Joint3D(
            position: SIMD3<Float>(Float.nan, 0, Float.infinity),
            velocity: nil,
            confidence: 0.9,
            isEstimated: false
        )

        // This would crash with default Codable before the NaN-safe fix
        let data = try JSONEncoder().encode(joint)
        let decoded = try JSONDecoder().decode(Joint3D.self, from: data)

        // NaN/Inf should be sanitized to 0 during encoding
        #expect(decoded.position.x == 0, "NaN should be sanitized to 0")
        #expect(decoded.position.y == 0, "Original 0 should remain 0")
        #expect(decoded.position.z == 0, "Inf should be sanitized to 0")
    }

    @Test("Joint3D with NaN velocity encodes without crash")
    func nanVelocityEncodes() throws {
        let joint = Joint3D(
            position: SIMD3<Float>(1, 2, 3),
            velocity: SIMD3<Float>(Float.nan, Float.nan, Float.nan),
            confidence: Float.nan,
            isEstimated: false
        )

        let data = try JSONEncoder().encode(joint)
        let decoded = try JSONDecoder().decode(Joint3D.self, from: data)

        // Position should survive intact
        #expect(decoded.position.x == 1)
        #expect(decoded.position.y == 2)
        #expect(decoded.position.z == 3)

        // NaN velocity should be sanitized (nil or finite)
        if let velocity = decoded.velocity {
            #expect(velocity.x.isFinite, "NaN velocity.x should be sanitized to finite")
            #expect(velocity.y.isFinite, "NaN velocity.y should be sanitized to finite")
            #expect(velocity.z.isFinite, "NaN velocity.z should be sanitized to finite")
        }
        // NaN confidence should be sanitized to finite
        #expect(decoded.confidence.isFinite, "NaN confidence should be sanitized to finite")
    }
}

// MARK: - FrameKeypoints3D NaN Safety

@Suite("FrameKeypoints3D NaN Safety")
struct FrameKeypoints3DNaNSafetyTests {
    @Test("FrameKeypoints3D with NaN joints survives encode/decode")
    func nanJointsSurviveRoundTrip() throws {
        // Create 17 joints, 3 of which have NaN positions
        var joints = (0 ..< 17).map { i in
            Joint3D(
                position: SIMD3<Float>(Float(i) * 0.1, 1.0, 2.0),
                velocity: nil,
                confidence: 0.9,
                isEstimated: false
            )
        }

        // Inject NaN into joints 0, 5, 10 (simulating ANE garbage output)
        joints[0] = Joint3D(position: SIMD3<Float>(Float.nan, Float.nan, Float.nan), velocity: nil, confidence: 0.0, isEstimated: true)
        joints[5] = Joint3D(position: SIMD3<Float>(Float.infinity, -Float.infinity, Float.nan), velocity: nil, confidence: 0.0, isEstimated: true)
        joints[10] = Joint3D(position: SIMD3<Float>(Float.nan, 0, Float.nan), velocity: nil, confidence: 0.0, isEstimated: true)

        let frame3D = FrameKeypoints3D(
            keypoints2DId: UUID(),
            frameIndex: 42,
            timestamp: 1.4,
            joints: joints,
            rootPosition: SIMD3<Float>(Float.nan, 0, 0),
            rootOrientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            reconstructionConfidence: 0.8
        )

        // Encoding should not crash
        let data = try JSONEncoder().encode(frame3D)

        // Decoding should produce valid data
        let decoded = try JSONDecoder().decode(FrameKeypoints3D.self, from: data)
        #expect(decoded.frameIndex == 42)
        #expect(decoded.joints.count == 17)

        // NaN joints should be sanitized to 0
        #expect(decoded.joints[0].position.x == 0)
        #expect(decoded.joints[0].position.y == 0)
        #expect(decoded.joints[0].position.z == 0)

        // Good joints should survive intact
        #expect(decoded.joints[1].position.x != 0 || decoded.joints[1].position.y != 0)
    }
}

// MARK: - SwingMetrics NaN Safety

@Suite("SwingMetrics NaN Safety")
struct SwingMetricsNaNSafetyTests {
    @Test("SwingMetrics sanitizes NaN on init")
    func nanSanitizedOnInit() {
        let metrics = SwingMetrics(
            phases: SwingPhases(address: 0, top: 100, impact: 130),
            totalDuration: 1.08,
            hipRotationAtAddress: Float.nan,
            hipRotationAtTop: Float.infinity,
            hipRotationAtImpact: -Float.infinity,
            peakHipRotationalVelocity: Float.nan,
            peakHipVelocityFrame: 100,
            shoulderRotationAtAddress: 0,
            shoulderRotationAtTop: -90,
            shoulderRotationAtImpact: 25,
            peakShoulderRotationalVelocity: 750,
            peakShoulderVelocityFrame: 110,
            xFactorAtAddress: Float.nan,
            xFactorAtTop: 45,
            xFactorStretch: 52,
            xFactorAtImpact: 20,
            spineTiltAtAddress: 35,
            spineTiltAtImpact: 37,
            spineSideBendAtAddress: 0,
            spineSideBendAtImpact: 12,
            swayAtTop: Float.nan,
            slideAtImpact: 2.5,
            hipLiftAtImpact: 0.5,
            backswingDuration: 0.84,
            downswingDuration: 0.28,
            hipLeadTime: 0.12,
            shoulderLeadTime: 0.08,
            kinematicSequenceScore: 85,
            peakVelocityOrder: [.hips, .torso, .arms, .club]
        )

        // NaN should be sanitized to 0
        #expect(metrics.hipRotationAtAddress == 0, "NaN should sanitize to 0")
        #expect(metrics.hipRotationAtTop == 0, "Infinity should sanitize to 0")
        #expect(metrics.hipRotationAtImpact == 0, "-Infinity should sanitize to 0")
        #expect(metrics.xFactorAtAddress == 0, "NaN should sanitize to 0")
        #expect(metrics.swayAtTop == 0, "NaN should sanitize to 0")

        // Valid values should survive
        #expect(metrics.shoulderRotationAtTop == -90)
        #expect(metrics.xFactorAtTop == 45)
        #expect(metrics.slideAtImpact == 2.5)
    }

    @Test("SwingMetrics with NaN encodes to valid JSON")
    func nanMetricsEncode() throws {
        let metrics = SwingMetrics(
            phases: SwingPhases(address: 0, top: 100, impact: 130),
            totalDuration: 1.08,
            hipRotationAtAddress: Float.nan,
            hipRotationAtTop: Float.nan,
            hipRotationAtImpact: Float.nan,
            peakHipRotationalVelocity: Float.nan,
            peakHipVelocityFrame: 100,
            shoulderRotationAtAddress: Float.nan,
            shoulderRotationAtTop: Float.nan,
            shoulderRotationAtImpact: Float.nan,
            peakShoulderRotationalVelocity: Float.nan,
            peakShoulderVelocityFrame: 110,
            xFactorAtAddress: Float.nan,
            xFactorAtTop: Float.nan,
            xFactorStretch: Float.nan,
            xFactorAtImpact: Float.nan,
            spineTiltAtAddress: Float.nan,
            spineTiltAtImpact: Float.nan,
            spineSideBendAtAddress: Float.nan,
            spineSideBendAtImpact: Float.nan,
            swayAtTop: Float.nan,
            slideAtImpact: Float.nan,
            hipLiftAtImpact: Float.nan,
            backswingDuration: 0.84,
            downswingDuration: 0.28,
            hipLeadTime: Float.nan,
            shoulderLeadTime: Float.nan,
            kinematicSequenceScore: Float.nan,
            peakVelocityOrder: [.hips, .torso, .arms, .club]
        )

        // Must not crash — this was the production crash vector
        let data = try JSONEncoder().encode(metrics)
        let decoded = try JSONDecoder().decode(SwingMetrics.self, from: data)

        // All NaN fields should be 0 after round-trip
        #expect(decoded.hipRotationAtAddress == 0)
        #expect(decoded.swayAtTop == 0)

        // Timing should survive
        #expect(decoded.backswingDuration == 0.84)
    }
}
