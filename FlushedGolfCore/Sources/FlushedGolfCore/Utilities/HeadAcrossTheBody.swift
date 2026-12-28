// MARK: - HeadAcrossTheBody.swift

// FlushedGolfCore - From behind, unsure heads far off the club's way across the golfer are not the club
//
// Halfway back, seen from behind, the club head passes in front of the golfer and the detector
// loses it. On all three 7-iron swings of 17 Nov 2026 it then put the head on the clubhouse behind
// him, 0.2 to 0.6 sure, until the head came clear of his back, and the drawn path ran out there and
// back: a kink a third to half a club's length wide. (Docs/AUDIT_2026-11-22.md, 1.2 cause C, and
// Docs/Research/SWING_3D_SKELETON_2026-12-25.md, section 14.) The motion stage does not reach back
// that far, and started earlier it takes the golfer's arm and shoulder for the head.
//
// What is known is where the detector was sure of the head on either side. Measured on 25 Dec 2026
// on the 64 range swings from behind on this Mac:
//   - on the 61 without the fault, the path between two of its points 0.15 s apart bows at most
//     0.08 club lengths from the straight line between them where that line crosses the body, and
//     0.14 at 0.20 s apart;
//   - the marks on the clubhouse lie 0.34, 0.35 and 0.53 off it, over 0.154 to 0.158 s. The most
//     on any other stretch of 0.1 s or more is 0.10.
// So a stretch with a mark further off than `furthestAside` has the detector on something else,
// and none of its unsure marks is used. The path is joined across it from sure head to sure head
// (the owner, 25 Dec 2026), also where that is longer than the 0.15 s a gap is filled over
// elsewhere: the three 7-irons are at that limit, and one frame decided between a line and a hole a
// third of the backswing long. Joined, the line stays within about 0.15 club lengths of
// the head on their frames.

import CoreGraphics
import Foundation

enum HeadAcrossTheBody {
    /// The detector's own head at this confidence is believed
    static let sureConfidence: Float = 0.6
    /// The stretches judged, from one sure head to the next, seconds. Shorter ones were not found
    /// at fault; over longer ones a real path bows as far as the wrong marks lie. A clip with few
    /// frames a second sees the sure heads late, so its own frame interval is allowed on top (at 30 a
    /// second 0.23 s, where the most a real path bowed across the body was 0.18).
    static let stretch: ClosedRange<TimeInterval> = 0.1 ... 0.2
    /// Furthest a head may be from the straight line between the sure ones, club lengths
    static let furthestAside: CGFloat = 0.25

    static func isSure(_ observation: ClubTrailPostProcessor.Observation) -> Bool {
        switch observation.source {
        case .motion: true
        case .yolo: observation.confidence >= sureConfidence || observation.heldByMotionPath == true
        default: false
        }
    }

    struct Found: Equatable {
        /// The frames whose head is not the club
        var frames: Set<Int> = []
        /// The stretches they were on, from sure head to sure head, seconds: the path is joined across them
        var stretches: [ClosedRange<TimeInterval>] = []
    }

    /// The unsure heads of each stretch of the backswing that crosses the body with one of them
    /// further off the club's way than a club goes, and those stretches.
    /// - Parameters:
    ///   - leastConfidence: Heads below it are not used by the path, and do not put a stretch at fault
    ///   - clubLength: The club's length as it reads at address, frame heights
    ///   - body: The golfer's trunk, thighs and head on a frame (`SwingAnalysisPipeline.limbs`) (its own pose, or the nearest one's), empty if unknown
    static func notTheClub(
        _ observations: [ClubTrailPostProcessor.Observation],
        backswing: ClosedRange<TimeInterval>,
        leastConfidence: Float,
        clubLength: CGFloat,
        aspect: CGFloat,
        body: (Int) -> [MotionHeadStage.Limb]
    ) -> Found {
        guard clubLength > 0, aspect > 0 else { return Found() }
        // Lengths in frame heights both ways
        func place(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * aspect, y: point.y) }
        let heads = observations.filter { backswing.contains($0.timestamp) }.sorted { $0.timestamp < $1.timestamp }
        let sure = heads.indices.filter { isSure(heads[$0]) }
        let longest = stretch.upperBound + SwingFinder.finestSpacing(heads.map(\.timestamp))
        var found = Found()
        for (first, last) in zip(sure, sure.dropFirst()) where last - first > 1 {
            let lasted = heads[last].timestamp - heads[first].timestamp
            guard lasted >= stretch.lowerBound, lasted <= longest else { continue }
            let from = place(heads[first].position), to = place(heads[last].position)
            let between = heads[(first + 1) ..< last]
            let aside = between.filter { $0.confidence >= leastConfidence }
                .map { MotionHeadStage.distance(place($0.position), toSegment: from, to) }.max() ?? 0
            guard aside > Double(furthestAside * clubLength) else { continue }
            guard crosses(from, to, body(between[between.startIndex + between.count / 2].frameIndex), place) else { continue }
            found.frames.formUnion(between.map(\.frameIndex))
            found.stretches.append(heads[first].timestamp ... heads[last].timestamp)
        }
        return found
    }

    /// Whether any of the straight line between two points is on the body
    private static func crosses(_ from: CGPoint, _ to: CGPoint, _ body: [MotionHeadStage.Limb], _ place: (CGPoint) -> CGPoint) -> Bool {
        (0 ... 20).contains { step in
            let share = CGFloat(step) / 20
            let point = CGPoint(x: from.x + share * (to.x - from.x), y: from.y + share * (to.y - from.y))
            return body.contains { MotionHeadStage.distance(point, toSegment: place($0.from), place($0.to)) <= Double($0.radius) }
        }
    }
}
