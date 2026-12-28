// MARK: - HeadAcrossTheBodyTests.swift

// FlushedGolf - From behind, unsure heads far off the club's way across the golfer are not the club (25 Dec 2026)

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

struct HeadAcrossTheBodyTests {
    typealias Mark = ClubTrailPostProcessor.Observation

    /// The detector's heads on the 7-iron of 17 Nov 2026, 17:39:20, halfway back: frame, place,
    /// confidence. Sure to frame 365 and from 402; between them it is on the clubhouse.
    private static let real: [(Int, Double, Double, Float)] = [
        (349, 0.551, 0.579, 0.75), (351, 0.551, 0.576, 0.81), (353, 0.547, 0.572, 0.82), (355, 0.540, 0.566, 0.77),
        (357, 0.534, 0.559, 0.77), (359, 0.527, 0.556, 0.76), (361, 0.524, 0.555, 0.75), (363, 0.519, 0.550, 0.71),
        (365, 0.510, 0.544, 0.65), (367, 0.506, 0.530, 0.34), (386, 0.365, 0.459, 0.22), (387, 0.367, 0.459, 0.23),
        (388, 0.358, 0.460, 0.32), (389, 0.342, 0.461, 0.42), (390, 0.348, 0.452, 0.49), (391, 0.364, 0.450, 0.45),
        (392, 0.384, 0.455, 0.48), (393, 0.385, 0.457, 0.48), (394, 0.380, 0.457, 0.49), (395, 0.357, 0.449, 0.47),
        (396, 0.376, 0.457, 0.49), (397, 0.388, 0.454, 0.47), (398, 0.382, 0.452, 0.50), (399, 0.371, 0.455, 0.45),
        (400, 0.376, 0.450, 0.37), (401, 0.390, 0.439, 0.54), (402, 0.393, 0.432, 0.75), (403, 0.397, 0.428, 0.80),
        (404, 0.390, 0.426, 0.83), (405, 0.388, 0.425, 0.83), (406, 0.386, 0.420, 0.84), (407, 0.385, 0.416, 0.84),
        (408, 0.383, 0.412, 0.84), (409, 0.378, 0.408, 0.83), (410, 0.374, 0.404, 0.82)
    ]
    private static let unsure = Set(real.map(\.0).filter { $0 > 365 && $0 < 402 })
    private static let aspect: CGFloat = 9.0 / 16
    /// 219 of the picture's 1,920 pixels
    private static let clubLength: CGFloat = 0.114
    /// Shoulders to hips, as the golfer stood
    private static let trunk = [MotionHeadStage.Limb(from: CGPoint(x: 0.47, y: 0.43), to: CGPoint(x: 0.43, y: 0.52), radius: 0.03)]

    private static func mark(_ frame: Int, _ x: Double, _ y: Double, _ confidence: Float, _ source: ClubDetectionSource = .yolo) -> Mark {
        Mark(
            frameIndex: frame, timestamp: Double(frame) / 240, position: CGPoint(x: x, y: y), confidence: confidence, source: source,
            headBox: CGRect(x: x - 0.01, y: y - 0.005, width: 0.02, height: 0.01)
        )
    }

    private static let marks = real.map { mark($0.0, $0.1, $0.2, $0.3) }

    private static func dropped(
        _ marks: [Mark], backswing: ClosedRange<TimeInterval> = 1.17 ... 2.07, body: [MotionHeadStage.Limb] = trunk
    ) -> Set<Int> {
        across(marks, backswing: backswing, body: body).frames
    }

    private static func across(
        _ marks: [Mark], backswing: ClosedRange<TimeInterval> = 1.17 ... 2.07, body: [MotionHeadStage.Limb] = trunk
    ) -> HeadAcrossTheBody.Found {
        HeadAcrossTheBody.notTheClub(
            marks, backswing: backswing, leastConfidence: 0.3, clubLength: clubLength, aspect: aspect, body: { _ in body }
        )
    }

    /// The same swing with the unsure heads on the club's way: from the last sure one to the next
    private static func onTheWay(aside: Double = 0) -> [Mark] {
        real.map { frame, x, y, confidence in
            guard unsure.contains(frame) else { return mark(frame, x, y, confidence) }
            let share = Double(frame - 365) / 37
            return mark(frame, 0.510 + share * (0.393 - 0.510) - aside, 0.544 + share * (0.432 - 0.544), confidence)
        }
    }

    @Test func theClubhouseOfThe7IronIsNotTheClub() {
        #expect(Self.dropped(Self.marks) == Self.unsure)
    }

