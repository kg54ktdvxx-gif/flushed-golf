// MARK: - ClubTrailProcessor.swift

// FlushedGolfCore
//
// Pure-function trail processor for club head animation overlay.
// Takes raw pipeline-smoothed positions and produces a dense, gap-filled
// trail suitable for Canvas rendering at 60fps.
//
// Design: No state, no side effects, fully testable with synthetic data.
// The pipeline already handles detection quality (PhysicsConstraintFilter,
// ClubTrailPostProcessor: gate, inpaint, smooth). This processor only handles display concerns:
// 1. Frame-range bounding (takeaway → impact + follow-through)
// 2. Gap-filling via Catmull-Rom interpolation for smooth arcs

import CoreGraphics
import Foundation

// MARK: - TrailPoint

/// A single point in the processed club trail.
public struct TrailPoint: Sendable, Equatable {
    /// Position in normalized [0,1] coordinates
    public let point: CGPoint
    /// Frame index in the source video
    public let frameIndex: Int
    /// Whether this point was interpolated (vs. from a real detection)
    public let isInterpolated: Bool
    /// Upstream source that produced this position. `.interpolated` for spline-fill,
    /// `.kalmanPredicted` for pure extrapolation, otherwise the measurement tier.
    public let source: ClubDetectionSource
    /// Detection confidence at this frame (0…1). Synthetic interpolated points
    /// inherit confidence from their endpoints, decayed by distance.
    public let confidence: Float
    /// The club head was not seen between the point before this one and this one (its mark was
    /// on the picture's border, or nothing was found for longer than `ClubTrailProcessor.longestJoin`).
    /// Where it went is not known, so nothing joins the two: not a line, not a measurement.
    /// Never true of a path's first point.
    public let afterGap: Bool

    public init(
        point: CGPoint,
        frameIndex: Int,
        isInterpolated: Bool = false,
        source: ClubDetectionSource = .yolo,
        confidence: Float = 1.0,
        afterGap: Bool = false
    ) {
        self.point = point
        self.frameIndex = frameIndex
        self.isInterpolated = isInterpolated
        self.source = source
        self.confidence = confidence
        self.afterGap = afterGap
    }
}

// MARK: - ClubTrailProcessor

/// Processes raw club head detections into a dense, smooth trail for display.
///
/// **Context (Mar 12, 2026):**
/// Diagnostic magenta dot overlay proved pipeline coordinates track the club head
/// accurately. The visual "not following" bug was caused by:
/// 1. ViewModel-level confidence/velocity filters dropping good data (REMOVED)
/// 2. Moving average lagging at direction changes (REMOVED)
/// 3. Removing Catmull-Rom gap-fill left visible straight-line shortcuts
///    during the fast downswing where ~50% of frames have detections
///
/// This processor restores gap-filling interpolation on the raw pipeline positions
/// without any filtering that could distort the trail.
public enum ClubTrailProcessor {
    // MARK: - Timing constants (seconds)
    //
    // Everything below is in seconds and converted to frames with the clip's fps, so a
    // 240 fps clip is treated the same as a 60 fps one. The values reproduce the former
    // 60 fps frame counts exactly (1, 2, 5, 8 and 20 frames).

    /// Detections this close to the impact frame are replaced by the impact anchor
    static let impactAnchorReplaceWindow: TimeInterval = 1.0 / 60
    /// A gap ending this close to the impact frame is the "impact gap" (always an arc, denser)
    static let impactGapWindow: TimeInterval = 2.0 / 60
    /// Gaps longer than this get linear fill instead of a Catmull-Rom arc
    static let maxArcGap: TimeInterval = 5.0 / 60
    /// Longest span of interpolated points inserted into one ordinary gap
    static let maxInterpolationSpan: TimeInterval = 8.0 / 60
    /// Longest span of interpolated points inserted into the impact gap
    static let maxImpactInterpolationSpan: TimeInterval = 20.0 / 60
    /// The path is not carried across a longer stretch than this with no club head in it. The
    /// analysis fills a stretch without a measured head only up to 0.15 s
    /// (`TemporalClubInterpolator`); across a longer one the head was not seen. Until 23 Nov
    /// 2026 every gap was joined, whatever its length: a straight line over half a second of
    /// swing on the longest (`TestResults/rigid-club-plan-2026-11-23`).
    public static let longestJoin: TimeInterval = 0.15

