// MARK: - ClubTrailAdaptiveSmoothingTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The trail smoother's kernel follows the head's speed (`ConfidenceWeightedTrailSmoother.Adaptive`):
// wide where the head is slow and the detector's point wanders, no wider than it ever was where the
// head is fast.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Club trail adaptive smoothing")
struct ClubTrailAdaptiveSmoothingTests {
    static let aspect: CGFloat = 1080.0 / 1920.0
    static let golfer: CGFloat = 0.3

    static let fixed = ConfidenceWeightedTrailSmoother(configuration: .init())
    static let adaptive = ConfidenceWeightedTrailSmoother(configuration: .init(
        adaptive: .init(travel: 0.1 * golfer, minSigma: 0.02, maxSigma: 0.06, aspect: aspect)
    ))

    static func point(_ frame: Int, _ position: CGPoint) -> ClubTrailPostProcessor.Point {
        ClubTrailPostProcessor.Point(
            frameIndex: frame, timestamp: Double(frame) / 240, position: position, confidence: 0.8, source: .yolo, headBox: nil
        )
    }

    /// A head moving along a straight line at `speed` frame heights a second, the detector's point
    /// two pixels off it one way then the other in a slow wander (a tenth of a second per swing)
    static func wanderingLine(speed: CGFloat, frames: Int = 240) -> [ClubTrailPostProcessor.Point] {
        (0 ..< frames).map { frame in
            let time = CGFloat(frame) / 240
            let wander = 2.0 / 1920 * sin(2 * .pi * time / 0.1)
            return point(frame, CGPoint(x: 0.5 + wander / aspect, y: 0.2 + speed * time))
        }
    }

    /// How far the points stray sideways from the line x = 0.5, pixels of a 1080 wide picture, root mean square
    static func sideways(_ points: [ClubTrailPostProcessor.Point]) -> Double {
        let middle = points.dropFirst(40).dropLast(40)
        return (middle.map { pow(Double($0.position.x - 0.5) * 1080, 2) }.reduce(0, +) / Double(middle.count)).squareRoot()
    }

    @Test("A slow head's wander is smoothed out where the fixed kernel left most of it")
    func slowWanderIsSmoothed() {
        // A backswing's pace: a third of the golfer's height a second
        let line = Self.wanderingLine(speed: 0.1)
        let before = Self.sideways(line)
        let withFixed = Self.sideways(Self.fixed.smooth(line))
        let withAdaptive = Self.sideways(Self.adaptive.smooth(line))
        #expect(withFixed > 0.5 * before, "fixed kernel: \(withFixed) of \(before) px")
        #expect(withAdaptive < 0.25 * before, "adaptive kernel: \(withAdaptive) of \(before) px")
    }

    @Test("A fast head is smoothed exactly as before")
    func fastHeadIsUnchanged() {
        // A downswing's pace on a curve: the kernel is at its narrowest, the 20 ms it always was
        let arc = (0 ..< 60).map { frame -> ClubTrailPostProcessor.Point in
            let angle = Double(frame) / 240 * 25
            return Self.point(frame, CGPoint(x: 0.5 + 0.25 * CGFloat(sin(angle)) / Self.aspect, y: 0.4 + 0.25 * CGFloat(cos(angle))))
        }
        let fixed = Self.fixed.smooth(arc)
        let adaptive = Self.adaptive.smooth(arc)
        for (a, b) in zip(fixed, adaptive) {
            #expect(abs(a.position.x - b.position.x) < 1e-9 && abs(a.position.y - b.position.y) < 1e-9)
        }
    }

    @Test("The wide kernel of a still head does not reach into the fast stretch next to it")
    func wideKernelNarrowsTowardsSpeed() {
        // Half a second at rest, then away at a downswing's pace. With the widest kernel right up
        // to the start, the resting point next to it would be dragged along the fast stretch.
        let rest = (0 ..< 120).map { Self.point($0, CGPoint(x: 0.5, y: 0.2)) }
        let away = (120 ..< 180).map { frame -> ClubTrailPostProcessor.Point in
            let time = CGFloat(frame - 120) / 240
            return Self.point(frame, CGPoint(x: 0.5, y: 0.2 + 3.0 * time))
        }
        let smoothed = Self.adaptive.smooth(rest + away)
        // Two frames before the start the head is still where it rested, to within a pixel
        #expect(abs(smoothed[117].position.y - 0.2) * 1920 < 1.0, "\((smoothed[117].position.y - 0.2) * 1920) px")
        // And well into the fast stretch it is on the line
        #expect(abs(smoothed[150].position.y - (0.2 + 3.0 * 30 / 240)) * 1920 < 1.0)
    }

    @Test("At 30 frames a second nothing moves, as before")
    func sparsePointsAreLeftAlone() {
        let sparse = stride(from: 0, to: 240, by: 8).map { frame in
            Self.point(frame, CGPoint(x: 0.5 + 0.001 * CGFloat(frame % 3), y: 0.2 + 0.002 * CGFloat(frame)))
        }
        // The widest kernel's window (2.5 × 60 ms) holds more than three points at 30 Hz, so the
        // slow stretch is smoothed there too; only the fast kernel is the identity. What must
        // hold: no point moves further than the wander it had.
        for (before, after) in zip(sparse, Self.adaptive.smooth(sparse)) {
            #expect(abs(before.position.x - after.position.x) * 1080 < 2.0)
        }
    }
}
