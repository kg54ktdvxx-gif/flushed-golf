// MARK: - HandsTrackerTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// `HandsTracker` on a drawn second of swing as the pose gives it from behind: the lead wrist stuck
// on one spot away from the club for half of it, with the higher confidence, and for a few frames
// both wrists there. The hands must stay on the club.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Hands tracker")
struct HandsTrackerTests {
    static let aspect: CGFloat = 0.5625
    static let golfer: CGFloat = 0.3
    /// Where the pose puts the hidden wrist
    static let wrongSpot = CGPoint(x: 0.62, y: 0.52)
    static let stuck = 60 ..< 180
    static let bothWrong = 100 ..< 106

    static func hands(_ frame: Int) -> CGPoint {
        let turn = sin(Double.pi * Double(frame) / 240)
        return CGPoint(x: 0.5 + 0.1 * turn, y: 0.5 - 0.15 * turn)
    }

    static func left(_ frame: Int) -> CGPoint { CGPoint(x: hands(frame).x + 0.008, y: hands(frame).y - 0.004) }
    static func right(_ frame: Int) -> CGPoint { CGPoint(x: hands(frame).x - 0.008, y: hands(frame).y + 0.004) }

    /// The detector is sure of the club at the start and the end, as it is from behind
    static let frames: [HandsTracker.Frame] = (0 ..< 240).map { frame in
        let isStuck = stuck.contains(frame)
        return HandsTracker.Frame(
            index: frame, time: Double(frame) / 240,
            left: isStuck ? wrongSpot : left(frame), leftConfidence: isStuck ? 0.7 : 0.8,
            right: bothWrong.contains(frame) ? CGPoint(x: wrongSpot.x + 0.002, y: wrongSpot.y) : right(frame), rightConfidence: 0.6,
            grip: frame < 70 || frame >= 170 ? hands(frame) : nil
        )
    }

    static func apart(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot((a.x - b.x) * aspect, a.y - b.y) / golfer }

    @Test("The wrist stuck on the wrong spot is dropped and its partner placed beside the real one")
    func keepsTheHandsOnTheClub() throws {
        let tracked = HandsTracker().track(Self.frames, aspect: Self.aspect, golferHeight: Self.golfer)
        for frame in 0 ..< 240 where !Self.bothWrong.contains(frame) {
            let middle = try #require(tracked.wrists[frame]?.middle, "frame \(frame) has no hands")
            #expect(Self.apart(middle, Self.hands(frame)) < 0.02, "frame \(frame): \(Self.apart(middle, Self.hands(frame))) golfer heights off")
        }
        // With both wrists on the wrong spot there are no hands, rather than hands in the wrong place
        for frame in Self.bothWrong { #expect(tracked.wrists[frame] == HandsTracker.Wrists.none) }
        #expect(tracked.summary.frames == 240)
        #expect(tracked.summary.apart == Self.stuck.count - Self.bothWrong.count)
        #expect(tracked.summary.skipped == Self.bothWrong.count)
        #expect(tracked.summary.placed == Self.stuck.count - Self.bothWrong.count)
        #expect(tracked.summary.dropped == Self.stuck.count - Self.bothWrong.count + 2 * Self.bothWrong.count)
    }

    @Test("Without it the hands are half way to the wrong spot (the rule broken on purpose)")
    func theMiddleOfTheWristsIsWrong() throws {
        var anythingAgrees = HandsTracker.Configuration()
        anythingAgrees.agree = 100
        let tracked = HandsTracker(configuration: anythingAgrees).track(Self.frames, aspect: Self.aspect, golferHeight: Self.golfer)
        let middle = try #require(tracked.wrists[120]?.middle)
        #expect(Self.apart(middle, Self.hands(120)) > 0.1)
    }

    @Test("Wrists that agree are left as they are")
    func leavesAgreeingWristsAlone() {
        let faceOn = (0 ..< 240).map { frame in
            HandsTracker.Frame(
                index: frame, time: Double(frame) / 240, left: Self.left(frame), leftConfidence: 0.8, right: Self.right(frame), rightConfidence: 0.7
            )
        }
        let tracked = HandsTracker().track(faceOn, aspect: Self.aspect, golferHeight: Self.golfer)
        #expect(tracked.summary == HandsTracker.Summary(frames: 240, apart: 0, dropped: 0, skipped: 0, placed: 0))
        for frame in faceOn {
            #expect(tracked.wrists[frame.index] == HandsTracker.Wrists(left: frame.left, leftConfidence: 0.8, right: frame.right, rightConfidence: 0.7))
        }
    }

    @Test("A wrist the pose is not confident of is not the hands, and a frame with neither has none")
    func ignoresUnsureWrists() {
        var frames = Self.frames
        frames[10].leftConfidence = 0.1
        frames[11].leftConfidence = 0.1
        frames[11].rightConfidence = 0.2
        let tracked = HandsTracker().track(frames, aspect: Self.aspect, golferHeight: Self.golfer)
        // Frame 10 keeps its right wrist and gets the left placed from its neighbours
        #expect(tracked.wrists[10]?.right == Self.right(10))
        #expect(tracked.wrists[10].flatMap(\.middle).map { Self.apart($0, Self.hands(10)) < 0.02 } == true)
        #expect(tracked.wrists[11] == HandsTracker.Wrists.none)
    }

    @Test("Club-trail observations come back with the hands for wrists")
    func cleansObservations() {
        let observations = Self.frames.map { frame in
            ClubTrailPostProcessor.Observation(
                frameIndex: frame.index, timestamp: frame.time, position: CGPoint(x: 0.4, y: 0.7), confidence: 0.9, source: .yolo,
                headBox: CGRect(x: 0.39, y: 0.69, width: 0.02, height: 0.02), gripCenter: frame.grip,
                leftWrist: frame.left, leftWristConfidence: frame.leftConfidence, rightWrist: frame.right, rightWristConfidence: frame.rightConfidence
            )
        }
        let cleaned = HandsTracker().cleaned(observations, aspect: Self.aspect, golferHeight: Self.golfer)
        #expect(cleaned.count == observations.count)
        let samples = SwingFinder.samples(from: cleaned, minConfidence: 0.3)
        let off = samples.filter { !Self.bothWrong.contains($0.frameIndex) }.filter { sample in
            sample.hands.map { Self.apart($0, Self.hands(sample.frameIndex)) < 0.02 } != true
        }
        #expect(off.isEmpty, "\(off.count) frames off, first \(off.first.map { "\($0.frameIndex): \(String(describing: $0.hands)) for \(Self.hands($0.frameIndex))" } ?? "")")
        // Tracking them again changes nothing
        let again = HandsTracker().cleaned(cleaned, aspect: Self.aspect, golferHeight: Self.golfer)
        #expect(zip(again, cleaned).allSatisfy { $0.leftWrist == $1.leftWrist && $0.rightWrist == $1.rightWrist })
        // With no golfer to measure against they are handed back untouched
        let untouched = HandsTracker().cleaned(observations, aspect: Self.aspect, golferHeight: nil)
        #expect(untouched[120].leftWrist == Self.wrongSpot)
        // What the motion stage said of a head stays with it when its wrists are replaced
        var marked = observations
        marked[120].heldByMotionPath = true
        let kept = HandsTracker().cleaned(marked, aspect: Self.aspect, golferHeight: Self.golfer)
        #expect(kept[120].leftWrist != Self.wrongSpot && kept[120].heldByMotionPath == true && kept[121].heldByMotionPath != true)
    }
}