    /// Seconds → whole frames at `fps`, never less than one frame
    static func frames(_ seconds: TimeInterval, fps: Double) -> Int {
        max(1, Int((seconds * max(fps, 1)).rounded()))
    }

    /// Input: a raw club head position from the pipeline.
    public struct RawDetection: Sendable {
        public let frameIndex: Int
        public let point: CGPoint
        /// Upstream source tier. Defaults to `.yolo` when caller doesn't have the info.
        public let source: ClubDetectionSource
        /// Detection confidence (0…1). Defaults to 1.0 when caller doesn't have it.
        public let confidence: Float

        public init(
            frameIndex: Int,
            point: CGPoint,
            source: ClubDetectionSource = .yolo,
            confidence: Float = 1.0
        ) {
            self.frameIndex = frameIndex
            self.point = point
            self.source = source
            self.confidence = confidence
        }
    }

    /// Process raw club head detections into a dense trail.
    ///
    /// - Parameters:
    ///   - detections: Club head positions sorted by frameIndex, normally the pipeline's
    ///     processed trail (gated, inpainted and smoothed by ClubTrailPostProcessor).
    ///   - takeawayFrame: First frame of the swing (start of trail)
    ///   - impactFrame: Impact frame index (trail extends past this by followThroughFrames)
    ///   - fps: Video frame rate (used to compute follow-through duration)
    ///   - followThroughDuration: Seconds of trail to show after impact (default 0.5)
    ///   - impactAnchor: Known club head position at impact (typically the ball/address
    ///     position). During the fast downswing, YOLO can't detect the club head near
    ///     impact due to motion blur — the trail arc "stops short" of the ball. This
    ///     anchor inserts a synthetic point at the impact frame so Catmull-Rom completes
    ///     the arc through the ball position. Physically correct: the club must pass
    ///     through the ball at impact.
    /// - Returns: The path where the club head was seen: short gaps filled by Catmull-Rom
    ///   interpolation, and a point marked `afterGap` wherever the head was not seen since the
    ///   point before it. It was not seen while its mark was on the picture's border
    ///   (`ClubInFrame.runsOnBorder`: those marks are left out, so the path runs to the border
    ///   and starts again from it), nor across more than `longestJoin` with nothing found.
    public static func buildTrail(
        from detections: [RawDetection],
        takeawayFrame: Int?,
        impactFrame: Int?,
        fps: Double,
        followThroughDuration: TimeInterval = 0.5,
        impactAnchor: CGPoint? = nil
    ) -> [TrailPoint] {
        guard detections.count >= 2 else { return [] }

        // 1. Bound to swing range
        let takeaway = takeawayFrame ?? 0
        var bounded = detections.filter { $0.frameIndex >= takeaway }

        if let impact = impactFrame {
            let followThroughFrames = Int((followThroughDuration * fps).rounded())
            let trailEnd = impact + followThroughFrames
            bounded = bounded.filter { $0.frameIndex <= trailEnd }
        }

        guard bounded.count >= 2 else { return [] }

        // 2. Insert impact anchor if no real detection exists near impact.
        //    During the fast downswing, YOLO detections trace only the upper portion
        //    of the swing arc (~Y=0.3-0.5) because the club head is too motion-blurred
        //    at impact speed. Without this anchor, the trail "boomerangs" — it goes
        //    from address to top and partway back but never reaches the ball.
        // ALWAYS insert impact anchor at the impact frame, replacing any existing
        // detection. The club physically MUST pass through the ball at impact.
        // Detections at impact are the least reliable (maximum motion blur); the
        // ball/address position is ground truth for impact.
        if let impact = impactFrame, let anchor = impactAnchor {
            let replaceWindow = frames(impactAnchorReplaceWindow, fps: fps)
            bounded.removeAll { abs($0.frameIndex - impact) <= replaceWindow }
            // Insert the anchor at the impact frame
            let anchorDetection = RawDetection(frameIndex: impact, point: anchor)
            if let insertIdx = bounded.firstIndex(where: { $0.frameIndex > impact }) {
                bounded.insert(anchorDetection, at: insertIdx)
            } else {
                bounded.append(anchorDetection)
            }
        }

        // 3. No path where the head's mark was on the picture's border: it runs to the border
        //    and starts again where the head comes back in.
        let (seen, backFromTheEdge) = withoutRunsOnBorder(bounded)
        guard seen.count >= 2 else { return [] }

        // 4. Fill gaps with Catmull-Rom interpolation.
        //    Pass impact frame so the gap leading to the anchor uses Catmull-Rom
        //    (not linear) — the club follows an arc through impact, not a straight line.
        return interpolateGaps(seen, impactFrame: impactAnchor != nil ? impactFrame : nil, fps: fps, unseenBefore: backFromTheEdge)
    }

