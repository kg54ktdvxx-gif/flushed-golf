// MARK: - BodyMetricPlausibilityTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Face-on body metrics from the geometric 3D stand-in can be meaningless (owner's 15 Nov 2026
// face-on driver: shoulder turn, hip turn and X-factor exactly 0°, spine tilt 89° at address).
// `supportsBodyReport` must then be false so the report, faults, coaching and trends leave them out.

@testable import FlushedGolfCore
import XCTest

final class BodyMetricPlausibilityTests: XCTestCase {
    private func metrics(
        shoulderAtTop: Float = -75, hipAtTop: Float = -55, xFactorAtTop: Float = 20,
        spineAtAddress: Float = 35, spineAtImpact: Float = 28, dtlSuppressed: Bool = false
    ) -> SwingMetrics {
        SwingMetrics(
            phases: SwingPhases(address: 0, top: 80, impact: 115),
            totalDuration: 0.96,
            hipRotationAtAddress: 0, hipRotationAtTop: hipAtTop, hipRotationAtImpact: 15,
            peakHipRotationalVelocity: 320, peakHipVelocityFrame: 90,
            shoulderRotationAtAddress: 0, shoulderRotationAtTop: shoulderAtTop, shoulderRotationAtImpact: 10,
            peakShoulderRotationalVelocity: 550, peakShoulderVelocityFrame: 85,
            xFactorAtAddress: 0, xFactorAtTop: xFactorAtTop, xFactorStretch: 22, xFactorAtImpact: 8,
            spineTiltAtAddress: spineAtAddress, spineTiltAtImpact: spineAtImpact,
            spineSideBendAtAddress: 0, spineSideBendAtImpact: 5,
            swayAtTop: 2.5, slideAtImpact: 4.5, hipLiftAtImpact: 2.5,
            backswingDuration: 0.6, downswingDuration: 0.36,
            hipLeadTime: 0.05, shoulderLeadTime: 0.10,
            kinematicSequenceScore: 45,
            peakVelocityOrder: [.torso, .hips, .arms, .club],
            hasDTLSuppressedMetrics: dtlSuppressed
        )
    }

    func testRealisticAmateurSupportsTheBodyReport() {
        XCTAssertTrue(metrics().implausibleBodyMetrics().isEmpty)
        XCTAssertTrue(metrics().supportsBodyReport)
    }

    func testFifteenNovemberValuesDoNot() {
        let fifteenNovember = metrics(shoulderAtTop: 0, hipAtTop: 0, xFactorAtTop: 0, spineAtAddress: 89.4, spineAtImpact: 74.1)
        XCTAssertEqual(
            Set(fifteenNovember.implausibleBodyMetrics().map(\.name)),
            ["shoulderRotationAtTop", "hipRotationAtTop", "xFactorAtTop", "spineTiltAtAddress", "spineTiltAtImpact"]
        )
        XCTAssertFalse(fifteenNovember.supportsBodyReport)
    }

    func testOneImplausibleValueIsEnough() {
        XCTAssertFalse(metrics(spineAtAddress: 89).supportsBodyReport)
    }

    /// From behind the report is off anyway; the plausibility check does not judge suppressed zeros
    func testDownTheLineIsNotJudged() {
        let dtl = metrics(shoulderAtTop: 0, hipAtTop: 0, xFactorAtTop: 0, dtlSuppressed: true)
        XCTAssertTrue(dtl.implausibleBodyMetrics().isEmpty)
        XCTAssertFalse(dtl.supportsBodyReport)
    }

    func testClubSpeedIsNotCalibrated() {
        XCTAssertFalse(ClubSpeedCalculator.producesCalibratedSpeed)
    }
}
