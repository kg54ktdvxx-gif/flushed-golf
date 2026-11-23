// MARK: - SwingCompletionDetectorTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for SwingCompletionDetector

import CoreGraphics
@testable import FlushedGolfCore
import XCTest

/// Hands out consecutive frame indices and timestamps at a fixed rate
final class FrameClock {
    struct Sample { let frameIndex: Int; let timestamp: TimeInterval }
    private(set) var frame = 0
    let fps: Double
    init(fps: Double) { self.fps = fps }
    func tick() -> Sample {
        defer { frame += 1 }
        return Sample(frameIndex: frame, timestamp: Double(frame) / fps)
    }
}

extension SwingCompletionDetector {
    mutating func update(at sample: FrameClock.Sample, phase: SwingPhase, wristPosition: CGPoint, clubPosition: CGPoint?, hipHeight: CGFloat) -> Result {
        update(frameIndex: sample.frameIndex, timestamp: sample.timestamp, phase: phase, wristPosition: wristPosition, clubPosition: clubPosition, hipHeight: hipHeight)
    }
}

@available(iOS 18, macOS 15, *)
final class SwingCompletionDetectorTests: XCTestCase {
    // MARK: - Basic Initialization Tests

    func testDefaultInitialization() {
        let detector = SwingCompletionDetector()
        // Should initialize without crashing
        XCTAssertNotNil(detector)
    }

    func testCustomConfiguration() {
        let config = SwingCompletionDetector.Configuration(
            stabilityDuration: 10.0 / 60,
            velocityThreshold: 1.2,
            minWristElevation: 0.1,
            completionPhases: [.finish]
        )
        let detector = SwingCompletionDetector(configuration: config)
        XCTAssertNotNil(detector)
    }

    func testLenientConfiguration() {
        let detector = SwingCompletionDetector(configuration: .lenient)
        XCTAssertNotNil(detector)
    }

    func testStrictConfiguration() {
        let detector = SwingCompletionDetector(configuration: .strict)
        XCTAssertNotNil(detector)
    }

    // MARK: - Swing Detection Tests

    func testNoCompletionDuringAddress() {
        var detector = SwingCompletionDetector()
        let clock = FrameClock(fps: 60)

        // Simulate address phase - should never complete
        for _ in 0 ..< 20 {
            let result = detector.update(
                at: clock.tick(),
                phase: .address,
                wristPosition: CGPoint(x: 0.5, y: 0.6),
                clubPosition: CGPoint(x: 0.5, y: 0.7),
                hipHeight: 0.5
            )
            XCTAssertFalse(result.isComplete, "Should not complete during address phase")
        }
    }

    func testNoCompletionWithoutDownswing() {
        var detector = SwingCompletionDetector()
        let clock = FrameClock(fps: 60)

        // Jump straight to follow through without seeing downswing
        // Should NOT complete because sawDownswing is false
        for _ in 0 ..< 20 {
            let result = detector.update(
                at: clock.tick(),
                phase: .followThrough,
                wristPosition: CGPoint(x: 0.5, y: 0.3), // Elevated
                clubPosition: CGPoint(x: 0.5, y: 0.3),
                hipHeight: 0.5
            )
            XCTAssertFalse(result.isComplete, "Should not complete without seeing downswing first")
        }
    }

    func testCompletionAfterFullSwing() {
        var detector = SwingCompletionDetector(configuration: .init(stabilityDuration: 5.0 / 60))
        let clock = FrameClock(fps: 60)

        // Simulate full swing progression
        let phases: [(SwingPhase, Int)] = [
            (.address, 5),
            (.toeUp, 3),
            (.midBackswing, 3),
            (.top, 2),
            (.midDownswing, 2),
            (.impact, 1),
            (.followThrough, 10)
        ]

        var frameIndex = 0
        var completed = false

        for (phase, count) in phases {
            for _ in 0 ..< count {
                // Simulate wrist height changes through swing
                let wristY: CGFloat = switch phase {
                case .address: 0.6
                case .toeUp, .midBackswing: 0.5
                case .top: 0.3
                case .midDownswing: 0.5
                case .impact: 0.6
                case .followThrough, .finish: 0.35 // Elevated finish
                case .background: 0.6
                }

                let result = detector.update(
                    at: clock.tick(),
                    phase: phase,
                    wristPosition: CGPoint(x: 0.5, y: wristY),
                    clubPosition: CGPoint(x: 0.5, y: wristY + 0.1),
                    hipHeight: 0.55
                )

                if result.isComplete {
                    completed = true
                    break
                }
                frameIndex += 1
            }
            if completed { break }
        }

        XCTAssertTrue(completed, "Should detect completion after full swing")
    }

