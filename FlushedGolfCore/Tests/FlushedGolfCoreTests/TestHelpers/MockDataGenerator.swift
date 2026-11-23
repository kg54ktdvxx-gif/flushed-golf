// MARK: - MockDataGenerator.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Test utilities for generating mock swing data

@testable import FlushedGolfCore
import Foundation

// MARK: - MockDataGenerator

/// Generates mock data for testing swing analysis components
public enum MockDataGenerator {
    // MARK: - Pro Swing Metrics

    /// Returns metrics representing a professional-level swing
    /// All values within optimal ranges - should trigger NO faults
    public static func proSwingMetrics() -> SwingMetrics {
        let phases = SwingPhases(address: 0, top: 96, impact: 130)

        return SwingMetrics(
            swingSessionId: nil,
            phases: phases,
            totalDuration: 1.08,
            // Rotational - Pro standard
            hipRotationAtAddress: 0,
            hipRotationAtTop: -45, // Pro: 45° closed
            hipRotationAtImpact: 36, // Pro: 36° open
            peakHipRotationalVelocity: 450, // Pro: 350-550°/s
            peakHipVelocityFrame: 100,
            shoulderRotationAtAddress: 0,
            shoulderRotationAtTop: -90, // Pro: 90°+
            shoulderRotationAtImpact: 25,
            peakShoulderRotationalVelocity: 750, // Pro: 650-900°/s
            peakShoulderVelocityFrame: 110,
            // X-Factor - Pro standard
            xFactorAtAddress: 0,
            xFactorAtTop: 45, // Pro: 45°
            xFactorStretch: 52, // Pro: +5-10° stretch
            xFactorAtImpact: 20,
            // Posture - Maintained
            spineTiltAtAddress: 35,
            spineTiltAtImpact: 37, // <5° change
            spineSideBendAtAddress: 0,
            spineSideBendAtImpact: 12,
            swayAtTop: 0.3, // ~0.3x hip width (pro: <1.1x)
            slideAtImpact: 0.4, // ~0.4x hip width (pro: <1.0x)
            hipLiftAtImpact: 0.5, // <1.5 inches
            // Timing - Pro tempo
            backswingDuration: 0.84, // Pro: ~0.8s
            downswingDuration: 0.28, // Pro: ~0.28s (3:1 ratio)
            hipLeadTime: 0.12,
            shoulderLeadTime: 0.08,
            // Sequence - Perfect
            kinematicSequenceScore: 85,
            peakVelocityOrder: [.hips, .torso, .arms, .club],
            // Speed
            handSpeedAtImpact: 28,
            peakHandSpeed: 30,
            clubHeadSpeedAtImpact: 115,
            peakClubHeadSpeed: 118,
            // Plane - On plane
            handPlaneAngleAtAddress: 45,
            averagePlaneDeviation: 2,
            maxPlaneDeviation: 4,
            planeDeviationTrend: .consistent
        )
    }

    // MARK: - Amateur Swing Metrics

