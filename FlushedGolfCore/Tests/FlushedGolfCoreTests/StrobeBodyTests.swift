// MARK: - StrobeBodyTests.swift

// FlushedGolf - Whether a club head is over the golfer, from the tracked body (6 Dec 2026)

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

struct StrobeBodyTests {
    /// A golfer standing in the middle of a square picture: shoulders at y 0.4, hips at 0.6,
    /// knees at 0.75, ankles at 0.9, elbows at 0.5 just outside the shoulders, wrists in front
    private func golfer() -> FrameKeypoints {
        var joints = (0 ..< 17).map { _ in Keypoint2D(x: 0, y: 0, confidence: 0) }
        func set(_ index: KeypointIndex, _ x: Float, _ y: Float) { joints[index.rawValue] = Keypoint2D(x: x, y: y, confidence: 0.9) }
        set(.nose, 0.5, 0.3)
        set(.leftShoulder, 0.56, 0.4); set(.rightShoulder, 0.44, 0.4)
        set(.leftElbow, 0.58, 0.5); set(.rightElbow, 0.42, 0.5)
        set(.leftWrist, 0.52, 0.58); set(.rightWrist, 0.48, 0.58)
        set(.leftHip, 0.54, 0.6); set(.rightHip, 0.46, 0.6)
        set(.leftKnee, 0.55, 0.75); set(.rightKnee, 0.45, 0.75)
        set(.leftAnkle, 0.55, 0.9); set(.rightAnkle, 0.45, 0.9)
        return FrameKeypoints(frameId: UUID(), frameIndex: 0, timestamp: 0, keypoints: joints, boundingBox: NormalizedRect(x: 0, y: 0, width: 1, height: 1))
    }

    private func over(_ x: CGFloat, _ y: CGFloat) -> Bool? { StrobeBody.covers(CGPoint(x: x, y: y), pose: golfer(), aspect: 1) }

    @Test func onTheTrunkTheHeadOrALegIsOverTheGolfer() {
        #expect(over(0.5, 0.5) == true, "the trunk")
        #expect(over(0.5, 0.31) == true, "the golfer's head")
        #expect(over(0.55, 0.82) == true, "a shin")
        #expect(over(0.57, 0.45) == true, "an upper arm")
    }

    /// The club in the hands is not the body: Vision's outline counts it, the joints don't
    @Test func inTheAirOrAtTheHandsItIsNot() {
        #expect(over(0.2, 0.15) == false, "in the sky")
        #expect(over(0.8, 0.88) == false, "on the grass by the ball")
        #expect(over(0.5, 0.64) == false, "between the forearms, below the hips' line, clear of the legs")
    }

    @Test func noShouldersOrHipsNoJudgement() {
        var pose = golfer()
        var joints = pose.keypoints
        joints[KeypointIndex.leftHip.rawValue] = Keypoint2D(x: 0.54, y: 0.6, confidence: 0.1)
        pose = FrameKeypoints(frameId: UUID(), frameIndex: 0, timestamp: 0, keypoints: joints, boundingBox: NormalizedRect(x: 0, y: 0, width: 1, height: 1))
        #expect(StrobeBody.covers(CGPoint(x: 0.5, y: 0.5), pose: pose, aspect: 1) == nil)
    }
}
