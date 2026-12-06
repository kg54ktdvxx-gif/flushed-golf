// MARK: - BodyAtTheTop.swift

// FlushedGolf - Near the top of the swing, a club head on the golfer's trunk is not the club
//
// The owner, 2 Dec 2026: the path "has anomalies". On the driver swing of 2 Dec the path dipped
// from the hands onto the golfer's back just after the top (2.11-2.17 s) and came back: the
// detector was unsure of the head there (0.29-0.33) but on it, while the motion stage took the
// shoulders, which start the downswing, for the head, 200 px below. On an indoor swing of 22 Nov
// (club out of the top of the picture) weak detections on the body did the same. Measured on the
// 83 analysed clips first (TestResults/seen-only-path-2026-12-02, near_top.py): within 0.15 s of
// the top no confident detector head and no motion head is inside the trunk; only the faulty
// marks are. At the top a real head is above and behind the hands, never on the golfer's back.
// Docs/MULTI_EXPOSURE_TRAIL_STUDY_2026-12-02.md, section 11.

import CoreGraphics
import Foundation

public enum BodyAtTheTop {
    /// Either side of the top, seconds
    public static let window: TimeInterval = 0.15
    /// The detector's own head at this confidence is believed wherever it is
    public static let sureConfidence: Float = 0.6
    /// Shoulders and hips are used at this confidence or more
    public static let leastJointConfidence: Float = 0.3

    /// The trunk: left shoulder, right shoulder, right hip, left hip; nil without all four
    public static func trunk(of pose: FrameKeypoints?) -> [CGPoint]? {
        guard let pose else { return nil }
        let joints = [pose.leftShoulder, pose.rightShoulder, pose.rightHip, pose.leftHip]
        let points = joints.compactMap { joint in
            joint.flatMap { $0.confidence >= leastJointConfidence ? CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) : nil }
        }
        return points.count == 4 ? points : nil
    }

    /// Whether `point` is inside the polygon (even-odd)
    public static func isInside(_ point: CGPoint, _ polygon: [CGPoint]) -> Bool {
        var inside = false
        var previous = polygon.count - 1
        for current in polygon.indices {
            let a = polygon[current], b = polygon[previous]
            if (a.y > point.y) != (b.y > point.y),
               point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            previous = current
        }
        return inside
    }

    /// The frames whose head is not the club: within `window` of the top, inside the golfer's
    /// trunk on that frame, and not the detector's own head at `sureConfidence` or more.
    /// - Parameter trunk: The trunk on a frame (its own pose, or the nearest one's), nil if unknown
    public static func notTheClub(
        _ observations: [ClubTrailPostProcessor.Observation],
        top: TimeInterval,
        trunk: (Int) -> [CGPoint]?
    ) -> Set<Int> {
        var found = Set<Int>()
        for observation in observations where abs(observation.timestamp - top) <= window {
            if observation.source == .yolo, observation.confidence >= sureConfidence { continue }
            guard let body = trunk(observation.frameIndex), isInside(observation.position, body) else { continue }
            found.insert(observation.frameIndex)
        }
        return found
    }
}
