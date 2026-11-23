// MARK: - ClubTrailReachTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// A club head cannot be further from the hands than the club is long. The trail stage measures that
// from the wrists the body pose found, in golfer heights (`ClubTrailPostProcessor.Reach`).

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Club trail reach")
struct ClubTrailReachTests {
    static let aspect: CGFloat = 1080.0 / 1920.0
    /// The golfer of the far face-on setups of 15 Nov 2026: a fifth of the picture tall
    static let golfer: CGFloat = 0.2
    static let hands = CGPoint(x: 0.5, y: 0.5)

    /// A still head `reach` golfer heights straight above the hands
    static func observation(frame: Int, reach: CGFloat, wrists: Bool = true, grip: CGPoint? = nil) -> ClubTrailPostProcessor.Observation {
        let position = CGPoint(x: hands.x, y: hands.y - reach * golfer)
        return ClubTrailPostProcessor.Observation(
            frameIndex: frame,
            timestamp: Double(frame) / 240,
            position: position,
            confidence: 0.8,
            source: .yolo,
            headBox: CGRect(x: position.x - 0.01, y: position.y - 0.01, width: 0.02, height: 0.02),
            gripCenter: grip,
            leftWrist: wrists ? CGPoint(x: hands.x - 0.005, y: hands.y) : nil,
            leftWristConfidence: wrists ? 0.8 : 0,
            rightWrist: wrists ? CGPoint(x: hands.x + 0.005, y: hands.y) : nil,
            rightWristConfidence: wrists ? 0.8 : 0
        )
    }

    static func process(_ observations: [ClubTrailPostProcessor.Observation], golferHeight: CGFloat?) -> ClubTrailPostProcessor.Result {
        ClubTrailPostProcessor(configuration: .standard(minConfidence: 0.3, aspect: aspect, golferHeight: golferHeight))
            .process(observations, targets: [], frameRate: 240)
    }

    @Test("Reach is measured in golfer heights, across the picture as well as up it")
    func reachOfOneHead() throws {
        let reach = ClubTrailPostProcessor.Reach(golferHeight: Self.golfer, aspect: Self.aspect)
        #expect(abs(try #require(reach.reach(of: Self.observation(frame: 0, reach: 0.9))) - 0.9) < 0.001)
        // The same distance sideways is further in picture widths
        let sideways = ClubTrailPostProcessor.Observation(
            frameIndex: 0, timestamp: 0,
            position: CGPoint(x: Self.hands.x + 0.9 * Self.golfer / Self.aspect, y: Self.hands.y),
            confidence: 0.8, source: .yolo, headBox: .zero,
            leftWrist: Self.hands, leftWristConfidence: 0.8
        )
        #expect(abs(try #require(reach.reach(of: sideways)) - 0.9) < 0.001)
        #expect(reach.reach(of: Self.observation(frame: 0, reach: 0.9, wrists: false)) == nil)
    }

    @Test("A head on something behind the golfer is dropped; the club's own heads are kept")
    func dropsWhatAClubCannotReach() {
        // A club about 0.9 golfer heights long, and three frames on a pole 1.6 away
        let club = (0 ..< 20).map { Self.observation(frame: $0, reach: 0.9) }
        let pole = (20 ..< 23).map { Self.observation(frame: $0, reach: 1.6) }
        let result = Self.process(club + pole, golferHeight: Self.golfer)
        #expect(result.beyondReachFrames == [20, 21, 22])
        #expect(result.points.filter(\.isMeasured).map(\.frameIndex) == Array(0 ..< 20))
    }

    @Test("The detector's own grip point does not vouch for a head beyond reach")
    func gripDoesNotVouchForItself() {
        // The gate's club-length check measures from the grip the detector reports with the head.
        // On the pole both were on the pole, a club's length apart.
        let club = (0 ..< 20).map { Self.observation(frame: $0, reach: 0.9) }
        let pole = (20 ..< 23).map {
            Self.observation(frame: $0, reach: 1.6, grip: CGPoint(x: Self.hands.x, y: Self.hands.y - 1.0 * Self.golfer))
        }
        #expect(Self.process(club + pole, golferHeight: Self.golfer).beyondReachFrames == [20, 21, 22])
    }

    // MARK: - The limit from the swing's own club

    /// A backswing of `count` sure heads `clubLength` golfer heights from the hands
    static func backswing(clubLength: CGFloat, count: Int = 60) -> [ClubTrailPostProcessor.Observation] {
        (0 ..< count).map { observation(frame: $0, reach: clubLength) }
    }

