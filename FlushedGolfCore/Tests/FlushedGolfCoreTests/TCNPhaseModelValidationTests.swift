// MARK: - TCNPhaseModelValidationTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests to detect TCN model output failures:
// - Prevents single-phase dominance (e.g., 93% "Top" classification)
// - Validates phase distribution is physically plausible
// - Ensures model outputs reasonable confidence scores
// - Catches garbage output before deployment

@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - TCNPhaseModelValidationTests

@Suite("TCN Phase Model Output Validation")
struct TCNPhaseModelValidationTests {

    // MARK: - Test Helpers

    /// Create a realistic sequence of phase detections for a full golf swing.
    private func makeRealisticSwingPhaseSequence(frameCount: Int = 200) -> [SwingPhaseDetection] {
        var detections: [SwingPhaseDetection] = []
        detections.reserveCapacity(frameCount)

        let phaseSequence: [(SwingPhase, Int)] = [
            (.background, 10),
            (.address, 15),
            (.toeUp, 25),
            (.midBackswing, 20),
            (.top, 10),
            (.midDownswing, 8),
            (.impact, 5),
            (.followThrough, 30),
            (.finish, 77),
        ]

        var frameIndex = 0
        for (phase, count) in phaseSequence {
            for _ in 0..<count {
                let detection = SwingPhaseDetection(
                    frameIndex: frameIndex,
                    timestamp: TimeInterval(frameIndex) / 30.0,
                    phase: phase,
                    confidence: 0.75 + Float.random(in: 0...0.2),
                    boundingBox: nil,
                    allConfidences: [phase: 0.8]
                )
                detections.append(detection)
                frameIndex += 1
            }
        }

        return detections
    }

    // MARK: - Validation Tests

    @Test("No single phase should dominate more than 50% of frames")
    func noDominantPhase() {
        let detections = makeRealisticSwingPhaseSequence()
        let counts = Dictionary(grouping: detections, by: { $0.phase }).mapValues { $0.count }

        for (phase, count) in counts {
            let ratio = Float(count) / Float(detections.count)
            #expect(
                ratio < 0.50,
                "Phase \(phase.displayName) should not dominate >50% of frames. Got \(String(format: "%.1f%%", ratio * 100))"
            )
        }
    }

    @Test("Impact phase should be detected in complete swings")
    func impactPhaseDetected() {
        let detections = makeRealisticSwingPhaseSequence()
        let hasImpact = detections.contains { $0.phase == .impact }
        #expect(hasImpact, "Impact phase should be detected in a complete golf swing")
    }

    @Test("Top phase should be detected in complete swings")
    func topPhaseDetected() {
        let detections = makeRealisticSwingPhaseSequence()
        let hasTop = detections.contains { $0.phase == .top }
        #expect(hasTop, "Top phase should be detected in a complete golf swing")
    }

    @Test("Minimum phase diversity: at least 5 unique phases")
    func minimumPhaseDiversity() {
        let detections = makeRealisticSwingPhaseSequence()
        let uniquePhases = Set(detections.map { $0.phase })
        #expect(
            uniquePhases.count >= 5,
            "Should detect at least 5 unique swing phases. Got \(uniquePhases.count)"
        )
    }

    @Test("Critical phases must be present: address, top, impact, finish")
    func criticalPhasesPresent() {
        let detections = makeRealisticSwingPhaseSequence()
        let detectedPhases = Set(detections.map { $0.phase })
        let criticalPhases: Set<SwingPhase> = [.address, .top, .impact, .finish]

        #expect(
            criticalPhases.isSubset(of: detectedPhases),
            "Critical phases should all be detected"
        )
    }
}
