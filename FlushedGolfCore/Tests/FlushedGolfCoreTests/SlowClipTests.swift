// MARK: - SlowClipTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Clips below slow motion (24 to 120 frames a second): the swing is found from samples far apart,
// the top from the hands on every frame, gaps face on are filled on the club's arc, and the gate
// and the smoother allow for how far a head goes between two frames.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Clips below slow motion")
struct SlowClipTests {
    typealias Arc = SwingFinderTwoCameraTests.Arc
    static let aspect = SwingFinderTwoCameraTests.aspect

    /// The drawn swing as a clip at `240 / step` frames a second would hold it
    static func samples(every step: Int, losing lost: [ClosedRange<TimeInterval>] = [], arc: Arc = Arc()) -> [SwingFinder.Sample] {
        arc.samples(losing: lost).filter { $0.frameIndex % step == 0 }
            .map { SwingFinder.Sample(frameIndex: $0.frameIndex / step, time: $0.time, position: $0.position) }
    }

    /// Hands still at address, rising with the club and coming back down with it
    static func hands(_ time: TimeInterval, arc: Arc = Arc()) -> CGPoint {
        CGPoint(x: 0.45, y: 0.5 - 0.2 * CGFloat(min(1, abs(arc.angle(at: time)) / Arc.turn)))
    }

    // MARK: - Finding the swing

    @Test("A swing filmed at 120, 60, 30 and 24 frames a second is found, impact within a frame", arguments: [2, 4, 8, 10])
    func foundAtEveryRate(step: Int) throws {
        let swing = try #require(SwingFinder().findMainSwing(in: Self.samples(every: step), aspect: Self.aspect))
        let frame = Double(step) / 240
        #expect(abs(swing.impact.time - Arc.impact) <= frame, "impact \(swing.impact.time) at 1 in \(step)")
        #expect(swing.takeaway.time < swing.top.time && swing.top.time < swing.impact.time)
        #expect(abs(swing.takeaway.time - 1.0) < 0.2, "takeaway \(swing.takeaway.time)")
    }

    @Test("The head's closest spacing is read off the samples, whatever stretches are missing")
    func spacing() {
        let times = Self.samples(every: 10, losing: [1.2 ... 1.6]).map(\.time)
        #expect(abs(SwingFinder.finestSpacing(times) - 10.0 / 240) < 1e-6)
        #expect(abs(SwingFinder.finestSpacing(Arc().samples().map(\.time)) - 1.0 / 240) < 1e-6)
    }

    @Test("With the head hidden around the top, the hands on every frame still give the top", arguments: [8, 10])
    func topFromHandsOnEveryFrame(step: Int) throws {
        // From behind: no head from a third of the way back until the club is nearly at the ball
        let hidden: ClosedRange<TimeInterval> = 1.3 ... 2.1
        let samples = Self.samples(every: step, losing: [hidden])
            .map { SwingFinder.Sample(frameIndex: $0.frameIndex, time: $0.time, position: $0.position, hands: Self.hands($0.time)) }
        let everyFrame = stride(from: 0, through: 624, by: step).map { frame in
            SwingFinder.HandsSample(time: Double(frame) / 240, position: Self.hands(Double(frame) / 240))
        }
        let swing = try #require(SwingFinder().findMainSwing(in: samples, aspect: Self.aspect, hands: everyFrame))
        // The hands are at their highest from 1.95 s, a flat-topped curve
        #expect(abs(swing.top.time - 1.95) < 0.08, "top \(swing.top.time)")
        // Breaking the rule: with only the hands the head's frames carry, there is no swing, or
        // its top is somewhere in the downswing
        let without = SwingFinder().findMainSwing(in: samples, aspect: Self.aspect)
        #expect(without == nil || abs((without?.top.time ?? 0) - 1.95) > 0.2, "top without: \(without?.top.time ?? -1)")
    }

    @Test("At 60 frames a second with the two frames at the ball missing, impact is read between its neighbours")
    func impactAcrossTwoMissingFrames() throws {
        // Frames at 2.1833 and 2.2 s lost: the head's line runs from 2.1667 to 2.2167 s
        let swing = try #require(SwingFinder().findMainSwing(in: Self.samples(every: 4, losing: [2.175 ... 2.205]), aspect: Self.aspect))
        #expect(abs(swing.impact.time - Arc.impact) < 0.012, "impact \(swing.impact.time)")
    }

