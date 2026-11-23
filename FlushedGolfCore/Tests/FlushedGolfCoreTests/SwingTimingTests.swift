// MARK: - SwingTimingTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The swing's timing in the saved metrics comes from the swing found from the club, and metrics
// with no body measurements are not judged as if their placeholder zeros were measurements.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Swing timing in the metrics")
struct SwingTimingTests {
    /// IMG_0068 as found on 15 Nov 2026: takeaway f2958, top f3122, impact f3168
    static let swing = SwingFinder.Swing(
        address: CGPoint(x: 0.76, y: 0.62),
        takeaway: .init(frameIndex: 2958, time: 14.06),
        top: .init(frameIndex: 3122, time: 14.84),
        impact: .init(frameIndex: 3168, time: 15.06),
        peakImageSpeed: 10
    )

    @Test("The review window runs from just before the takeaway to the follow-through, inside the clip")
    func reviewWindow() {
        let window = Self.swing.reviewWindow(clipDuration: 24.7)
        #expect(abs(window.lowerBound - 13.56) < 1e-9)
        #expect(abs(window.upperBound - 16.06) < 1e-9)
        // A clip that ends 0.4 s after impact
        #expect(Self.swing.reviewWindow(clipDuration: 15.46).upperBound == 15.46)
        // Length not known yet: not cut off
        #expect(abs(Self.swing.reviewWindow(clipDuration: 0).upperBound - 16.06) < 1e-9)
        // A swing that starts with the clip
        let early = SwingFinder.Swing(
            address: .zero,
            takeaway: .init(frameIndex: 40, time: 0.2),
            top: .init(frameIndex: 200, time: 1.0),
            impact: .init(frameIndex: 250, time: 1.25),
            peakImageSpeed: 10
        )
        #expect(early.reviewWindow(clipDuration: 5).lowerBound == 0)
    }

    @Test("Minimal metrics take their tempo, times and key frames from the found swing")
    func minimalMetricsGetTiming() {
        let minimal = SwingMetrics(phases: SwingPhases(address: 10, top: 20, impact: 30), totalDuration: 0)
        #expect(minimal.tempoRatio == 0)

        let timed = minimal.withSwingTiming(from: Self.swing)
        #expect(abs(timed.backswingDuration - 0.78) < 1e-9)
        #expect(abs(timed.downswingDuration - 0.22) < 1e-9)
        #expect(abs(timed.tempoRatio - Float(0.78 / 0.22)) < 1e-4)
        #expect(timed.phases.address == 2958)
        #expect(timed.phases.top == 3122)
        #expect(timed.phases.impact == 3168)
        #expect(abs(timed.totalDuration - 1.0) < 1e-9)
        // Nothing measured from the body appears out of nowhere
        #expect(!timed.has3DMetrics)
        #expect(timed.hipRotationAtTop == 0)
    }

    @Test("In-between marks from the pose labels are kept only where they are still in order")
    func inBetweenMarks() {
        let labelled = SwingMetrics(
            phases: SwingPhases(
                address: 100, toeUp: 3000, midBackswing: 4000, top: 4500, midDownswing: 3150,
                impact: 4600, followThrough: 3200, finish: 3000
            ),
            totalDuration: 5
        ).withSwingTiming(from: Self.swing)
        #expect(labelled.phases.toeUp == 3000)
        #expect(labelled.phases.midBackswing == nil, "after the found top")
        #expect(labelled.phases.midDownswing == 3150)
        #expect(labelled.phases.followThrough == 3200)
        #expect(labelled.phases.finish == nil, "before the found impact")
        #expect(labelled.totalDuration == 5, "a longer measured duration is kept")
    }

    @Test("The body report is offered only for measured swings not filmed from behind")
    func bodyReportAvailability() {
        let measured = SwingMetrics(
            phases: SwingPhases(address: 0, top: 160, impact: 210),
            totalDuration: 1.2,
            hipRotationAtAddress: 0, hipRotationAtTop: 45, hipRotationAtImpact: 35,
            peakHipRotationalVelocity: 400, peakHipVelocityFrame: 180,
            shoulderRotationAtAddress: 0, shoulderRotationAtTop: 90, shoulderRotationAtImpact: 20,
            peakShoulderRotationalVelocity: 700, peakShoulderVelocityFrame: 190,
            xFactorAtAddress: 0, xFactorAtTop: 45, xFactorStretch: 5, xFactorAtImpact: 15,
            spineTiltAtAddress: 35, spineTiltAtImpact: 35,
            spineSideBendAtAddress: 0, spineSideBendAtImpact: 10,
            swayAtTop: 2, slideAtImpact: 5, hipLiftAtImpact: 1,
            backswingDuration: 0.78, downswingDuration: 0.26,
            hipLeadTime: 0.12, shoulderLeadTime: 0.08,
            kinematicSequenceScore: 85, peakVelocityOrder: [.hips, .torso, .arms, .club],
            has3DMetrics: true
        )
        #expect(measured.supportsBodyReport)
        #expect(!measured.withDTLSuppression().supportsBodyReport, "filmed from behind")
        let none = SwingMetrics(phases: SwingPhases(address: 0, top: 160, impact: 210), totalDuration: 0)
        #expect(!none.supportsBodyReport, "no body measurements")
        // The timing is still there for a from-behind swing
        #expect(measured.withDTLSuppression().withSwingTiming(from: Self.swing).tempoRatio > 3)
    }
}