    @Test("The limit is 1.2 times the longest the club read on the way back")
    func limitFromTheClub() {
        let reach = ClubTrailPostProcessor.Reach(golferHeight: Self.golfer, aspect: Self.aspect)
        let wedge = reach.measuring(Self.backswing(clubLength: 0.75), backswing: 0 ... 1)
        #expect(abs(wedge.maxReach - 0.9) < 0.001)
        // A long club's limit stops at the ceiling
        #expect(reach.measuring(Self.backswing(clubLength: 1.3), backswing: 0 ... 1).maxReach == ClubTrailPostProcessor.Reach.ceiling)
        // Too little of the backswing seen: the ceiling alone
        #expect(reach.measuring(Self.backswing(clubLength: 0.75, count: 10), backswing: 0 ... 1).maxReach == ClubTrailPostProcessor.Reach.ceiling)
        // Heads outside the backswing say nothing about the club
        #expect(reach.measuring(Self.backswing(clubLength: 0.75), backswing: 5 ... 6).maxReach == ClubTrailPostProcessor.Reach.ceiling)
    }

    @Test("The club's length at address is not fooled by a backswing spent on something further away")
    func lengthAtAddress() throws {
        let reach = ClubTrailPostProcessor.Reach(golferHeight: Self.golfer, aspect: Self.aspect)
        // Half a second at address with the club 0.7 golfer heights long, then a backswing in
        // which the detector reads 1.15: a net post behind the golfer
        let address = (0 ..< 120).map { Self.observation(frame: $0, reach: 0.7) }
        let onThePost = (130 ..< 200).map { Self.observation(frame: $0, reach: 1.15) }
        let takeaway = 125.0 / 240, top = 200.0 / 240
        let atAddress = try #require(reach.addressLength(address + onThePost, takeaway: takeaway))
        #expect(abs(atAddress - 0.7) < 0.001)
        let onTheWayBack = try #require(reach.clubLength(address + onThePost, backswing: takeaway ... top))
        #expect(abs(onTheWayBack - 1.15) < 0.001)
        // Too little of the address seen: no answer, and the caller falls back
        #expect(reach.addressLength(Array(address.suffix(5)) + onThePost, takeaway: takeaway) == nil)
        #expect(reach.addressLength((0 ..< 120).map { Self.observation(frame: $0, reach: 0.7, wrists: false) }, takeaway: takeaway) == nil)
    }

    @Test("One stray head in the backswing does not set the club's length")
    func strayDoesNotSetTheLength() {
        var heads = Self.backswing(clubLength: 0.75)
        heads[30] = Self.observation(frame: 30, reach: 1.3)
        let reach = ClubTrailPostProcessor.Reach(golferHeight: Self.golfer, aspect: Self.aspect)
        #expect(abs(reach.measuring(heads, backswing: 0 ... 1).maxReach - 0.9) < 0.001)
    }

    @Test("A pole 1.3 golfer heights away is under the ceiling but beyond a wedge")
    func poleNearerThanTheCeiling() throws {
        // The far face-on wedge setups of 15 Nov 2026: club 0.70–0.81, pole 1.2–1.4
        let club = Self.backswing(clubLength: 0.75)
        let pole = (60 ..< 66).map { Self.observation(frame: $0, reach: 1.3) }
        let swing = SwingFinder.Swing(
            address: .zero,
            takeaway: .init(frameIndex: 0, time: 0), top: .init(frameIndex: 59, time: 59.0 / 240),
            impact: .init(frameIndex: 70, time: 70.0 / 240), peakImageSpeed: 5
        )
        let measured = ClubTrailPostProcessor(configuration: .standard(
            minConfidence: 0.3, aspect: Self.aspect, golferHeight: Self.golfer, swing: (club + pole, swing)
        )).process(club + pole, targets: [], frameRate: 240)
        #expect(measured.beyondReachFrames == Array(60 ..< 66))
        // Without the swing only the ceiling applies, and the pole stays
        #expect(Self.process(club + pole, golferHeight: Self.golfer).beyondReachFrames.isEmpty)
    }

    @Test("Nothing is dropped when the golfer was not measured, or the pose found no wrists")
    func needsTheGolferAndTheWrists() {
        let pole = (0 ..< 20).map { Self.observation(frame: $0, reach: 1.6) }
        #expect(Self.process(pole, golferHeight: nil).beyondReachFrames.isEmpty)
        let noWrists = (0 ..< 20).map { Self.observation(frame: $0, reach: 1.6, wrists: false) }
        #expect(Self.process(noWrists, golferHeight: Self.golfer).beyondReachFrames.isEmpty)
    }
}
