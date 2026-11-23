// MARK: - ClubTrailPostProcessorTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Rate-invariance tests for the club-trail post-process. One synthetic swing is
// sampled at 30, 60, 120 and 240 fps on the same instants; the gate must reject the
// same instants, the inpainter must fill and skip the same gaps, and the trail must
// agree across rates. Nothing here depends on real footage.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("ClubTrailPostProcessor")
struct ClubTrailPostProcessorTests {
    // MARK: - Synthetic swing

    /// Circular arc around a fixed pivot: radius 0.25, 6 rad/s (1.5 norm/s, well under the 30 norm/s gate).
    private static let pivot = CGPoint(x: 0.5, y: 0.4)
    private static let radius: CGFloat = 0.25
    private static let omega: Double = 6.0
    private static let duration: Double = 1.0
    private static let rates: [Double] = [30, 60, 120, 240]

    private static func truePosition(at t: TimeInterval) -> CGPoint {
        let angle = -.pi / 2 + omega * t
        return CGPoint(x: pivot.x + radius * CGFloat(cos(angle)), y: pivot.y + radius * CGFloat(sin(angle)))
    }

    /// Returns the frame instants of a clip at `rate` over `duration`.
    private static func instants(rate: Double) -> [(frame: Int, t: TimeInterval)] {
        (0 ... Int((duration * rate).rounded())).map { ($0, Double($0) / rate) }
    }

    private static func isMultipleOf30Hz(_ t: TimeInterval) -> Bool {
        abs(t * 30 - (t * 30).rounded()) < 1e-6
    }

    private struct Scenario {
        /// Instants (multiples of 1/30 s, present at every rate) replaced by a head too close to the pivot
        var tooCloseAt: [TimeInterval] = []
        /// Instants replaced by a head on the far side of the circle (jump larger than the cap)
        var jumpAt: [TimeInterval] = []
        /// Open intervals with no head detection at all
        var gaps: [ClosedRange<TimeInterval>] = []
        /// Deterministic position jitter amplitude (normalized)
        var jitter: CGFloat = 0
    }

    private static func build(rate: Double, scenario: Scenario)
        -> (observations: [ClubTrailPostProcessor.Observation], targets: [ClubTrailPostProcessor.Target])
    {
        var observations: [ClubTrailPostProcessor.Observation] = []
        var targets: [ClubTrailPostProcessor.Target] = []
        for (frame, t) in instants(rate: rate) {
            if scenario.gaps.contains(where: { $0.lowerBound < t && t < $0.upperBound }) {
                targets.append(.init(frameIndex: frame, timestamp: t, pivot: pivot))
                continue
            }
            var position = truePosition(at: t)
            if scenario.tooCloseAt.contains(where: { abs($0 - t) < 1e-6 }) {
                position = CGPoint(x: pivot.x + 0.02, y: pivot.y)
            } else if scenario.jumpAt.contains(where: { abs($0 - t) < 1e-6 }) {
                let p = truePosition(at: t)
                position = CGPoint(x: 2 * pivot.x - p.x, y: 2 * pivot.y - p.y)
            } else if scenario.jitter > 0 {
                // Deterministic pseudo-noise from the instant, identical across rates at shared instants
                let seed = sin(t * 977.0) * 43758.5453
                let n1 = CGFloat(seed - seed.rounded(.down)) * 2 - 1
                let seed2 = sin(t * 1319.0 + 1) * 43758.5453
                let n2 = CGFloat(seed2 - seed2.rounded(.down)) * 2 - 1
                position = CGPoint(x: position.x + n1 * scenario.jitter, y: position.y + n2 * scenario.jitter)
            }
            observations.append(.init(
                frameIndex: frame,
                timestamp: t,
                position: position,
                confidence: 0.8,
                source: .yolo,
                headBox: CGRect(x: position.x - 0.02, y: position.y - 0.02, width: 0.04, height: 0.04),
                gripCenter: pivot
            ))
        }
        return (observations, targets)
    }

