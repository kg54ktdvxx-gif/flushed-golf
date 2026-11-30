// MARK: - ClubPathDrawing.swift

// FlushedGolf - The club path, built and drawn one way wherever it is shown
//
// The owner, 29 Nov 2026: the path in a shared video and on the Swings tiles looked different from
// the swing's own screen. Each drew its own way: the shared video timed the path by frame number
// over the clip's rate (so its speeds, and colours, were off on slow-motion clips) and drew the
// follow-through at full strength in straight lines; the tile thinned the path by index and drew
// it in straight lines too. Now all three take the path from `ClubPath.build` and the line from
// `ClubPathStyle`: the review (`ClubTrailOverlayView`), the shared video (`VideoOverlayCompositor`)
// and the tiles (`DesignClubPath`). Plan: Docs/FEEDBACK_PLAN_2026-11-29.md, items 1 and 4.

import CoreGraphics
import FlushedGolfCore
import Foundation

// MARK: - ClubPath

/// The club path from a swing's analysis: cut to the found swing (takeaway to impact, plus the
/// follow-through `ClubTrailProcessor` keeps), each point timed to its frame on screen and given its
/// speed against the swing's fastest stretch. Where the club head was not seen, the point after is
/// `afterGap`.
nonisolated enum ClubPath {
    struct Point: Sendable, Equatable {
        /// Normalized to the displayed picture, origin top-left
        let point: CGPoint
        let frameIndex: Int
        /// When the point's frame was on screen, seconds
        let time: TimeInterval
        /// Against the swing's fastest stretch, 0 to 1
        let speed: Double
        let source: ClubDetectionSource
        let confidence: Float
        var afterGap = false
        /// Put by the drawing between two stored positions (`TrailPoint.isInterpolated`)
        var isDrawn = false
    }

    static func build(
        detections: [ClubTrailProcessor.RawDetection],
        takeawayFrame: Int?,
        impactFrame: Int?,
        analysed: [(frameIndex: Int, time: TimeInterval)],
        fps: Double,
        aspect: CGFloat
    ) -> [Point] {
        guard detections.count >= 2 else { return [] }
        let trail = ClubTrailProcessor.buildTrail(
            from: detections,
            takeawayFrame: takeawayFrame,
            impactFrame: impactFrame,
            fps: fps,
            impactAnchor: nil
        )
        let times = trail.map { presentationTime(forFrame: $0.frameIndex, analysed: analysed, fps: fps) }
        let speeds = TrailColorScheme.relativeSpeeds(points: trail.map(\.point), times: times, aspect: aspect, afterGap: trail.map(\.afterGap))
        return trail.enumerated().map { index, point in
            Point(
                point: point.point, frameIndex: point.frameIndex, time: times[index], speed: speeds[index],
                source: point.source, confidence: point.confidence, afterGap: point.afterGap, isDrawn: point.isInterpolated
            )
        }
    }

    /// When a frame was on screen. Frames are not evenly spaced: the Camera app's 240 fps slow
    /// motion delivers about one frame in seven 8.3 ms after the last instead of 4.2 ms, so a frame
    /// index times 1/fps drifts by up to a dozen frames over a clip. Between analysed frames the
    /// time is interpolated; outside them it steps by the nominal rate.
    /// - Parameter analysed: Analysed frames with their presentation times, in order.
    static func presentationTime(
        forFrame frameIndex: Int,
        analysed: [(frameIndex: Int, time: TimeInterval)],
        fps: Double
    ) -> TimeInterval {
        let frameDuration = 1 / max(fps, 1)
        guard let first = analysed.first, let last = analysed.last else { return Double(frameIndex) * frameDuration }
        if frameIndex <= first.frameIndex { return first.time - Double(first.frameIndex - frameIndex) * frameDuration }
        if frameIndex >= last.frameIndex { return last.time + Double(frameIndex - last.frameIndex) * frameDuration }
        var low = 0
        var high = analysed.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if analysed[middle].frameIndex <= frameIndex { low = middle } else { high = middle }
        }
        let before = analysed[low]
        let after = analysed[high]
        let share = Double(frameIndex - before.frameIndex) / Double(max(after.frameIndex - before.frameIndex, 1))
        return before.time + share * (after.time - before.time)
    }
}

// MARK: - ClubPathStyle

