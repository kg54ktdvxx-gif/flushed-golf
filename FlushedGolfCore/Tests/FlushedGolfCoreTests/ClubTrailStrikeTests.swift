// MARK: - ClubTrailStrikeTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// When the strike is heard the club head is at the ball (`ClubTrailPostProcessor.Strike`): heads
// a club could not be at then are dropped, and the path is drawn through the ball.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Club trail: the strike")
struct ClubTrailStrikeTests {
    static let aspect: CGFloat = 1080.0 / 1920.0
    static let golfer: CGFloat = 0.3
    static let ball = CGPoint(x: 0.65, y: 0.72)
    static let hands = CGPoint(x: 0.45, y: 0.5)
    /// A clip at 30 frames a second; the strike falls between frames 6 and 7
    static let strikeTime = 6.4 / 30

    static func head(_ frame: Int, at position: CGPoint, source: ClubDetectionSource = .yolo) -> ClubTrailPostProcessor.Observation {
        ClubTrailPostProcessor.Observation(
            frameIndex: frame, timestamp: Double(frame) / 30, position: position, confidence: 0.85, source: source,
            headBox: CGRect(x: position.x - 0.01, y: position.y - 0.01, width: 0.02, height: 0.02), gripCenter: hands,
            leftWrist: hands, leftWristConfidence: 0.8, rightWrist: hands, rightWristConfidence: 0.8
        )
    }

    /// The way down as the detector saw it: the head to frame 4, nothing in the blur of frames 5
    /// to 7 but one head on the golfer's hip on frame 6, then the follow-through from frame 8
    static var observations: [ClubTrailPostProcessor.Observation] {
        [
            head(1, at: CGPoint(x: 0.20, y: 0.25)), head(2, at: CGPoint(x: 0.18, y: 0.27)),
            head(3, at: CGPoint(x: 0.17, y: 0.30)), head(4, at: CGPoint(x: 0.19, y: 0.36)),
            head(6, at: CGPoint(x: 0.30, y: 0.47), source: .motion),
            head(8, at: CGPoint(x: 0.33, y: 0.44)), head(9, at: CGPoint(x: 0.27, y: 0.37)),
            head(10, at: CGPoint(x: 0.21, y: 0.30)), head(11, at: CGPoint(x: 0.17, y: 0.24)),
        ]
    }

    static var targets: [ClubTrailPostProcessor.Target] {
        [5, 7].map { ClubTrailPostProcessor.Target(frameIndex: $0, timestamp: Double($0) / 30, pivot: hands) }
    }

    static func trail(strike: Bool) -> ClubTrailPostProcessor.Result {
        var configuration = ClubTrailPostProcessor.Configuration.standard(minConfidence: 0.3, aspect: aspect, golferHeight: golfer)
        if strike {
            configuration.strike = .init(time: strikeTime, ball: ball, golferHeight: golfer, aspect: aspect)
        }
        return ClubTrailPostProcessor(configuration: configuration).process(observations, targets: targets, frameRate: 30)
    }

    static func apart(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot((a.x - b.x) * aspect, a.y - b.y) }

    @Test("A head may be as far from the ball as a club travels in the time from the strike, and no further")
    func whatAClubCanReach() {
        let strike = ClubTrailPostProcessor.Strike(time: 2.0, ball: Self.ball, golferHeight: Self.golfer, aspect: Self.aspect)
        // At the moment itself: at the ball, give or take where the head sat at address
        #expect(strike.allows(CGPoint(x: Self.ball.x, y: Self.ball.y - 0.1 * Self.golfer), at: 2.0))
        #expect(!strike.allows(CGPoint(x: Self.ball.x, y: Self.ball.y - 0.3 * Self.golfer), at: 2.0))
        // A thirtieth of a second either side a club has gone up to 1.2 golfer heights
        let far = CGPoint(x: Self.ball.x, y: Self.ball.y - 1.0 * Self.golfer)
        #expect(strike.allows(far, at: 2.0 - 1.0 / 30) && strike.allows(far, at: 2.0 + 1.0 / 30))
        #expect(!strike.allows(far, at: 2.0 + 0.01))
        // Heads well away from the moment are not judged by it
        #expect(strike.allows(CGPoint(x: 0.05, y: 0.05), at: 2.0 - 0.2))
        #expect(abs(strike.distance(of: CGPoint(x: Self.ball.x + 0.3 * Self.golfer / Self.aspect, y: Self.ball.y)) - 0.3) < 1e-6)
    }

    @Test("A head on the golfer's hip as the strike is heard is dropped, and the path goes down to the ball")
    func pathReachesTheBall() throws {
        let result = Self.trail(strike: true)
        #expect(result.awayFromStrikeFrames == [6])
        // Frames 5, 6 and 7 are filled in through the ball: the frame nearest the strike is at it
        let byFrame = Dictionary(uniqueKeysWithValues: result.points.map { ($0.frameIndex, $0) })
        let nearest = try #require(byFrame[6])
        #expect(!nearest.isMeasured)
        #expect(Self.apart(nearest.position, Self.ball) < 0.5 * Self.golfer, "\(Self.apart(nearest.position, Self.ball) / Self.golfer) golfer heights from the ball")
        // and the path gets lower than the hip head ever was
        let lowest = result.points.map(\.position.y).max() ?? 0
        #expect(lowest > 0.6, "lowest point of the path \(lowest)")
        // The heads the detector saw are where it saw them
        #expect(byFrame[4]?.isMeasured == true && byFrame[8]?.isMeasured == true)
    }

    @Test("Breaking the rule: with nothing known about the strike the hip head stays and the path never reaches the ball")
    func withoutTheStrike() {
        let result = Self.trail(strike: false)
        #expect(result.awayFromStrikeFrames.isEmpty)
        #expect(result.points.contains { $0.frameIndex == 6 && $0.isMeasured })
        #expect((result.points.map(\.position.y).max() ?? 0) < 0.55)
    }

    @Test("A swing whose heads are already at the ball at the strike is left as it was")
    func leavesAGoodPathAlone() {
        // Every frame measured, the head at the ball on frame 6, the strike on that frame
        let path = (0 ... 12).map { frame -> ClubTrailPostProcessor.Observation in
            let share = CGFloat(abs(frame - 6)) / 6
            return Self.head(frame, at: CGPoint(x: Self.ball.x - 0.4 * share, y: Self.ball.y - 0.4 * share))
        }
        var configuration = ClubTrailPostProcessor.Configuration.standard(minConfidence: 0.3, aspect: Self.aspect, golferHeight: Self.golfer)
        let before = ClubTrailPostProcessor(configuration: configuration).process(path, targets: [], frameRate: 30)
        configuration.strike = .init(time: 6.0 / 30, ball: Self.ball, golferHeight: Self.golfer, aspect: Self.aspect)
        let after = ClubTrailPostProcessor(configuration: configuration).process(path, targets: [], frameRate: 30)
        #expect(after.awayFromStrikeFrames.isEmpty)
        #expect(after.points.map(\.position) == before.points.map(\.position))
    }
}
