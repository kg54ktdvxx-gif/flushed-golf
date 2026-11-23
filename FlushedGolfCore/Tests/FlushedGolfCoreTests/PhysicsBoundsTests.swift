// MARK: - PhysicsBoundsTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Validates ball flight and shot outcome values are within physical bounds.
// Catches regressions in physics calculations that could produce nonsensical
// results (negative carry distance, 500yd drives, etc.).

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import simd
import Testing

// MARK: - Helpers

private func makeDetection(
    frameIndex: Int,
    headX: CGFloat,
    headY: CGFloat,
    confidence: Float = 0.90
) -> ClubDetection {
    let clubHead = ClubComponent(
        type: .clubHead,
        boundingBox: CGRect(x: headX - 0.02, y: headY - 0.02, width: 0.04, height: 0.04),
        mask: nil,
        confidence: confidence
    )
    return ClubDetection(
        frameIndex: frameIndex,
        timestamp: TimeInterval(frameIndex) / 240.0,
        components: [clubHead]
    )
}

// MARK: - Launch Conditions Bounds

@Suite("Launch Conditions Physical Bounds")
struct LaunchConditionsBoundsTests {
    @Test("Driver launch conditions are physically valid")
    func driverBounds() {
        let lc = MockDataGenerator.driverLaunchConditions()

        #expect(lc.ballSpeed > 0 && lc.ballSpeed <= 250, "Driver ball speed should be 0-250 mph")
        #expect(lc.launchAngle >= 0 && lc.launchAngle <= 60, "Launch angle should be 0-60°")
        #expect(lc.spinRate >= 0 && lc.spinRate <= 15000, "Spin rate should be 0-15000 rpm")
        #expect(lc.smashFactor >= 1.0 && lc.smashFactor <= 1.55, "Smash factor should be 1.0-1.55")
        #expect(lc.clubHeadSpeed > 0 && lc.clubHeadSpeed <= 200, "Club head speed should be 0-200 mph")
    }

    @Test("Iron launch conditions are physically valid")
    func ironBounds() {
        let lc = MockDataGenerator.ironLaunchConditions()

        #expect(lc.ballSpeed > 0 && lc.ballSpeed <= 200, "Iron ball speed should be 0-200 mph")
        #expect(lc.launchAngle >= 0 && lc.launchAngle <= 60, "Launch angle should be 0-60°")
        #expect(lc.spinRate >= 0 && lc.spinRate <= 15000, "Spin rate should be 0-15000 rpm")
        #expect(lc.clubHeadSpeed > 0 && lc.clubHeadSpeed <= 150, "Iron club speed should be 0-150 mph")
    }

    @Test("Fade launch conditions are physically valid")
    func fadeBounds() {
        let lc = MockDataGenerator.fadeLaunchConditions()

        #expect(lc.launchAngle >= 0 && lc.launchAngle <= 60)
        #expect(abs(lc.launchDirection) <= 30, "Launch direction should be within ±30°")
        #expect(abs(lc.spinAxis) <= 90, "Spin axis should be within ±90°")
    }

    @Test("Draw launch conditions are physically valid")
    func drawBounds() {
        let lc = MockDataGenerator.drawLaunchConditions()

        #expect(lc.launchAngle >= 0 && lc.launchAngle <= 60)
        #expect(abs(lc.launchDirection) <= 30, "Launch direction should be within ±30°")
        #expect(abs(lc.spinAxis) <= 90, "Spin axis should be within ±90°")
    }

    @Test("Initial velocity vector magnitude matches ball speed")
    func velocityMagnitudeMatchesBallSpeed() {
        let lc = MockDataGenerator.driverLaunchConditions()
        let velocity = lc.initialVelocity
        let speedMPS = lc.ballSpeed * 0.447_04
        let magnitude = simd_length(velocity)

        // Allow 0.1% tolerance for floating point
        #expect(
            abs(magnitude - speedMPS) / speedMPS < 0.001,
            "Velocity magnitude should match ball speed in m/s"
        )
    }
}

// MARK: - Ball Flight Metrics Bounds

@Suite("Ball Flight Metrics Bounds")
struct BallFlightMetricsBoundsTests {
    @Test("FlightMetrics carry distance within physical range")
    func carryDistanceBounds() {
        // Create metrics representing a standard driver shot
        let metrics = FlightMetrics(
            carryDistance: 250,
            totalDistance: 275,
            apexHeight: 95,
            timeToApex: 2.5,
            totalFlightTime: 5.2,
            descentAngle: 42,
            lateralDeviation: 5,
            shotShape: .straight,
            rollDistance: 25,
            landingSpeed: 55
        )

        #expect(metrics.carryDistance >= 0, "Carry distance cannot be negative")
        #expect(metrics.carryDistance <= 400, "Carry distance cannot exceed 400 yards")
        #expect(metrics.totalDistance >= metrics.carryDistance, "Total distance >= carry")
        #expect(metrics.apexHeight >= 0, "Apex height cannot be negative")
        #expect(metrics.apexHeight <= 200, "Apex height should be under 200 feet")
        #expect(metrics.totalFlightTime > 0, "Flight time must be positive")
        #expect(metrics.rollDistance >= 0, "Roll distance cannot be negative")
    }