    /// Returns metrics representing a typical amateur swing with common faults
    /// Should trigger: stalledHips, earlyExtension, insufficientXFactor, poorSequencing
    public static func amateurSwingMetrics() -> SwingMetrics {
        let phases = SwingPhases(address: 0, top: 80, impact: 115)

        return SwingMetrics(
            swingSessionId: nil,
            phases: phases,
            totalDuration: 0.96,
            // Rotational - Amateur issues
            hipRotationAtAddress: 0,
            hipRotationAtTop: -55, // Over-rotated hips
            hipRotationAtImpact: 15, // Stalled (pro: 36°)
            peakHipRotationalVelocity: 320, // Low velocity
            peakHipVelocityFrame: 90,
            shoulderRotationAtAddress: 0,
            shoulderRotationAtTop: -75, // Restricted turn
            shoulderRotationAtImpact: 10,
            peakShoulderRotationalVelocity: 550,
            peakShoulderVelocityFrame: 85, // Shoulders peak BEFORE hips
            // X-Factor - Insufficient
            xFactorAtAddress: 0,
            xFactorAtTop: 20, // Amateur: 20-25° (pro: 45°)
            xFactorStretch: 22, // No stretch
            xFactorAtImpact: 8,
            // Posture - Early extension
            spineTiltAtAddress: 35,
            spineTiltAtImpact: 28, // Standing up
            spineSideBendAtAddress: 0,
            spineSideBendAtImpact: 5,
            swayAtTop: 2.5, // Some sway
            slideAtImpact: 4.5, // Excessive slide
            hipLiftAtImpact: 2.5, // Early extension
            // Timing - Rushed
            backswingDuration: 0.6,
            downswingDuration: 0.36, // 1.67:1 ratio (rushed)
            hipLeadTime: 0.05,
            shoulderLeadTime: 0.10,
            // Sequence - Incorrect order
            kinematicSequenceScore: 45,
            peakVelocityOrder: [.torso, .hips, .arms, .club], // Wrong order
            // Speed - Lower
            handSpeedAtImpact: 22,
            peakHandSpeed: 24,
            clubHeadSpeedAtImpact: 90,
            peakClubHeadSpeed: 92,
            // Plane - Over the top
            handPlaneAngleAtAddress: 45,
            averagePlaneDeviation: 10,
            maxPlaneDeviation: 15,
            planeDeviationTrend: .shallowToSteep
        )
    }

    // MARK: - Specific Fault Metrics

    /// Creates metrics with only over-the-top fault
    public static func overTheTopMetrics() -> SwingMetrics {
        let metrics = proSwingMetrics()
        return SwingMetrics(
            swingSessionId: nil,
            phases: metrics.phases,
            totalDuration: metrics.totalDuration,
            hipRotationAtAddress: metrics.hipRotationAtAddress,
            hipRotationAtTop: metrics.hipRotationAtTop,
            hipRotationAtImpact: metrics.hipRotationAtImpact,
            peakHipRotationalVelocity: metrics.peakHipRotationalVelocity,
            peakHipVelocityFrame: metrics.peakHipVelocityFrame,
            shoulderRotationAtAddress: metrics.shoulderRotationAtAddress,
            shoulderRotationAtTop: metrics.shoulderRotationAtTop,
            shoulderRotationAtImpact: metrics.shoulderRotationAtImpact,
            peakShoulderRotationalVelocity: metrics.peakShoulderRotationalVelocity,
            peakShoulderVelocityFrame: metrics.peakShoulderVelocityFrame,
            xFactorAtAddress: metrics.xFactorAtAddress,
            xFactorAtTop: metrics.xFactorAtTop,
            xFactorStretch: metrics.xFactorStretch,
            xFactorAtImpact: metrics.xFactorAtImpact,
            spineTiltAtAddress: metrics.spineTiltAtAddress,
            spineTiltAtImpact: metrics.spineTiltAtImpact,
            spineSideBendAtAddress: metrics.spineSideBendAtAddress,
            spineSideBendAtImpact: metrics.spineSideBendAtImpact,
            swayAtTop: metrics.swayAtTop,
            slideAtImpact: metrics.slideAtImpact,
            hipLiftAtImpact: metrics.hipLiftAtImpact,
            backswingDuration: metrics.backswingDuration,
            downswingDuration: metrics.downswingDuration,
            hipLeadTime: metrics.hipLeadTime,
            shoulderLeadTime: metrics.shoulderLeadTime,
            kinematicSequenceScore: metrics.kinematicSequenceScore,
            peakVelocityOrder: metrics.peakVelocityOrder,
            averagePlaneDeviation: 12, // Over the top
            maxPlaneDeviation: 18
        )
    }

    // MARK: - Launch Conditions

    /// Returns launch conditions for a standard driver shot
    public static func driverLaunchConditions() -> LaunchConditions {
        LaunchConditions(
            ballSpeed: 160,
            launchAngle: 12,
            launchDirection: 0,
            spinRate: 2500,
            spinAxis: 0,
            smashFactor: 1.45,
            clubHeadSpeed: 110,
            attackAngle: 3,
            clubPath: 0,
            faceAngle: 0
        )
    }