/// How the path is drawn: its colours, its weight as a share of the picture, its soft edge, how
/// faint the follow-through is, and the curve through its points
nonisolated enum ClubPathStyle {
    // MARK: Colour

    /// Eleven steps from slow (blue) through yellow to fast (orange), sRGB 0 to 1. Stepped so a
    /// renderer can join neighbouring segments of one colour into one path.
    static let speedSteps: [(red: Double, green: Double, blue: Double)] = (0 ... 10).map { step in
        let t = Double(step) / 10
        let slow = (r: 100.0, g: 181.0, b: 246.0)
        let mid = (r: 255.0, g: 224.0, b: 130.0)
        let fast = (r: 255.0, g: 138.0, b: 61.0)
        let (a, b, u) = t <= 0.55 ? (slow, mid, t / 0.55) : (mid, fast, (t - 0.55) / 0.45)
        return ((a.r + (b.r - a.r) * u) / 255, (a.g + (b.g - a.g) * u) / 255, (a.b + (b.b - a.b) * u) / 255)
    }

    /// The step for a speed against the swing's fastest stretch
    static func speedStep(_ fraction: Double) -> Int {
        let clamped = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        return Int((clamped * 10).rounded())
    }

    static func speedCGColor(step: Int, alpha: CGFloat = 1) -> CGColor {
        let rgb = speedSteps[min(max(step, 0), speedSteps.count - 1)]
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: space, components: [rgb.red, rgb.green, rgb.blue, alpha])
            ?? CGColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: alpha)
    }

    // MARK: Weight

    /// The review's line: 2 pt on a picture about 402 pt wide (an iPhone's width), so a share of
    /// the picture's width. Until 17 Nov 2026 it was 3.5 with a 7.5 glow: the owner found it heavy.
    static let lineShare: CGFloat = 2.0 / 402
    /// How much wider than the line its soft edge is, as a share of the picture's width
    static let glowExtraShare: CGFloat = 2.5 / 402
    static let glowOpacity: Double = 0.3
    /// The path after impact, so the way back and the way down stand out (0.35 at first; halved on
    /// the owner's word, 17 Nov 2026)
    static let fadedOpacity: Double = 0.18

    /// The line's width on a picture `width` wide, never thinner than `minimum`
    static func lineWidth(pictureWidth width: CGFloat, minimum: CGFloat = 1) -> CGFloat {
        max(minimum, width * lineShare)
    }

    static func glowWidth(pictureWidth width: CGFloat, minimum: CGFloat = 1) -> CGFloat {
        lineWidth(pictureWidth: width, minimum: minimum) + max(minimum * 1.25, width * glowExtraShare)
    }

    // MARK: Geometry

    /// One stroke of the path: an unbroken stretch in one colour and one strength
    struct Stroke<Colour: Equatable> {
        let path: CGPath
        let colour: Colour
        let faded: Bool
    }

    /// The path as strokes, a curve through `positions` (already placed where they are drawn).
    /// A point after a gap starts a new stroke with nothing joining it to the one before; a change
    /// of colour or strength starts a new stroke from the point before, so no segment is left
    /// undrawn between two colours.
    static func strokes<Colour: Equatable>(
        positions: [CGPoint], colours: [Colour], faded: [Bool], afterGap: [Bool]
    ) -> [Stroke<Colour>] {
        let count = positions.count
        guard count >= 2, colours.count == count, faded.count == count, afterGap.count == count else { return [] }
        var strokes: [Stroke<Colour>] = []
        let stretch = stretches(afterGap: afterGap)
        var path = CGMutablePath()
        var colour = colours[0]
        var isFaded = faded[0]
        var segments = 0
        path.move(to: positions[0])

        func finish() {
            if segments > 0 { strokes.append(Stroke(path: path, colour: colour, faded: isFaded)) }
            path = CGMutablePath()
            segments = 0
        }

        func addSegment(to index: Int) {
            let controls = curveControls(
                before: positions[max(stretch.first[index], index - 2)], from: positions[index - 1],
                to: positions[index], after: positions[min(stretch.last[index], index + 1)]
            )
            path.addCurve(to: positions[index], control1: controls.first, control2: controls.second)
            segments += 1
        }

        for index in 1 ..< count {
            if afterGap[index] {
                // The club head was not seen since the point before: the line stops there and
                // starts again here
                finish()
                colour = colours[index]
                isFaded = faded[index]
                path.move(to: positions[index])
            } else if colours[index] != colour || faded[index] != isFaded {
                finish()
                colour = colours[index]
                isFaded = faded[index]
                path.move(to: positions[index - 1])
                addSegment(to: index)
            } else {
                addSegment(to: index)
            }
        }
        finish()
        return strokes
    }

    /// The two control points of the curve from `from` to `to` that passes smoothly through the
    /// points either side (a Catmull-Rom curve). Each handle is no longer than a third of the
    /// stretch it belongs to, so points unevenly spaced cannot make the curve loop or overshoot.
    static func curveControls(before: CGPoint, from: CGPoint, to: CGPoint, after: CGPoint) -> (first: CGPoint, second: CGPoint) {
        let length = hypot(to.x - from.x, to.y - from.y)
        func handle(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
            let size = hypot(dx, dy)
            let limit = length / 3
            guard size > limit, size > 0 else { return CGPoint(x: dx, y: dy) }
            return CGPoint(x: dx * limit / size, y: dy * limit / size)
        }
        let out = handle((to.x - before.x) / 6, (to.y - before.y) / 6)
        let back = handle((after.x - from.x) / 6, (after.y - from.y) / 6)
        return (CGPoint(x: from.x + out.x, y: from.y + out.y), CGPoint(x: to.x - back.x, y: to.y - back.y))
    }

    /// For each point, the first and the last point of the unbroken stretch of path it is in.
    /// A point that comes after a gap begins a new stretch; the first point's own flag is not
    /// looked at (what came before it is not drawn).
    static func stretches(afterGap: [Bool]) -> (first: [Int], last: [Int]) {
        var first = [Int](repeating: 0, count: afterGap.count)
        var last = [Int](repeating: max(0, afterGap.count - 1), count: afterGap.count)
        var start = 0
        for index in afterGap.indices {
            if index > 0, afterGap[index] {
                for inside in start ..< index { last[inside] = index - 1 }
                start = index
            }
            first[index] = start
        }
        return (first, last)
    }

    /// Draws strokes into a Core Graphics context (the shared video): the soft edge, then the line
    static func draw<Colour: Equatable>(
        _ strokes: [Stroke<Colour>], in context: CGContext, lineWidth: CGFloat, glowWidth: CGFloat,
        colour: (Colour, CGFloat) -> CGColor
    ) {
        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes {
            let strength = stroke.faded ? fadedOpacity : 1
            context.setStrokeColor(colour(stroke.colour, CGFloat(glowOpacity * strength)))
            context.setLineWidth(glowWidth)
            context.addPath(stroke.path)
            context.strokePath()
            context.setStrokeColor(colour(stroke.colour, CGFloat(strength)))
            context.setLineWidth(lineWidth)
            context.addPath(stroke.path)
            context.strokePath()
        }
        context.restoreGState()
    }
}
