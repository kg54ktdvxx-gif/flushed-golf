// MARK: - BodyAtTheTopTests.swift

// FlushedGolf - Near the top, a club head on the golfer's trunk is not the club (2 Dec 2026)

import CoreGraphics
import Foundation
@testable import FlushedGolfCore
import Testing

struct BodyAtTheTopTests {
    /// Shoulders at y 0.30, hips at y 0.40, from x 0.38 to 0.52: as on the driver swing of 2 Dec
    private let trunk = [CGPoint(x: 0.52, y: 0.32), CGPoint(x: 0.42, y: 0.30), CGPoint(x: 0.38, y: 0.39), CGPoint(x: 0.44, y: 0.40)]
    private let top: TimeInterval = 2.095

    private func mark(_ frame: Int, at time: TimeInterval, _ position: CGPoint, _ source: ClubDetectionSource = .yolo, confidence: Float) -> ClubTrailPostProcessor.Observation {
        ClubTrailPostProcessor.Observation(
            frameIndex: frame, timestamp: time, position: position, confidence: confidence, source: source,
            headBox: CGRect(origin: position, size: CGSize(width: 0.02, height: 0.01))
        )
    }

    private func dropped(_ marks: [ClubTrailPostProcessor.Observation], trunkKnown: Bool = true) -> Set<Int> {
        BodyAtTheTop.notTheClub(marks, top: top, trunk: { _ in trunkKnown ? trunk : nil })
    }

    /// The dip of 2 Dec: the motion stage's heads on the back, and a weak detection there
    @Test func aWeakOrMotionHeadOnTheTrunkNearTheTopIsNotTheClub() {
        let onTheBack = CGPoint(x: 0.48, y: 0.33)
        #expect(dropped([mark(1, at: 2.13, onTheBack, .motion, confidence: 0.8)]) == [1])
        #expect(dropped([mark(2, at: 2.12, onTheBack, confidence: 0.33)]) == [2])
        #expect(dropped([mark(3, at: 2.12, onTheBack, .interpolated, confidence: 0.6)]) == [3])
    }

    @Test func theDetectorSureOfItIsBelieved() {
        #expect(dropped([mark(1, at: 2.12, CGPoint(x: 0.48, y: 0.33), confidence: 0.6)]).isEmpty)
    }

    @Test func onlyNearTheTop() {
        let onTheTrunk = CGPoint(x: 0.47, y: 0.36)
        #expect(dropped([mark(1, at: top - 0.16, onTheTrunk, .motion, confidence: 0.8)]).isEmpty, "the club passes the body on the way down")
        #expect(dropped([mark(2, at: top + 0.16, onTheTrunk, confidence: 0.3)]).isEmpty)
        #expect(dropped([mark(3, at: top + 0.15, onTheTrunk, confidence: 0.3)]) == [3])
    }

    @Test func aHeadOffTheTrunkIsKept() {
        // By the hands, above the shoulders: where the head really was
        #expect(dropped([mark(1, at: 2.12, CGPoint(x: 0.46, y: 0.23), confidence: 0.3)]).isEmpty)
    }

    @Test func noBodyNoJudgement() {
        #expect(dropped([mark(1, at: 2.12, CGPoint(x: 0.48, y: 0.33), confidence: 0.3)], trunkKnown: false).isEmpty)
    }

    @Test func theTrunkNeedsBothShouldersAndHips() {
        func joint(_ x: Float, _ y: Float, _ c: Float) -> Keypoint2D { Keypoint2D(x: x, y: y, confidence: c) }
        var joints = (0 ..< 17).map { _ in joint(0, 0, 0) }
        joints[KeypointIndex.leftShoulder.rawValue] = joint(0.52, 0.32, 0.8)
        joints[KeypointIndex.rightShoulder.rawValue] = joint(0.42, 0.30, 0.8)
        joints[KeypointIndex.rightHip.rawValue] = joint(0.38, 0.39, 0.8)
        joints[KeypointIndex.leftHip.rawValue] = joint(0.44, 0.40, 0.8)
        let box = NormalizedRect(x: 0, y: 0, width: 1, height: 1)
        let pose = FrameKeypoints(frameId: UUID(), frameIndex: 0, timestamp: 0, keypoints: joints, boundingBox: box)
        let found = try? #require(BodyAtTheTop.trunk(of: pose))
        #expect(found?.count == 4)
        #expect(BodyAtTheTop.isInside(CGPoint(x: 0.48, y: 0.33), found ?? []))
        #expect(!BodyAtTheTop.isInside(CGPoint(x: 0.46, y: 0.23), found ?? []))
        joints[KeypointIndex.leftHip.rawValue] = joint(0.44, 0.40, 0.2)
        let unsure = FrameKeypoints(frameId: UUID(), frameIndex: 0, timestamp: 0, keypoints: joints, boundingBox: box)
        #expect(BodyAtTheTop.trunk(of: unsure) == nil, "a hip under 0.3 is not used")
    }
}
