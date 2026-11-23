// MARK: - SwingCompletionDetectorPoseOnlyTests.swift

// FlushedGolf - pose-only swing completion (live capture)
//
// Live auto-detect gets no per-frame phase: the only phase model that ships is the CNN
// classifier, whose [1, 9] logits the YOLO phase parser rejects, so `detectPhase` throws and
// CameraService used to pass `.midDownswing` for every frame. A phase-gated detector then never
// completes and an auto recording never stops. These tests pin the pose-only behaviour that
// replaces it.

import CoreGraphics
@testable import FlushedGolfCore
import XCTest

@available(iOS 18, macOS 15, *)
final class SwingCompletionDetectorPoseOnlyTests: XCTestCase {
    /// Display space (Y down); hips at 0.55.
    private let hipHeight: CGFloat = 0.55
    private let address = CGPoint(x: 0.50, y: 0.62)
    private let top = CGPoint(x: 0.62, y: 0.30)
    private let impact = CGPoint(x: 0.50, y: 0.64)
    private let finish = CGPoint(x: 0.40, y: 0.28)

    private struct Segment {
        let from: CGPoint
        let to: CGPoint
        let duration: TimeInterval
        let label: String
    }

    /// Address 0.5 s, backswing 0.8 s, top 0.1 s, downswing 0.2 s, follow-through 0.3 s, finish 0.6 s.
    private var fullSwing: [Segment] {
        [
            Segment(from: address, to: address, duration: 0.5, label: "address"),
            Segment(from: address, to: top, duration: 0.8, label: "backswing"),
            Segment(from: top, to: top, duration: 0.1, label: "top"),
            Segment(from: top, to: impact, duration: 0.2, label: "downswing"),
            Segment(from: impact, to: finish, duration: 0.3, label: "followThrough"),
            Segment(from: finish, to: finish, duration: 0.6, label: "finish"),
        ]
    }

    private struct Run {
        var completedAt: TimeInterval?
        var completedDuring: String?
        var finishStart: TimeInterval?
    }

    private func run(
        _ segments: [Segment],
        detector: inout SwingCompletionDetector,
        fps: Double,
        phase: SwingPhase = .address,
        jitter: CGFloat = 0
    ) -> Run {
        var result = Run()
        var time: TimeInterval = 0
        var frame = 0
        for segment in segments {
            if segment.label == "finish" { result.finishStart = time }
            let samples = max(1, Int((segment.duration * fps).rounded()))
            for i in 0 ..< samples {
                let t = Double(i) / Double(samples)
                var point = CGPoint(
                    x: segment.from.x + (segment.to.x - segment.from.x) * t,
                    y: segment.from.y + (segment.to.y - segment.from.y) * t
                )
                // Out-and-back keypoint jitter on every other sample
                if jitter > 0, frame % 2 == 1 { point.x += jitter }
                let update = detector.update(
                    frameIndex: frame,
                    timestamp: time,
                    phase: phase,
                    wristPosition: point,
                    clubPosition: nil,
                    hipHeight: hipHeight
                )
                if update.isComplete, result.completedAt == nil {
                    result.completedAt = time
                    result.completedDuring = segment.label
                }
                time += 1 / fps
                frame += 1
            }
        }
        return result
    }

    func testFullSwingCompletesAtTheFinishAtLiveSampleRates() {
        // CameraService runs pose on every 4th frame: 60 Hz at 240 fps, 30 Hz at 120, 15 Hz at 60.
        for fps in [15.0, 30.0, 60.0] {
            var detector = SwingCompletionDetector(configuration: .poseOnly)
            let outcome = run(fullSwing, detector: &detector, fps: fps)
            XCTAssertEqual(outcome.completedDuring, "finish", "at \(fps) Hz")
            if let completedAt = outcome.completedAt, let finishStart = outcome.finishStart {
                XCTAssertLessThanOrEqual(completedAt - finishStart, 0.3, "completes soon after the finish starts at \(fps) Hz")
            }
        }
    }

    func testTopOfBackswingNeverCompletes() {
        // Hands high and still at the top for a full second, no downswing yet.
        let segments = [
            Segment(from: address, to: address, duration: 0.5, label: "address"),
            Segment(from: address, to: top, duration: 0.8, label: "backswing"),
            Segment(from: top, to: top, duration: 1.0, label: "top"),
        ]
        var detector = SwingCompletionDetector(configuration: .poseOnly)
        let outcome = run(segments, detector: &detector, fps: 60)
        XCTAssertNil(outcome.completedAt)
    }

    func testOutAndBackKeypointJitterIsNotADownswing() {
        // 0.06 jitter on alternate samples is 3.6/s, well above the speed threshold, but it travels nowhere.
        let segments = [
            Segment(from: address, to: address, duration: 0.5, label: "address"),
            Segment(from: address, to: top, duration: 0.8, label: "backswing"),
            Segment(from: top, to: top, duration: 1.0, label: "top"),
        ]
        var detector = SwingCompletionDetector(configuration: .poseOnly)
        let outcome = run(segments, detector: &detector, fps: 60, jitter: 0.06)
        XCTAssertNil(outcome.completedAt)
    }

    func testPhaseArgumentIsIgnoredInPoseOnlyMode() {
        var detector = SwingCompletionDetector(configuration: .poseOnly)
        let outcome = run(fullSwing, detector: &detector, fps: 60, phase: .midDownswing)
        XCTAssertEqual(outcome.completedDuring, "finish")
    }

    func testPhaseGatedDetectorNeverCompletesOnTheOldLiveFallbackPhase() {
        // Documents the bug: live capture passed `.midDownswing` for every frame.
        var detector = SwingCompletionDetector(configuration: .default)
        let outcome = run(fullSwing, detector: &detector, fps: 60, phase: .midDownswing)
        XCTAssertNil(outcome.completedAt)
    }

    func testResetClearsTheDownswing() {
        var detector = SwingCompletionDetector(configuration: .poseOnly)
        _ = run(Array(fullSwing.prefix(5)), detector: &detector, fps: 60)
        detector.reset()
        // After a reset, holding the finish alone must not complete.
        let outcome = run([Segment(from: finish, to: finish, duration: 1.0, label: "finish")], detector: &detector, fps: 60)
        XCTAssertNil(outcome.completedAt)
    }
}