    @Test("BallFlightResult encode/decode round-trip preserves metrics")
    func ballFlightRoundTrip() throws {
        let launchConditions = MockDataGenerator.driverLaunchConditions()
        let flightMetrics = FlightMetrics(
            carryDistance: 260,
            totalDistance: 285,
            apexHeight: 100,
            timeToApex: 2.7,
            totalFlightTime: 5.5,
            descentAngle: 44,
            lateralDeviation: -3,
            shotShape: .draw,
            rollDistance: 25,
            landingSpeed: 52
        )
        let landingZone = LandingZone(
            position: SIMD3<Float>(0, 0, 240),
            distanceYards: 285,
            lateralOffsetYards: -3,
            dispersion: .excellent,
            uncertaintyRadius: 2.0
        )
        let overlayData = FlightOverlayData(
            trajectoryPoints2D: [SIMD2<Float>(0.5, 0.5), SIMD2<Float>(0.5, 0.3)],
            keyPositions: [],
            displayMetrics: [],
            trailStyle: .default,
            animationDuration: 2.0
        )

        let result = BallFlightResult(
            detectedPositions: [],
            trajectoryPoints: [],
            launchConditions: launchConditions,
            flightMetrics: flightMetrics,
            landingZone: landingZone,
            confidence: 0.85,
            overlayData: overlayData
        )

        let data = try JSONEncoder().encode(result)
        let decoded = try JSONDecoder().decode(BallFlightResult.self, from: data)

        #expect(abs(decoded.flightMetrics.carryDistance - 260) < 0.01)
        #expect(abs(decoded.flightMetrics.apexHeight - 100) < 0.01)
        #expect(abs(decoded.launchConditions.launchAngle - launchConditions.launchAngle) < 0.01)
        #expect(decoded.confidence == 0.85)
    }
}

// MARK: - Shot Outcome Bounds

@Suite("Shot Outcome Physical Bounds")
struct ShotOutcomeBoundsTests {
    private let service = ShotOutcomeService()

    @Test("Shot outcome face angle bounded with extreme club movement")
    func extremeClubMovementFaceAngle() async {
        // Extreme horizontal movement: dx = 0.5 (half the screen width)
        var detections: [Int: ClubDetection] = [:]
        detections[8] = makeDetection(frameIndex: 8, headX: 0.10, headY: 0.40)
        detections[10] = makeDetection(frameIndex: 10, headX: 0.60, headY: 0.50)
        detections[11] = makeDetection(frameIndex: 11, headX: 0.90, headY: 0.55)

        let result = await service.predictOutcome(from: detections, impactFrameIndex: 10)

        #expect(result != nil)
        if let outcome = result {
            #expect(abs(outcome.faceAngleDegrees) <= 90,
                    "Face angle should be within ±90° even with extreme input, got \(outcome.faceAngleDegrees)")
            #expect(abs(outcome.clubPathDegrees) <= 90,
                    "Club path should be within ±90° even with extreme input, got \(outcome.clubPathDegrees)")
        }
    }

    @Test("Shot outcome with zero movement does not crash")
    func zeroMovement() async {
        // dx=0, dy=0 → atan2(0, 0) = 0 by convention
        var detections: [Int: ClubDetection] = [:]
        detections[8] = makeDetection(frameIndex: 8, headX: 0.50, headY: 0.50)
        detections[10] = makeDetection(frameIndex: 10, headX: 0.50, headY: 0.50)
        detections[11] = makeDetection(frameIndex: 11, headX: 0.50, headY: 0.50)

        let result = await service.predictOutcome(from: detections, impactFrameIndex: 10)

        #expect(result != nil, "Zero movement should still produce a result")
        if let outcome = result {
            #expect(abs(outcome.clubPathDegrees) < 1.0, "Zero movement should produce near-zero path")
            #expect(outcome.confidence > 0, "Should have non-zero confidence")
        }
    }

    @Test("Shot outcome with very small movement produces bounded result")
    func verySmallMovement() async {
        // Very small movement: 0.001 pixels
        var detections: [Int: ClubDetection] = [:]
        detections[8] = makeDetection(frameIndex: 8, headX: 0.500, headY: 0.500)
        detections[10] = makeDetection(frameIndex: 10, headX: 0.501, headY: 0.501)
        detections[11] = makeDetection(frameIndex: 11, headX: 0.502, headY: 0.502)

        let result = await service.predictOutcome(from: detections, impactFrameIndex: 10)

        #expect(result != nil)
        if let outcome = result {
            #expect(outcome.clubPathDegrees.isFinite, "Club path should be finite")
            #expect(outcome.faceAngleDegrees.isFinite, "Face angle should be finite")
            #expect(outcome.faceToPathDegrees.isFinite, "Face-to-path should be finite")
        }
    }

    @Test("ShotOutcome Codable round-trip")
    func shotOutcomeRoundTrip() throws {
        let outcome = ShotOutcome(
            shape: .fade,
            clubPathDegrees: -3.5,
            faceAngleDegrees: 2.0,
            confidence: 0.87
        )

        let data = try JSONEncoder().encode(outcome)
        let decoded = try JSONDecoder().decode(ShotOutcome.self, from: data)

        #expect(decoded.shape == .fade)
        #expect(abs(decoded.clubPathDegrees - (-3.5)) < 0.001)
        #expect(abs(decoded.faceAngleDegrees - 2.0) < 0.001)
        #expect(abs(decoded.faceToPathDegrees - 5.5) < 0.001)
        #expect(abs(decoded.confidence - 0.87) < 0.001)
    }
}