    private static func process(rate: Double, scenario: Scenario, gateEnabled: Bool = true) -> ClubTrailPostProcessor.Result {
        let input = build(rate: rate, scenario: scenario)
        let processor = ClubTrailPostProcessor(
            // Every gate check on, as these rate-invariance tests were written for
            configuration: .init(gateEnabled: gateEnabled, minConfidence: 0.3, gate: .default)
        )
        return processor.process(input.observations, targets: input.targets, frameRate: rate)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    // MARK: - Gate

    @Test("Clean arc passes the gate at every rate")
    func cleanArcAccepted() {
        for rate in Self.rates {
            let result = Self.process(rate: rate, scenario: Scenario())
            #expect(result.rejected.isEmpty, "\(Int(rate)) fps: \(result.rejectionBreakdown)")
            #expect(result.measuredCount == Self.instants(rate: rate).count)
            #expect(result.inpainted == 0)
        }
    }

    @Test("Gate rejects the same instants at 60, 120 and 240 fps; at 30 a jump across the swing is a club's speed")
    func rejectionsAreRateInvariant() {
        let scenario = Scenario(tooCloseAt: [0.2, 0.7], jumpAt: [0.5])
        var rejectedInstantsByRate: [Double: [Int]] = [:]
        for rate in Self.rates.dropFirst() {
            let result = Self.process(rate: rate, scenario: scenario)
            let timestamps = result.rejected.map { Int((Double($0.frameIndex) / rate * 1000).rounded()) }.sorted()
            rejectedInstantsByRate[rate] = timestamps
            #expect(timestamps == [200, 500, 700], "\(Int(rate)) fps rejected \(timestamps) ms: \(result.rejectionBreakdown)")
            #expect(result.rejectionBreakdown == ["tooClose": 2, "displacement": 1], "\(Int(rate)) fps")
        }
        #expect(Set(rejectedInstantsByRate.values).count == 1)
        // Half the picture in one frame is 15 frame heights a second at 30 frames a second: what
        // a driver's head does at the ball. Its distance alone cannot say it is wrong there
        // (`PhysicsConstraintFilter.fastestHead`); the heads too near the hands still go. (With
        // every check on, as here, the direction check then drops the true head after it; the
        // pipeline's gate has that check off.)
        let slow = Self.process(rate: 30, scenario: scenario)
let rejectedAt = Set(slow.rejected.map { Int((Double($0.frameIndex) / 30 * 1000).rounded()) })
        #expect(rejectedAt.isSuperset(of: [200, 700]) && !rejectedAt.contains(500), "\(rejectedAt.sorted()) \(slow.rejectionBreakdown)")
        #expect(slow.rejectionBreakdown["displacement"] == nil && slow.rejectionBreakdown["tooClose"] == 2)
    }

    @Test("A faint head the motion path holds is kept; without that it is under the floor")
    func aFaintHeadTheMotionPathHoldsIsKept() throws {
        let rate = 240.0
        var input = Self.build(rate: rate, scenario: Scenario())
        // One head on the arc as faint as a real head at the top of the backswing from behind
        let place = try #require(input.observations.firstIndex { abs($0.timestamp - 0.6) < 1e-6 })
        let was = input.observations[place]
        input.observations[place] = .init(
            frameIndex: was.frameIndex, timestamp: was.timestamp, position: was.position, confidence: 0.2, source: .yolo,
            headBox: was.headBox, gripCenter: was.gripCenter
        )
        let processor = ClubTrailPostProcessor(configuration: .init(gateEnabled: true, minConfidence: 0.3, gate: .default))
        let dropped = processor.process(input.observations, targets: input.targets, frameRate: rate)
        #expect(dropped.belowConfidenceFloor == 1)
        #expect(dropped.points.first { $0.frameIndex == was.frameIndex }?.isMeasured != true)

        input.observations[place].heldByMotionPath = true
        let kept = processor.process(input.observations, targets: input.targets, frameRate: rate)
        #expect(kept.belowConfidenceFloor == 0)
        let point = try #require(kept.points.first { $0.frameIndex == was.frameIndex })
        // Kept as a measurement, with the detector's own confidence
        #expect(point.isMeasured && abs(point.confidence - 0.2) < 1e-6)
    }

    @Test("A gap beside a faint head the motion path holds is filled; beside one it does not hold, the head goes and the gap with it")
    func aGapBesideAHeldHeadIsFilled() throws {
        let rate = 240.0
        var input = Self.build(rate: rate, scenario: Scenario(gaps: [0.30 ... 0.35]))
        // The heads at either end of the gap are faint
        let ends = input.observations.indices.filter { abs(input.observations[$0].timestamp - 0.30) < 1e-6 || abs(input.observations[$0].timestamp - 0.35) < 1e-6 }
        #expect(ends.count == 2)
        for place in ends {
            let was = input.observations[place]
            input.observations[place] = .init(
                frameIndex: was.frameIndex, timestamp: was.timestamp, position: was.position, confidence: 0.2, source: .yolo,
                headBox: was.headBox, gripCenter: was.gripCenter, heldByMotionPath: true
            )
        }
        let inside = input.targets.map(\.frameIndex)
        #expect(!inside.isEmpty)
        let processor = ClubTrailPostProcessor(configuration: .init(gateEnabled: true, minConfidence: 0.3, gate: .default))
        let held = processor.process(input.observations, targets: input.targets, frameRate: rate)
        let filled = Set(held.points.filter { !$0.isMeasured }.map(\.frameIndex))
        #expect(filled.isSuperset(of: inside), "\(filled.count) of \(inside.count) frames in the gap filled")
        #expect(ends.allSatisfy { place in held.points.first { $0.frameIndex == input.observations[place].frameIndex }?.isMeasured == true })

        // Not held: the two faint heads are under the floor, and no longer measurements
        for place in ends { input.observations[place].heldByMotionPath = nil }
        let dropped = processor.process(input.observations, targets: input.targets, frameRate: rate)
        #expect(dropped.belowConfidenceFloor == 2)
        #expect(ends.allSatisfy { place in dropped.points.first { $0.frameIndex == input.observations[place].frameIndex }?.isMeasured != true })
    }

    @Test("Gate off keeps every observation but still reports rejections")
    func gateOffKeepsOutliers() {
        let scenario = Scenario(tooCloseAt: [0.2], jumpAt: [0.5])
        let result = Self.process(rate: 60, scenario: scenario, gateEnabled: false)
        #expect(result.rejected.count == 2)
        #expect(result.measuredCount == Self.instants(rate: 60).count)
    }

    // MARK: - Inpaint

    @Test("A 100 ms gap is inpainted and a 260 ms gap is left open at every rate")
    func gapPolicyIsRateInvariant() {
        let scenario = Scenario(gaps: [0.30 ... 0.40, 0.60 ... 0.86])
        for rate in Self.rates {
            let input = Self.build(rate: rate, scenario: scenario)
            let result = Self.process(rate: rate, scenario: scenario)
            let shortGapTargets = input.targets.filter { $0.timestamp < 0.5 }.count
            let longGapTargets = input.targets.count - shortGapTargets
            #expect(shortGapTargets > 0 && longGapTargets > 0)
            #expect(result.inpainted == shortGapTargets, "\(Int(rate)) fps inpainted \(result.inpainted), expected \(shortGapTargets)")
            #expect(result.gapsSkipped == 1, "\(Int(rate)) fps")

            let inpaintedPoints = result.points.filter { !$0.isMeasured }
            #expect(inpaintedPoints.allSatisfy { $0.timestamp > 0.3 && $0.timestamp < 0.4 })
            #expect(inpaintedPoints.allSatisfy { $0.source == .interpolated && $0.headBox == nil })
            for point in inpaintedPoints {
                let error = Self.distance(point.position, Self.truePosition(at: point.timestamp))
                #expect(error < 0.01, "\(Int(rate)) fps inpainted point at \(point.timestamp) off by \(error)")
            }
            // Nothing in the long gap
            #expect(!result.points.contains { $0.timestamp > 0.6 && $0.timestamp < 0.86 })
        }
    }

    // MARK: - Trail agreement

    @Test("Trail positions at shared instants agree within 0.005 across rates")
    func trailAgreesAcrossRates() {
        // (No jump across the swing: at 30 frames a second the gate keeps one, see `rejectionsAreRateInvariant`)
        let scenario = Scenario(tooCloseAt: [0.2], gaps: [0.30 ... 0.40])
        let reference = Self.process(rate: 30, scenario: scenario)
        let referenceByMs = Dictionary(uniqueKeysWithValues: reference.points.map { (Int(($0.timestamp * 1000).rounded()), $0.position) })
        for rate in Self.rates.dropFirst() {
            let result = Self.process(rate: rate, scenario: scenario)
            var compared = 0
            for point in result.points where Self.isMultipleOf30Hz(point.timestamp) {
                guard let ref = referenceByMs[Int((point.timestamp * 1000).rounded())] else {
                    Issue.record("\(Int(rate)) fps has a point at \(point.timestamp) that 30 fps lacks")
                    continue
                }
                compared += 1
                let delta = Self.distance(point.position, ref)
                #expect(delta < 0.005, "\(Int(rate)) fps vs 30 fps at \(point.timestamp): Δ=\(delta)")
            }
            #expect(compared == reference.points.count, "\(Int(rate)) fps compared \(compared) of \(reference.points.count)")
        }
    }

    @Test("Measured points keep raw confidence and source; nothing is Kalman-predicted")
    func confidenceAndSourceCarried() {
        let result = Self.process(rate: 120, scenario: Scenario(gaps: [0.30 ... 0.40]))
        let measured = result.points.filter(\.isMeasured)
        #expect(measured.allSatisfy { $0.confidence == 0.8 && $0.source == .yolo && $0.headBox != nil })
        #expect(!result.points.contains { $0.source == .kalmanPredicted })
        // Inpainted confidence decays from the endpoints, never above them
        #expect(result.points.filter { !$0.isMeasured }.allSatisfy { $0.confidence <= 0.8 && $0.confidence > 0 })
        #expect(result.points.map(\.frameIndex) == result.points.map(\.frameIndex).sorted())
    }

    // MARK: - Smoother

    @Test("Dense sampling smooths jitter without shrinking the arc")
    func smootherReducesJitterPreservesRadius() {
        let scenario = Scenario(jitter: 0.004)
        let input = Self.build(rate: 240, scenario: scenario)
        let result = Self.process(rate: 240, scenario: scenario)

        func rmsError(_ positions: [(TimeInterval, CGPoint)]) -> CGFloat {
            let sum = positions.reduce(CGFloat(0)) { acc, p in
                let d = Self.distance(p.1, Self.truePosition(at: p.0))
                return acc + d * d
            }
            return sqrt(sum / CGFloat(positions.count))
        }
        let rawError = rmsError(input.observations.map { ($0.timestamp, $0.position) })
        let smoothedError = rmsError(result.points.map { ($0.timestamp, $0.position) })
        #expect(smoothedError < rawError * 0.7, "raw \(rawError) smoothed \(smoothedError)")

        let meanRadius = result.points.map { Self.distance($0.position, Self.pivot) }.reduce(0, +) / CGFloat(result.points.count)
        #expect(abs(meanRadius - Self.radius) < 0.002, "mean radius \(meanRadius)")
    }

    @Test("Smoother is zero-phase: reversing time reverses the output")
    func smootherIsZeroPhase() {
        let scenario = Scenario(jitter: 0.004)
        let input = Self.build(rate: 240, scenario: scenario)
        let points = input.observations.map {
            ClubTrailPostProcessor.Point(frameIndex: $0.frameIndex, timestamp: $0.timestamp, position: $0.position, confidence: $0.confidence, source: $0.source, headBox: $0.headBox)
        }
        let lastFrame = points.last!.frameIndex
        let reversed = points.reversed().map {
            ClubTrailPostProcessor.Point(frameIndex: lastFrame - $0.frameIndex, timestamp: Self.duration - $0.timestamp, position: $0.position, confidence: $0.confidence, source: $0.source, headBox: $0.headBox)
        }
        let smoother = ConfidenceWeightedTrailSmoother()
        let forward = smoother.smooth(points)
        let backward = smoother.smooth(reversed)
        #expect(forward.count == backward.count)
        for (f, b) in zip(forward, backward.reversed()) {
            #expect(Self.distance(f.position, b.position) < 1e-6, "frame \(f.frameIndex)")
        }
    }

    @Test("Smoother at 30 Hz is close to identity")
    func smootherNearIdentityAtSparseSampling() {
        let input = Self.build(rate: 30, scenario: Scenario())
        let result = Self.process(rate: 30, scenario: Scenario())
        for (obs, point) in zip(input.observations, result.points) {
            #expect(Self.distance(obs.position, point.position) < 0.002)
        }
    }

    @Test("Weighted quadratic through exact samples returns the exact value")
    func quadraticFitExact() {
        // y = 1 + 2τ + 3τ² (τ in ms), weights arbitrary
        let taus = [-0.004, -0.002, 0.0, 0.002, 0.004]
        let values = taus.map { 1 + 2 * ($0 * 1000) + 3 * ($0 * 1000) * ($0 * 1000) }
        let weights = [0.3, 0.9, 1.0, 0.7, 0.2]
        let a = ConfidenceWeightedTrailSmoother.weightedQuadraticAtZero(taus, values, weights)
        #expect(a != nil && abs(a! - 1) < 1e-9)
    }
}