    @Test func thePathIsThenJoinedWithNoKink() {
        func path(_ marks: [Mark], targets: Set<Int>, joining: [ClosedRange<TimeInterval>]) -> [TrailPoint] {
            let made = ClubTrailPostProcessor(configuration: .standard(minConfidence: 0.3, aspect: Self.aspect)).process(
                marks, targets: targets.map { .init(frameIndex: $0, timestamp: Double($0) / 240) }, frameRate: 240, joining: joining
            )
            return ClubTrailProcessor.buildTrail(
                from: made.points.map { .init(frameIndex: $0.frameIndex, point: $0.position, source: $0.source, confidence: $0.confidence) },
                takeawayFrame: 281, impactFrame: 558, fps: 240
            )
        }
        /// Furthest the path is from the straight line between the sure heads, club lengths
        func aside(_ path: [TrailPoint]) -> Double {
            func place(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * Self.aspect, y: point.y) }
            let from = place(CGPoint(x: 0.510, y: 0.544)), to = place(CGPoint(x: 0.393, y: 0.432))
            return path.filter { (366 ..< 402).contains($0.frameIndex) }
                .map { MotionHeadStage.distance(place($0.point), toSegment: from, to) / Double(Self.clubLength) }.max() ?? 0
        }
        let everyFrame = Set(366 ..< 402)
        let fault = aside(path(Self.marks, targets: everyFrame.subtracting(Self.unsure), joining: []))
        #expect(fault > 0.15, "the fault, out to the clubhouse: 0.20 once smoothed, not \(fault)")
        let across = Self.across(Self.marks)
        #expect(across.stretches == [365.0 / 240 ... 402.0 / 240])
        let kept = Self.marks.filter { !across.frames.contains($0.frameIndex) }
        let joined = path(kept, targets: everyFrame, joining: across.stretches)
        let gaps = joined.filter(\.afterGap).map(\.frameIndex), drawn = Set(joined.map(\.frameIndex))
        #expect(gaps.isEmpty)
        #expect(everyFrame.isSubset(of: drawn))
        #expect(aside(joined) < 0.08, "0.04 when written, not \(aside(joined))")
        // 0.154 s with no head is a gap anywhere else
        for elsewhere in [[], [2.0 ... 2.2]] {
            let gaps = path(kept, targets: everyFrame, joining: elsewhere).filter(\.afterGap).map(\.frameIndex)
            #expect(gaps == [402])
        }
    }

    @Test func unsureHeadsOnTheClubsWayAreKept() {
        #expect(Self.dropped(Self.onTheWay()).isEmpty)
        // A tenth of a club's length aside, the most seen on a good swing
        #expect(Self.dropped(Self.onTheWay(aside: 0.1 * 0.114 / 0.5625)).isEmpty)
        #expect(Self.dropped(Self.onTheWay(aside: 0.6 * 0.114 / 0.5625)) == Self.unsure)
    }

    @Test func headsThePathDoesNotUseDoNotPutAStretchAtFault() {
        let faint = Self.marks.map { Self.unsure.contains($0.frameIndex) ? Self.mark($0.frameIndex, $0.position.x, $0.position.y, 0.25) : $0 }
        #expect(Self.dropped(faint).isEmpty)
    }

    @Test func aSureHeadEndsAStretch() {
        // The motion stage saw the head halfway across: neither half is long enough to judge
        let seen = Self.marks + [Self.mark(383, 0.455, 0.49, 0.8, .motion)]
        #expect(Self.dropped(seen).isEmpty)
        #expect(HeadAcrossTheBody.isSure(Self.mark(1, 0, 0, 0.6)) && !HeadAcrossTheBody.isSure(Self.mark(1, 0, 0, 0.59)))
        #expect(!HeadAcrossTheBody.isSure(Self.mark(1, 0, 0, 0.9, .interpolated)))
    }

    @Test func onlyInTheBackswingAndOnlyAcrossTheBody() {
        #expect(Self.dropped(Self.marks, backswing: 1.17 ... 1.6).isEmpty)
        #expect(Self.dropped(Self.marks, body: []).isEmpty, "no pose, no judgement")
        #expect(Self.dropped(Self.marks, body: [.init(from: CGPoint(x: 0.8, y: 0.4), to: CGPoint(x: 0.8, y: 0.5), radius: 0.03)]).isEmpty)
    }

    @Test func atThirtyFramesASecondTheStretchReadsAFrameLonger() {
        // The 7-iron of 17:40:12 re-encoded at 30: its sure heads are 0.2 s apart, 0.158 at 120
        let marks = [
            Self.mark(344, 0.56, 0.58, 0.76), Self.mark(352, 0.55, 0.56, 0.73), Self.mark(360, 0.53, 0.54, 0.28),
            Self.mark(368, 0.35, 0.47, 0.22), Self.mark(376, 0.34, 0.46, 0.48), Self.mark(384, 0.33, 0.46, 0.49),
            Self.mark(392, 0.33, 0.46, 0.47), Self.mark(400, 0.39, 0.40, 0.79), Self.mark(408, 0.38, 0.38, 0.75)
        ]
        #expect(Self.dropped(marks) == [360, 368, 376, 384, 392])
    }

    @Test func aLongerStretchIsLeftAlone() {
        // The same marks at half the speed: 0.31 s, over which a real path may bow as far
        let slow = Self.marks.map {
            Mark(
                frameIndex: 2 * $0.frameIndex, timestamp: 2 * $0.timestamp, position: $0.position, confidence: $0.confidence,
                source: $0.source, headBox: $0.headBox
            )
        }
        #expect(Self.dropped(slow, backswing: 2.3 ... 4.2).isEmpty)
    }
}