    func testCompletionRequiresStability() {
        var detector = SwingCompletionDetector(configuration: .init(stabilityDuration: 8.0 / 60))
        let clock = FrameClock(fps: 60)

        // First go through downswing to set sawDownswing = true
        for _ in 0 ..< 3 {
            _ = detector.update(
                at: clock.tick(),
                phase: .midDownswing,
                wristPosition: CGPoint(x: 0.5, y: 0.5),
                clubPosition: CGPoint(x: 0.5, y: 0.6),
                hipHeight: 0.55
            )
        }
        _ = detector.update(
            at: clock.tick(),
            phase: .impact,
            wristPosition: CGPoint(x: 0.5, y: 0.55),
            clubPosition: CGPoint(x: 0.5, y: 0.65),
            hipHeight: 0.55
        )

        // Now in follow through but with movement - should not complete
        var positions = [0.4, 0.38, 0.36, 0.34, 0.32] // Moving wrist
        for (i, y) in positions.enumerated() {
            let result = detector.update(
                at: clock.tick(),
                phase: .followThrough,
                wristPosition: CGPoint(x: 0.5, y: y),
                clubPosition: CGPoint(x: 0.5, y: y + 0.1),
                hipHeight: 0.55
            )
            XCTAssertFalse(result.isComplete, "Should not complete while still moving (frame \(i))")
        }

        // Now stable position for enough frames
        var completed = false
        for i in 0 ..< 15 {
            let result = detector.update(
                at: clock.tick(),
                phase: .followThrough,
                wristPosition: CGPoint(x: 0.5, y: 0.3), // Stable
                clubPosition: CGPoint(x: 0.5, y: 0.4),
                hipHeight: 0.55
            )
            if result.isComplete {
                completed = true
                XCTAssertGreaterThanOrEqual(i, 7, "Should complete after at least 8 stable 60 fps frames (0.133 s)")
                break
            }
        }
        XCTAssertTrue(completed, "Should eventually complete with stable position")
    }

    func testCompletionRequiresElevation() {
        var detector = SwingCompletionDetector(configuration: .init(
            stabilityDuration: 5.0 / 60,
            minWristElevation: 0.1
        ))
        let clock = FrameClock(fps: 60)

        // Go through downswing first
        _ = detector.update(
            at: clock.tick(),
            phase: .midDownswing,
            wristPosition: CGPoint(x: 0.5, y: 0.5),
            clubPosition: nil,
            hipHeight: 0.5
        )
        _ = detector.update(at: clock.tick(), phase: .impact, wristPosition: CGPoint(x: 0.5, y: 0.55), clubPosition: nil, hipHeight: 0.5)

        // Follow through but wrists NOT elevated (below hip)
        for _ in 0 ..< 10 {
            let result = detector.update(
                at: clock.tick(),
                phase: .followThrough,
                wristPosition: CGPoint(x: 0.5, y: 0.6), // Below hip (0.5)
                clubPosition: CGPoint(x: 0.5, y: 0.7),
                hipHeight: 0.5
            )
            XCTAssertFalse(result.isComplete, "Should not complete with wrists below hip")
        }

        // Now elevate wrists - need enough stable frames
        var completed = false
        for i in 0 ..< 15 {
            let result = detector.update(
                at: clock.tick(),
                phase: .followThrough,
                wristPosition: CGPoint(x: 0.5, y: 0.35), // Above hip
                clubPosition: CGPoint(x: 0.5, y: 0.3),
                hipHeight: 0.5
            )
            if result.isComplete {
                completed = true
                break
            }
        }
        XCTAssertTrue(completed, "Should complete with elevated wrists after enough stable frames")
    }

    // MARK: - Velocity Tests

    func testVelocityCalculation() {
        var detector = SwingCompletionDetector()
        let clock = FrameClock(fps: 60)

        // First frame - no velocity yet
        let result1 = detector.update(
            at: clock.tick(),
            phase: .address,
            wristPosition: CGPoint(x: 0.5, y: 0.5),
            clubPosition: CGPoint(x: 0.5, y: 0.6),
            hipHeight: 0.55
        )
        XCTAssertEqual(result1.wristVelocity, 0, "First frame should have zero velocity")

        // Second frame - calculate velocity
        let result2 = detector.update(
            at: clock.tick(),
            phase: .address,
            wristPosition: CGPoint(x: 0.6, y: 0.5), // Moved 0.1 in X
            clubPosition: CGPoint(x: 0.6, y: 0.6),
            hipHeight: 0.55
        )
        XCTAssertEqual(result2.wristVelocity, 6.0, accuracy: 0.001, "0.1 in one 60 fps frame is 6.0 normalized units per second")
    }

