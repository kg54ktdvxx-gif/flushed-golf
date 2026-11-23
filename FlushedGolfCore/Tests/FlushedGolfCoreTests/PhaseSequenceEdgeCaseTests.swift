// MARK: - PhaseSequenceEdgeCaseTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Tests degenerate phase detection inputs that could crash or produce
// nonsensical results. Covers all-background, single-phase, reversed,
// empty, and zero-confidence sequences.

@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - Helpers

private func makePhaseDetection(
    frameIndex: Int,
    phase: SwingPhase,
    confidence: Float = 0.9
) -> SwingPhaseDetection {
    SwingPhaseDetection(
        frameIndex: frameIndex,
        timestamp: TimeInterval(frameIndex) * 0.033,
        phase: phase,
        confidence: confidence,
        boundingBox: nil,
        allConfidences: [phase: confidence]
    )
}

private func makeSequence(
    phases: [(SwingPhase, Int)] // (phase, count)
) -> [SwingPhaseDetection] {
    var detections: [SwingPhaseDetection] = []
    var frameIndex = 0
    for (phase, count) in phases {
        for _ in 0 ..< count {
            detections.append(makePhaseDetection(frameIndex: frameIndex, phase: phase))
            frameIndex += 1
        }
    }
    return detections
}

// MARK: - State Machine Edge Cases

@Suite("SwingPhaseStateMachine Edge Cases")
struct SwingPhaseStateMachineEdgeCaseTests {
    @Test("All background frames produces invalid sequence")
    func allBackgroundFrames() {
        let detections = (0 ..< 60).map { i in
            makePhaseDetection(frameIndex: i, phase: .background)
        }

        let result = SwingPhaseStateMachine.validate(detections)

        #expect(!result.isValid, "All-background sequence should be invalid")
        #expect(!result.hasAllKeyPhases, "Should not have key phases")
        #expect(result.missingKeyPhases.contains(.address), "Should be missing address")
        #expect(result.missingKeyPhases.contains(.impact), "Should be missing impact")
    }

    @Test("Single phase only produces invalid sequence")
    func singlePhaseOnly() {
        let detections = (0 ..< 60).map { i in
            makePhaseDetection(frameIndex: i, phase: .address)
        }

        let result = SwingPhaseStateMachine.validate(detections)

        #expect(!result.isValid, "Single-phase sequence should be invalid (missing top/impact)")
        #expect(result.missingKeyPhases.contains(.top) || result.missingKeyPhases.contains(.impact),
                "Should be missing top or impact")
    }

    @Test("Two phases only (address + top, no impact) is invalid")
    func twoPhasesMissingImpact() {
        let detections = makeSequence(phases: [
            (.address, 30),
            (.top, 30),
        ])

        let result = SwingPhaseStateMachine.validate(detections)

        #expect(!result.isValid, "Missing impact should be invalid")
    }

    @Test("Reversed sequence (finish→address) is invalid")
    func reversedSequence() {
        let reversedPhases: [SwingPhase] = [
            .finish, .followThrough, .impact, .midDownswing, .top, .midBackswing, .toeUp, .address,
        ]
        let detections = reversedPhases.enumerated().map { i, phase in
            makePhaseDetection(frameIndex: i, phase: phase)
        }

        let result = SwingPhaseStateMachine.validate(detections)

        #expect(!result.isValid, "Reversed sequence should be invalid")
        #expect(result.invalidTransitions > 0, "Should have invalid transitions")
    }

    @Test("Minimal valid sequence: address→top→impact")
    func minimalValidSequence() {
        let detections = makeSequence(phases: [
            (.address, 20),
            (.top, 20),
            (.impact, 20),
        ])

        let result = SwingPhaseStateMachine.validate(detections)

        // This should be valid — has all 3 key phases in correct order
        #expect(result.hasAllKeyPhases,
                "address→top→impact sequence should have all key phases")
        #expect(result.validTransitions >= 2,
                "address→top→impact should have at least 2 valid transitions")
    }

    @Test("Zero confidence on all detections does not crash")
    func zeroConfidenceSequence() {
        let detections = makeSequence(phases: [
            (.address, 20),
            (.top, 20),
            (.impact, 20),
        ]).map { detection in
            makePhaseDetection(
                frameIndex: detection.frameIndex,
                phase: detection.phase,
                confidence: 0.0
            )
        }

        // Should not crash, even though all detections are below minimumConfidence
        let result = SwingPhaseStateMachine.validate(detections)
        // All will be ignored due to low confidence
        #expect(result.validTransitions == 0 || !result.isValid,
                "Zero-confidence detections should be ignored or produce invalid result")
    }

    @Test("Empty detections array produces safe result")
    func emptyDetections() {
        let result = SwingPhaseStateMachine.validate([])

        // Should not crash
        #expect(!result.isValid, "Empty sequence should be invalid")
        #expect(result.validTransitions == 0)
    }
}