    /// Returns launch conditions for a 7-iron shot
    public static func ironLaunchConditions() -> LaunchConditions {
        LaunchConditions(
            ballSpeed: 120,
            launchAngle: 18,
            launchDirection: 0,
            spinRate: 6500,
            spinAxis: 0,
            smashFactor: 1.35,
            clubHeadSpeed: 85,
            attackAngle: -4,
            clubPath: 0,
            faceAngle: 0
        )
    }

    /// Returns launch conditions for a high fade
    public static func fadeLaunchConditions() -> LaunchConditions {
        LaunchConditions(
            ballSpeed: 155,
            launchAngle: 13,
            launchDirection: -2,
            spinRate: 2800,
            spinAxis: 15, // Positive = fade/slice
            smashFactor: 1.44,
            clubHeadSpeed: 108,
            attackAngle: 2,
            clubPath: -3,
            faceAngle: -1
        )
    }

    /// Returns launch conditions for a draw
    public static func drawLaunchConditions() -> LaunchConditions {
        LaunchConditions(
            ballSpeed: 162,
            launchAngle: 11,
            launchDirection: 2,
            spinRate: 2300,
            spinAxis: -10, // Negative = draw/hook
            smashFactor: 1.45,
            clubHeadSpeed: 112,
            attackAngle: 4,
            clubPath: 3,
            faceAngle: 1
        )
    }
}

// MARK: - Extensions for Testing

extension SwingMetrics {
    /// Quick factory for testing specific properties
    static func mock(
        hipRotationAtImpact: Float = 36,
        hipLiftAtImpact: Float = 0.5,
        xFactorAtTop: Float = 45,
        xFactorStretch: Float = 52,
        shoulderRotationAtTop: Float = -90,
        spineTiltChange: Float = 2,
        swayAtTop: Float = 1.0,
        slideAtImpact: Float = 2.5,
        tempoRatio: Float = 3.0,
        kinematicSequenceScore: Float = 85,
        peakVelocityOrder: [BodySegment] = [.hips, .torso, .arms, .club],
        maxPlaneDeviation: Float? = nil
    ) -> SwingMetrics {
        let backswing: TimeInterval = 0.84
        let downswing: TimeInterval = Double(backswing) / Double(tempoRatio)

        return SwingMetrics(
            swingSessionId: nil,
            phases: SwingPhases(address: 0, top: 100, impact: 130),
            totalDuration: backswing + downswing,
            hipRotationAtAddress: 0,
            hipRotationAtTop: -45,
            hipRotationAtImpact: hipRotationAtImpact,
            peakHipRotationalVelocity: 450,
            peakHipVelocityFrame: peakVelocityOrder.first == .hips ? 105 : 115,
            shoulderRotationAtAddress: 0,
            shoulderRotationAtTop: shoulderRotationAtTop,
            shoulderRotationAtImpact: 25,
            peakShoulderRotationalVelocity: 750,
            peakShoulderVelocityFrame: peakVelocityOrder.first == .torso ? 100 : 110,
            xFactorAtAddress: 0,
            xFactorAtTop: xFactorAtTop,
            xFactorStretch: xFactorStretch,
            xFactorAtImpact: 20,
            spineTiltAtAddress: 35,
            spineTiltAtImpact: 35 + spineTiltChange,
            spineSideBendAtAddress: 0,
            spineSideBendAtImpact: 12,
            swayAtTop: swayAtTop,
            slideAtImpact: slideAtImpact,
            hipLiftAtImpact: hipLiftAtImpact,
            backswingDuration: backswing,
            downswingDuration: downswing,
            hipLeadTime: 0.12,
            shoulderLeadTime: 0.08,
            kinematicSequenceScore: kinematicSequenceScore,
            peakVelocityOrder: peakVelocityOrder,
            maxPlaneDeviation: maxPlaneDeviation
        )
    }
}