    func testHighVelocityPreventsCompletion() {
        var detector = SwingCompletionDetector(configuration: .init(
            stabilityDuration: 3.0 / 60,
            velocityThreshold: 0.6
        ))
        let clock = FrameClock(fps: 60)

        // Go through downswing
        _ = detector.update(
            at: clock.tick(),
            phase: .midDownswing,
            wristPosition: CGPoint(x: 0.5, y: 0.5),
            clubPosition: nil,
            hipHeight: 0.5
        )
        _ = detector.update(at: clock.tick(), phase: .impact, wristPosition: CGPoint(x: 0.5, y: 0.55), clubPosition: nil, hipHeight: 0.5)

        // Follow through with high velocity (moving fast)
        var x: CGFloat = 0.3
        for _ in 0 ..< 10 {
            let result = detector.update(
                at: clock.tick(),
                phase: .followThrough,
                wristPosition: CGPoint(x: x, y: 0.3),
                clubPosition: CGPoint(x: x, y: 0.35),
                hipHeight: 0.5
            )
            XCTAssertFalse(result.isComplete, "Should not complete with high velocity")
            x += 0.05 // 0.05 per 60 fps frame = 3.0/s, far above the 0.6/s threshold
        }
    }

    // MARK: - Reset Tests

    func testReset() {
        var detector = SwingCompletionDetector(configuration: .init(stabilityDuration: 3.0 / 60))
        let clock = FrameClock(fps: 60)

        // Complete a swing
        _ = detector.update(
            at: clock.tick(),
            phase: .midDownswing,
            wristPosition: CGPoint(x: 0.5, y: 0.5),
            clubPosition: nil,
            hipHeight: 0.5
        )
        _ = detector.update(at: clock.tick(), phase: .impact, wristPosition: CGPoint(x: 0.5, y: 0.55), clubPosition: nil, hipHeight: 0.5)

        for _ in 0 ..< 5 {
            _ = detector.update(
                at: clock.tick(),
                phase: .followThrough,
                wristPosition: CGPoint(x: 0.5, y: 0.3),
                clubPosition: nil,
                hipHeight: 0.5
            )
        }

        // Reset
        detector.reset()

        // Should not be complete anymore
        let result = detector.update(
            at: clock.tick(),
            phase: .followThrough,
            wristPosition: CGPoint(x: 0.5, y: 0.3),
            clubPosition: nil,
            hipHeight: 0.5
        )
        XCTAssertFalse(result.isComplete, "Should not be complete after reset")
    }

    // MARK: - Batch Processing Tests

    func testFindCompletionBatch() {
        var detector = SwingCompletionDetector(configuration: .init(stabilityDuration: 3.0 / 60))
        let clock = FrameClock(fps: 60)

        // Create a simulated swing sequence
        let phases: [SwingPhase] = [
            .address, .address, .address,
            .toeUp, .toeUp,
            .midBackswing, .midBackswing,
            .top, .top,
            .midDownswing, .midDownswing,
            .impact,
            .followThrough, .followThrough, .followThrough, .followThrough, .followThrough
        ]

        let wristPositions: [CGPoint] = phases.enumerated().map { _, phase in
            switch phase {
            case .address: CGPoint(x: 0.5, y: 0.6)
            case .toeUp: CGPoint(x: 0.45, y: 0.55)
            case .midBackswing: CGPoint(x: 0.4, y: 0.45)
            case .top: CGPoint(x: 0.35, y: 0.3)
            case .midDownswing: CGPoint(x: 0.45, y: 0.5)
            case .impact: CGPoint(x: 0.5, y: 0.6)
            case .followThrough, .finish: CGPoint(x: 0.55, y: 0.35)
            case .background: CGPoint(x: 0.5, y: 0.6)
            }
        }

        let hipHeights: [CGFloat] = Array(repeating: 0.55, count: phases.count)
        let clubPositions: [CGPoint?] = wristPositions.map { CGPoint(x: $0.x, y: $0.y + 0.1) }

        let completionFrame = detector.findCompletion(
            phases: phases,
            wristPositions: wristPositions,
            clubPositions: clubPositions,
            hipHeights: hipHeights,
            timestamps: phases.indices.map { Double($0) / 60 }
        )

        XCTAssertNotNil(completionFrame, "Should find completion frame")
        if let frame = completionFrame {
            XCTAssertGreaterThan(frame, 11, "Completion should be after impact (frame 11)")
            XCTAssertLessThan(frame, phases.count, "Completion should be within sequence")
        }
    }

    // MARK: - Trim Range Tests

    func testTrimRangeCalculation() {
        let range = SwingCompletionDetector.trimRange(
            completionFrame: 50,
            totalFrames: 100,
            preSwingBuffer: 5,
            postSwingBuffer: 10
        )

        XCTAssertEqual(range.startFrame, 0, "Start should be 0 (or near beginning)")
        XCTAssertEqual(range.endFrame, 60, "End should be completion + buffer")
        XCTAssertEqual(range.frameCount, 61, "Should calculate correct frame count")
    }