    @Test("Hands at their highest a moment before the head is back at the ball are not a swing")
    func tooShortADownswing() {
        // The club taken back and returned, the hands still rising until 60 ms before it lands
        let late = Arc.impact - 0.06
        func rising(_ time: TimeInterval) -> CGPoint { CGPoint(x: 0.45, y: 0.5 - 0.2 * CGFloat(max(0, min(1, (time - 1.0) / (late - 1.0)))) + (time > late ? 0.5 * CGFloat(time - late) : 0)) }
        let samples = Arc().samples().map { SwingFinder.Sample(frameIndex: $0.frameIndex, time: $0.time, position: $0.position, hands: rising($0.time)) }
        #expect(SwingFinder().findMainSwing(in: samples, aspect: Self.aspect) == nil)
        // Breaking the rule: with no least time from the top to the ball it is called a swing
        var lax = SwingFinder.Configuration()
        lax.minDownswing = 0
        let found = SwingFinder(configuration: lax).findMainSwing(in: samples, aspect: Self.aspect)
        #expect(found.map { $0.impact.time - $0.top.time < 0.1 } == true, "\(String(describing: found?.top.time))")
    }

    // MARK: - Settings by frame rate

    @Test("The motion stage works on a 240ths timeline: a slow clip has a frame on every nth place")
    func motionSettings() {
        typealias Settings = MotionHeadFinder.Configuration
        #expect([240, 239.76, 120, 60, 30, 24].map { Settings.forFrameRate($0).frameStep } == [1, 1, 2, 4, 8, 10])
        let slowMotion = Settings.forFrameRate(240)
        #expect(slowMotion.spacings == Settings().spacings && slowMotion.minShaft == 0)
        #expect(slowMotion.movingSkip == slowMotion.maxSkip && slowMotion.restingSkip == slowMotion.slowSkip)
        for rate in [60.0, 30, 24] {
            let slow = Settings.forFrameRate(rate)
            // A head must have a shaft, and the path may pass over one whole frame of the clip
            #expect(slow.minShaft == Settings.slowClipMinShaft)
            #expect(slow.movingSkip >= 2 * slow.frameStep - 1 && slow.restingSkip >= 3 * slow.frameStep)
            #expect(slow.anchorGap >= slow.frameStep)
            #expect(slow.spacings == slow.spacings.sorted() && Set(slow.spacings).count == slow.spacings.count && (slow.spacings.first ?? 0) >= 1)
        }
        #expect(Settings.forFrameRate(120).minShaft == 0)
    }

    @Test("Analysed frames are kept the same time apart at any frame rate")
    func framesPassedOver() {
        typealias Pipeline = SwingAnalysisPipeline
        func skips(_ rate: Double) -> [Int] {
            [Pipeline.windowSlowInterval, Pipeline.windowRestInterval, Pipeline.outsideWindowInterval].map { Pipeline.skip(every: $0, frameRate: rate) }
        }
        #expect(skips(240) == [Pipeline.defaultWindowFrameSkip, Pipeline.defaultWindowRestSkip, Pipeline.defaultOutsideWindowFrameSkip])
        #expect(skips(120) == [0, 1, 15])
        #expect(skips(60) == [0, 0, 7])
        #expect(skips(30) == [0, 0, 3])
        #expect(skips(24) == [0, 0, 2])
    }

    // MARK: - Filling a gap on the arc

    /// A club turning steadily about hands that drift across the picture, at 24 frames a second
    static let radius = 0.2
    static func handsAt(_ frame: Int) -> CGPoint { CGPoint(x: 0.4 + 0.02 * CGFloat(frame), y: 0.5) }
    static func head(_ frame: Int, turn: Double) -> CGPoint {
        let angle = -2.0 + turn * Double(frame)
        let hands = handsAt(frame)
        return CGPoint(x: hands.x + CGFloat(radius * cos(angle)) / aspect, y: hands.y + CGFloat(radius * sin(angle)))
    }

    static func detection(_ frame: Int, turn: Double, at position: CGPoint? = nil, spacing: Double = 10.0 / 240) -> TemporalClubInterpolator.Detection {
        TemporalClubInterpolator.Detection(
            frameIndex: frame, timestamp: Double(frame) * spacing, position: position ?? head(frame, turn: turn), confidence: 0.8,
            isInterpolated: position != nil, pivot: handsAt(frame)
        )
    }