    // MARK: - On the picture's border

    /// The detections without those of each run on the picture's border
    /// (`ClubInFrame.runsOnBorder`), and the frames of the first detection after each run: the
    /// head was not seen between the detection before the run and that one.
    ///
    /// A head marked on the border may be outside the picture, its mark where the club crosses
    /// the border: left in, the path ran straight up the picture's side while the head went
    /// round outside it (two-camera session of 15 Nov 2026, `P2_S13_faceon`, looked at on
    /// frames).
    static func withoutRunsOnBorder(_ detections: [RawDetection]) -> (seen: [RawDetection], backFromTheEdge: Set<Int>) {
        let runs = ClubInFrame.runsOnBorder(detections.map(\.point))
        guard !runs.isEmpty else { return (detections, []) }
        var seen: [RawDetection] = []
        var back: Set<Int> = []
        var next = 0
        for run in runs {
            seen.append(contentsOf: detections[next ..< run.lowerBound])
            if run.upperBound < detections.count { back.insert(detections[run.upperBound].frameIndex) }
            next = run.upperBound
        }
        seen.append(contentsOf: detections[next...])
        return (seen, back)
    }

    // MARK: - Gap Interpolation

    /// Fill gaps between detections using Catmull-Rom spline interpolation.
    ///
    /// Short gaps (≤ `maxArcGap`) with close endpoints get smooth Catmull-Rom arcs.
    /// Longer gaps or large positional jumps get linear interpolation (safer).
    /// Gaps of 1 frame (consecutive detections) are left as-is.
    /// A gap longer than `longestJoin` is not filled: the detection after it is marked
    /// `afterGap`. So is each detection whose frame is in `unseenBefore`.
    ///
    /// - Parameters:
    ///   - impactFrame: When set, the gap ending at/near the impact frame always uses
    ///     Catmull-Rom (not linear), whatever its length. The club physically follows an arc
    ///     through impact — a straight line from the last detection to the ball looks wrong.
    ///   - fps: Clip frame rate, used to turn the timing constants into frame counts.
    ///   - unseenBefore: Frames of detections before which the head was not seen, however
    ///     short the time (its mark was on the picture's border).
    static func interpolateGaps(
        _ points: [RawDetection], impactFrame: Int? = nil, fps: Double, unseenBefore: Set<Int> = []
    ) -> [TrailPoint] {
        guard points.count >= 2 else {
            return points.map { TrailPoint(point: $0.point, frameIndex: $0.frameIndex, source: $0.source, confidence: $0.confidence) }
        }

        let impactWindow = frames(impactGapWindow, fps: fps)
        let joinLimit = frames(longestJoin, fps: fps)
        // Force Catmull-Rom for gaps ending at the impact anchor — the club
        // follows an arc through the ball, not a straight diagonal line.
        func endsAtImpact(_ index: Int) -> Bool {
            impactFrame.map { abs(points[index].frameIndex - $0) <= impactWindow } ?? false
        }
        // Whether the head went unseen between a detection and the one before it: where it
        // was not seen there is nothing to fill in, and nothing to join
        func afterGap(_ index: Int) -> Bool {
            guard index > 0, index < points.count else { return false }
            let gap = points[index].frameIndex - points[index - 1].frameIndex
            return unseenBefore.contains(points[index].frameIndex) || (gap > joinLimit && !endsAtImpact(index))
        }

        var result: [TrailPoint] = []
        for i in points.indices {
            let curr = points[i]
            // Always include the real detection (carry its source + confidence)
            result.append(TrailPoint(
                point: curr.point, frameIndex: curr.frameIndex, source: curr.source, confidence: curr.confidence, afterGap: afterGap(i)
            ))
            guard i + 1 < points.count, !afterGap(i + 1) else { continue }
            // The arc bends towards the detections either side, but only those it is joined to
            result.append(contentsOf: filled(
                from: curr, to: points[i + 1],
                before: afterGap(i) || i == 0 ? curr.point : points[i - 1].point,
                after: i + 2 >= points.count || afterGap(i + 2) ? points[i + 1].point : points[i + 2].point,
                endsAtImpact: endsAtImpact(i + 1), fps: fps
            ))
        }
        return result
    }