    func testTrimRangeClampedToTotal() {
        let range = SwingCompletionDetector.trimRange(
            completionFrame: 95,
            totalFrames: 100,
            preSwingBuffer: 5,
            postSwingBuffer: 10
        )

        XCTAssertEqual(range.endFrame, 99, "End should be clamped to total - 1")
    }

    // MARK: - Edge Cases

    func testCompletionFrameStaysConstant() {
        var detector = SwingCompletionDetector(configuration: .init(stabilityDuration: 3.0 / 60))
        let clock = FrameClock(fps: 60)

        // Complete a swing
        _ = detector.update(
            at: clock.tick(),
            phase: .midDownswing,
            wristPosition: CGPoint(x: 0.5, y: 0.5),
            clubPosition: nil,
            hipHeight: 0.5
        )
        _ = detector.update(at: clock.tick(), phase: .impact, wristPosition: CGPoint(x: 0.5, y: 0.55), clubPosition: nil, hipHeight: 0.5)

        var completionFrame: Int?
        for _ in 0 ..< 10 {
            let result = detector.update(
                at: clock.tick(),
                phase: .followThrough,
                wristPosition: CGPoint(x: 0.5, y: 0.3),
                clubPosition: nil,
                hipHeight: 0.5
            )
            if result.isComplete {
                if completionFrame == nil {
                    completionFrame = result.completionFrame
                } else {
                    XCTAssertEqual(
                        result.completionFrame,
                        completionFrame,
                        "Completion frame should not change once set"
                    )
                }
            }
        }
    }

    func testNoClubPositionFallsBackToWrist() {
        var detector = SwingCompletionDetector()
        let clock = FrameClock(fps: 60)

        // Update without club position
        _ = detector.update(
            at: clock.tick(),
            phase: .address,
            wristPosition: CGPoint(x: 0.5, y: 0.5),
            clubPosition: nil,
            hipHeight: 0.55
        )

        let result = detector.update(
            at: clock.tick(),
            phase: .address,
            wristPosition: CGPoint(x: 0.6, y: 0.5),
            clubPosition: nil, // No club data
            hipHeight: 0.55
        )

        // Club velocity should fall back to wrist velocity
        XCTAssertEqual(
            result.clubVelocity,
            result.wristVelocity,
            "Club velocity should equal wrist velocity when no club data"
        )
    }

    func testFinishPhaseAlsoTriggersCompletion() {
        var detector = SwingCompletionDetector(configuration: .init(
            stabilityDuration: 3.0 / 60,
            completionPhases: [.followThrough, .finish]
        ))
        let clock = FrameClock(fps: 60)

        // Go through downswing
        _ = detector.update(
            at: clock.tick(),
            phase: .midDownswing,
            wristPosition: CGPoint(x: 0.5, y: 0.5),
            clubPosition: nil,
            hipHeight: 0.5
        )
        _ = detector.update(at: clock.tick(), phase: .impact, wristPosition: CGPoint(x: 0.5, y: 0.55), clubPosition: nil, hipHeight: 0.5)

        // Use finish phase instead of followThrough
        var completed = false
        for _ in 0 ..< 5 {
            let result = detector.update(
                at: clock.tick(),
                phase: .finish,
                wristPosition: CGPoint(x: 0.5, y: 0.3),
                clubPosition: nil,
                hipHeight: 0.5
            )
            if result.isComplete {
                completed = true
                break
            }
        }

        XCTAssertTrue(completed, "Finish phase should also trigger completion")
    }

    // MARK: - Debug Description Tests

    func testDebugDescriptionComplete() {
        let result = SwingCompletionDetector.Result(
            isComplete: true,
            completionFrame: 50,
            completionTimestamp: 50.0 / 60,
            stabilityDuration: 8.0 / 60,
            wristVelocity: 0.3,
            clubVelocity: 0.48,
            wristsElevated: true,
            inCompletionPhase: true
        )

        XCTAssertTrue(result.debugDescription.contains("COMPLETE"))
        XCTAssertTrue(result.debugDescription.contains("50"))
    }

    func testDebugDescriptionInProgress() {
        let result = SwingCompletionDetector.Result(
            isComplete: false,
            completionFrame: nil,
            completionTimestamp: nil,
            stabilityDuration: 3.0 / 60,
            wristVelocity: 1.2,
            clubVelocity: 1.5,
            wristsElevated: true,
            inCompletionPhase: true
        )

        XCTAssertTrue(result.debugDescription.contains("stability=0.050 s"))
        XCTAssertTrue(result.debugDescription.contains("phase=YES"))
        XCTAssertTrue(result.debugDescription.contains("elevated=YES"))
    }
}