    static func apart(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double((a.x - b.x) * aspect), Double(a.y - b.y)) }

    @Test("A missing frame is put on the arc about the hands, where a straight line cuts inside it")
    func fillsOnTheArc() throws {
        let turn = 1.0 // radians a frame: a downswing at 24 frames a second
        let known = [0, 1, 2, 4, 5].map { Self.detection($0, turn: turn) }
        let chord = CGPoint(x: (Self.head(2, turn: turn).x + Self.head(4, turn: turn).x) / 2, y: (Self.head(2, turn: turn).y + Self.head(4, turn: turn).y) / 2)
        let filled = [Self.detection(3, turn: turn, at: chord)]
        let placed = ClubTrailPostProcessor.onArc(filled: filled, accepted: known, pivots: [3: Self.handsAt(3)], aspect: Self.aspect)
        let found = try #require(placed[3])
        #expect(Self.apart(found, Self.head(3, turn: turn)) < 0.002, "\(Self.apart(found, Self.head(3, turn: turn))) from the head")
        #expect(Self.apart(chord, Self.head(3, turn: turn)) > 0.05, "the straight line was \(Self.apart(chord, Self.head(3, turn: turn))) out")
    }

    @Test("Across a gap of more than half a turn the club goes the way it was turning")
    func goesTheLongWayRound() throws {
        let turn = 1.3 // two frames missing: 3.9 radians across the gap, 2.4 the short way back
        let known = [0, 1, 2, 5, 6, 7].map { Self.detection($0, turn: turn) }
        let filled = [3, 4].map { Self.detection($0, turn: turn, at: .zero) }
        let placed = ClubTrailPostProcessor.onArc(filled: filled, accepted: known, pivots: [3: Self.handsAt(3), 4: Self.handsAt(4)], aspect: Self.aspect)
        for frame in [3, 4] {
            let found = try #require(placed[frame])
            #expect(Self.apart(found, Self.head(frame, turn: turn)) < 0.002, "frame \(frame): \(Self.apart(found, Self.head(frame, turn: turn)))")
        }
    }

    @Test("Nothing is moved on a slow-motion clip, without the hands, or unless the camera is face on")
    func leavesTheRestAlone() {
        let turn = 0.1
        // 240 frames a second: the filler's own curve is good enough
        let dense = [0, 1, 2, 4, 5].map { Self.detection($0, turn: turn, spacing: 1.0 / 240) }
        let filledDense = [Self.detection(3, turn: turn, at: .zero, spacing: 1.0 / 240)]
        #expect(ClubTrailPostProcessor.onArc(filled: filledDense, accepted: dense, pivots: [3: Self.handsAt(3)], aspect: Self.aspect).isEmpty)
        // No hands on the missing frame
        let known = [0, 1, 2, 4, 5].map { Self.detection($0, turn: turn) }
        let filled = [Self.detection(3, turn: turn, at: .zero)]
        #expect(ClubTrailPostProcessor.onArc(filled: filled, accepted: known, pivots: [3: nil], aspect: Self.aspect).isEmpty)
        #expect(ClubTrailPostProcessor.onArc(filled: filled, accepted: known, pivots: [:], aspect: Self.aspect).isEmpty)
        // From behind the club passes the hands in the picture: the arc is for face on only
        #expect(!ClubTrailPostProcessor.Configuration.standard(minConfidence: 0.3).fillsOnArc)
        #expect(ClubTrailPostProcessor.Configuration.standard(minConfidence: 0.3, faceOn: true).fillsOnArc)
    }

    // MARK: - The gate and the smoother

    /// A head going round the hands a third of a turn between frames
    static func fastHeads(spacing: Double) -> [PhysicsConstraintFilter.Detection] {
        (0 ..< 8).map { frame in
            let angle = 2.1 * Double(frame)
            return PhysicsConstraintFilter.Detection(
                frameIndex: frame, timestamp: Double(frame) * spacing,
                clubHeadCenter: CGPoint(x: 0.5 + 0.25 * cos(angle), y: 0.5 + 0.25 * sin(angle)), confidence: 0.9,
                gripCenter: nil,
                leftWrist: CGPoint(x: 0.5, y: 0.5), leftWristConfidence: 0.9,
                rightWrist: CGPoint(x: 0.5, y: 0.5), rightWristConfidence: 0.9,
                shoulderMidX: nil, phase: nil, isSynthesised: false
            )
        }
    }

    @Test("The gate lets a head go as far between two frames as a club can in that time")
    func gateAllowsForTheSpacing() {
        let gate = PhysicsConstraintFilter(configuration: .viewIndependent)
        // 0.43 of the picture between frames: a downswing at 24 frames a second
        #expect(gate.filter(Self.fastHeads(spacing: 10.0 / 240)).acceptedCount == 8)
        // Breaking the rule: the same jumps a 240th apart are no club
        #expect(gate.filter(Self.fastHeads(spacing: 1.0 / 240)).acceptedCount < 8)
    }

    @Test("A fast path of far-apart points is not smoothed flat")
    func smootherReadsSpeedFromTheNearestPoint() {
        let configuration = ClubTrailPostProcessor.Configuration.standard(minConfidence: 0.3, aspect: Self.aspect, golferHeight: 0.5)
        // A third of a circle a frame at 24 frames a second
        let points = (0 ..< 9).map { frame -> ClubTrailPostProcessor.Point in
            let angle = 1.0 * Double(frame)
            return ClubTrailPostProcessor.Point(
                frameIndex: frame, timestamp: Double(frame) * 10 / 240,
                position: CGPoint(x: 0.5 + CGFloat(0.2 * cos(angle)) / Self.aspect, y: 0.5 + CGFloat(0.2 * sin(angle))),
                confidence: 0.8, source: .yolo, headBox: nil
            )
        }
        func moved(_ smoother: ConfidenceWeightedTrailSmoother) -> Double {
            zip(points, smoother.smooth(points)).dropFirst().dropLast().map { Self.apart($0.position, $1.position) }.max() ?? 0
        }
        // The kernel still reaches the neighbours a frame away and draws the point a little
        // inside the arc (0.019 here). On the two-camera cut-outs at 60, 30 and 24 frames a
        // second the measured points were as near the 240 line after smoothing as before or
        // nearer (medians 2.3–5.2 px after, 3.0–7.1 before, 16 Nov 2026), so it is left so.
        #expect(moved(ConfidenceWeightedTrailSmoother(configuration: configuration.smooth)) < 0.025)
        // Breaking the rule: with no neighbour near enough to give a speed, the head reads as at
        // rest and the widest kernel flattens the arc
        var blind = configuration.smooth
        blind.adaptive?.nearestNeighbour = 0
        #expect(moved(ConfidenceWeightedTrailSmoother(configuration: blind)) > 0.1)
    }

    // MARK: - The club's length from few frames

    @Test("The club's length is read from a backswing of two dozen frames")
    func clubLengthFromFewFrames() throws {
        typealias Reach = ClubTrailPostProcessor.Reach
        let reach = Reach(golferHeight: ClubTrailReachTests.golfer, aspect: ClubTrailReachTests.aspect)
        // 24 frames a second: a one-second backswing, the head found on 16 of its 24 frames
        let backswing = (0 ..< 24).filter { $0 % 3 != 2 }.map { ClubTrailReachTests.observation(frame: 240 + 10 * $0, reach: 0.8) }
        let length = try #require(reach.clubLength(backswing, backswing: 1.0 ... 2.0))
        #expect(abs(length - 0.8) < 0.01)
        // and at address from half a second of them
        let address = (0 ..< 13).map { ClubTrailReachTests.observation(frame: 100 + 10 * $0, reach: 0.7) }
        let atAddress = try #require(reach.addressLength(address, takeaway: 1.0))
        #expect(abs(atAddress - 0.7) < 0.01)
        // Too few to trust
        #expect(reach.clubLength(Array(backswing.prefix(4)), backswing: 1.0 ... 2.0) == nil)
        #expect(reach.addressLength(Array(address.suffix(3)), takeaway: 1.0) == nil)
    }

    // MARK: - Impact from the sound

    @Test("On a slow clip the sound's impact may be a frame further from the picture's")
    func soundAllowsAFrame() {
        let strike = StrikeSound()
        let travel = 0.01
        // A click that puts impact 30 ms before the picture's: outside the 12 ms allowed
        let onset = 2.0 - 0.03 + travel - strike.configuration.leadOverPicture
        #expect(strike.impact(onset: onset, bySight: 2.0, travel: travel) == nil)
        // The picture's impact at 24 frames a second is read off a line between frames 42 ms apart
        let allowed = strike.impact(onset: onset, bySight: 2.0, travel: travel, slack: 1.0 / 24)
        #expect(allowed.map { abs($0 - 1.97) < 1e-9 } == true)
        // and no further than that
        #expect(strike.impact(onset: onset - 0.05, bySight: 2.0, travel: travel, slack: 1.0 / 24) == nil)
    }

    // MARK: - The golfer's body

    @Test("How far a place is from a limb: from the line between its ends, or from the nearer end")
    func distanceFromALimb() {
        let from = CGPoint(x: 10, y: 20), to = CGPoint(x: 50, y: 20)
        #expect(abs(MotionHeadStage.distance(CGPoint(x: 30, y: 26), toSegment: from, to) - 6) < 1e-9)
        #expect(abs(MotionHeadStage.distance(CGPoint(x: 53, y: 24), toSegment: from, to) - 5) < 1e-9)
        #expect(abs(MotionHeadStage.distance(CGPoint(x: 13, y: 24), toSegment: from, from) - 5) < 1e-9)
        #expect(SwingAnalysisPipeline.limbs(of: nil, golferHeight: 0.5, aspect: Self.aspect).isEmpty)
    }
}
