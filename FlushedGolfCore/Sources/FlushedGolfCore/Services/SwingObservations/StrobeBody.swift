// MARK: - StrobeBody.swift

// FlushedGolf - Whether a club head is over the golfer, from the tracked body (6 Dec 2026)
//
// The Strobe Effect leaves out a head over the golfer: cut against a nearby frame, the body's own
// movement came with it as a smudge (2 Dec 2026). That was judged from Vision's person outline,
// which counts the club in the golfer's hands as part of the person, head and all: on the owner's
// 28 Nov and 2 Dec swings from behind, 148 of 2,072 heads were left out, and the ones looked at were
// in open sky or over grass (TestResults/strobe-check-2026-12-06). The body's own joints don't hold
// the club: a head is over the golfer when it is on the trunk, the head, a thigh, a shin or an upper
// arm. Forearms and hands are left out: the club is in them.

import CoreGraphics
import Foundation

public enum StrobeBody {
    /// Shares of the trunk's length (shoulders' middle to hips' middle)
    static let limbRadius: CGFloat = 0.15
    static let trunkMargin: CGFloat = 0.1
    static let headRadius: CGFloat = 0.3
    static let leastJointConfidence: Float = 0.3

    /// Whether `head` is over the golfer whose pose is `pose`; nil when the pose has no shoulders
    /// and hips to measure by. Positions are the picture's 0…1 (origin top left); `aspect` is its
    /// width over its height, so distances are measured as they look.
    public static func covers(_ head: CGPoint, pose: FrameKeypoints, aspect: CGFloat) -> Bool? {
        func point(_ joint: Keypoint2D?) -> CGPoint? {
            guard let joint, joint.confidence >= leastJointConfidence else { return nil }
            return CGPoint(x: CGFloat(joint.x) * aspect, y: CGFloat(joint.y))
        }
        guard let leftShoulder = point(pose.leftShoulder), let rightShoulder = point(pose.rightShoulder),
              let leftHip = point(pose.leftHip), let rightHip = point(pose.rightHip)
        else { return nil }
        let at = CGPoint(x: head.x * aspect, y: head.y)
        let shoulders = CGPoint(x: (leftShoulder.x + rightShoulder.x) / 2, y: (leftShoulder.y + rightShoulder.y) / 2)
        let hips = CGPoint(x: (leftHip.x + rightHip.x) / 2, y: (leftHip.y + rightHip.y) / 2)
        let trunk = hypot(shoulders.x - hips.x, shoulders.y - hips.y)
        guard trunk > 0.01 else { return nil }

        // The trunk, a little wider than the joints
        let trunkShape = [leftShoulder, rightShoulder, rightHip, leftHip]
        if BodyAtTheTop.isInside(at, trunkShape) { return true }
        let edges = zip(trunkShape, trunkShape.dropFirst() + [trunkShape[0]])
        if edges.contains(where: { distance(at, toSegment: $0, $1) <= trunkMargin * trunk }) { return true }

        // The golfer's head
        if let nose = point(pose.keypoint(at: .nose)), hypot(at.x - nose.x, at.y - nose.y) <= headRadius * trunk { return true }

        // Thighs, shins and upper arms
        let limbs: [(Keypoint2D?, Keypoint2D?)] = [
            (pose.leftHip, pose.keypoint(at: .leftKnee)), (pose.keypoint(at: .leftKnee), pose.keypoint(at: .leftAnkle)),
            (pose.rightHip, pose.keypoint(at: .rightKnee)), (pose.keypoint(at: .rightKnee), pose.keypoint(at: .rightAnkle)),
            (pose.leftShoulder, pose.keypoint(at: .leftElbow)), (pose.rightShoulder, pose.keypoint(at: .rightElbow)),
        ]
        for (from, to) in limbs {
            guard let start = point(from), let end = point(to) else { continue }
            if distance(at, toSegment: start, end) <= limbRadius * trunk { return true }
        }
        return false
    }

    static func distance(_ point: CGPoint, toSegment from: CGPoint, _ to: CGPoint) -> CGFloat {
        let along = CGPoint(x: to.x - from.x, y: to.y - from.y)
        let lengthSquared = along.x * along.x + along.y * along.y
        let share = lengthSquared > 0 ? max(0, min(1, ((point.x - from.x) * along.x + (point.y - from.y) * along.y) / lengthSquared)) : 0
        return hypot(point.x - (from.x + share * along.x), point.y - (from.y + share * along.y))
    }
}