    /// The points put between two neighbouring detections the path is joined across; none when
    /// they are a frame apart
    private static func filled(
        from curr: RawDetection, to next: RawDetection, before p0: CGPoint, after p3: CGPoint, endsAtImpact isImpactGap: Bool, fps: Double
    ) -> [TrailPoint] {
        let gap = next.frameIndex - curr.frameIndex
        // Only interpolate gaps of 2+ frames
        guard gap > 1 else { return [] }

        let dx = next.point.x - curr.point.x
        let dy = next.point.y - curr.point.y

        // Cap interpolated points to avoid over-filling large gaps.
        // Impact gaps get more points for a smooth arc (the club sweeps
        // through ~0.4 normalized distance in the downswing).
        let maxInterp = frames(isImpactGap ? maxImpactInterpolationSpan : maxInterpolationSpan, fps: fps)
        let interpCount = min(gap - 1, maxInterp)

        // Large jump or large gap — linear interpolation (safer than arcs); a small gap with
        // close endpoints — Catmull-Rom for smooth arcs
        let useLinear = !isImpactGap && (hypot(dx, dy) > 0.15 || gap > frames(maxArcGap, fps: fps))

        // Interpolated points get .interpolated source. Confidence decays
        // from min(curr.confidence, next.confidence) toward 0 as gap grows —
        // a 1-frame gap is near full confidence, an 8-frame gap is half.
        let baseConf = min(curr.confidence, next.confidence)

        return (1 ... interpCount).map { j in
            let t = CGFloat(j) / CGFloat(interpCount + 1)
            let point = useLinear
                ? CGPoint(x: curr.point.x + t * dx, y: curr.point.y + t * dy)
                : catmullRom(t: t, p0: p0, p1: curr.point, p2: next.point, p3: p3)
            let decay = Float(1.0 - 0.5 * Double(j) / Double(max(interpCount, 1)))
            return TrailPoint(
                point: point,
                frameIndex: curr.frameIndex + Int(CGFloat(gap) * t),
                isInterpolated: true,
                source: .interpolated,
                confidence: baseConf * decay
            )
        }
    }

    // MARK: - Catmull-Rom Spline

    /// Centripetal Catmull-Rom interpolation (alpha = 0.5).
    /// Produces smooth curves that pass through control points without cusps.
    static func catmullRom(
        t: CGFloat, p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint
    ) -> CGPoint {
        func getKnot(a: CGPoint, b: CGPoint) -> CGFloat {
            let dx = b.x - a.x
            let dy = b.y - a.y
            return pow(dx * dx + dy * dy, 0.25)
        }

        let t0: CGFloat = 0
        let t1 = t0 + getKnot(a: p0, b: p1)
        let t2 = t1 + getKnot(a: p1, b: p2)
        let t3 = t2 + getKnot(a: p2, b: p3)

        // Degenerate case: points are too close together
        guard t2 > t1, t1 > t0, t3 > t2 else {
            return CGPoint(
                x: p1.x + t * (p2.x - p1.x),
                y: p1.y + t * (p2.y - p1.y)
            )
        }

        let tActual = t1 + t * (t2 - t1)

        func lerp(_ a: CGPoint, _ b: CGPoint, _ f: CGFloat) -> CGPoint {
            CGPoint(x: a.x + f * (b.x - a.x), y: a.y + f * (b.y - a.y))
        }

        let a1 = lerp(p0, p1, (tActual - t0) / (t1 - t0))
        let a2 = lerp(p1, p2, (tActual - t1) / (t2 - t1))
        let a3 = lerp(p2, p3, (tActual - t2) / (t3 - t2))

        let b1 = lerp(a1, a2, (tActual - t0) / (t2 - t0))
        let b2 = lerp(a2, a3, (tActual - t1) / (t3 - t1))

        return lerp(b1, b2, (tActual - t1) / (t2 - t1))
    }
}
