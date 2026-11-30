import FlushedGolfCore
import os
import SwiftUI

private let trailLog = Logger(subsystem: "com.flushedgolf", category: "ClubTrail")

// MARK: - ClubTrailOverlayView

/// High-performance club trail overlay view.
/// Renders pre-processed trail points from the ViewModel.
struct ClubTrailOverlayView: View {
    let fullSmoothedTrail: [VideoPlayerViewModel.ProcessedTrailPoint]
    let currentFrame: Int
    /// Playback time in seconds. When given, the path is revealed by each point's time; the frame
    /// number is the fallback for points without one.
    var currentTime: TimeInterval?

    /// True while the video is playing. See `isRevealed`.
    var isPlaying: Bool = false

    /// Whether a point of the path has been reached by playback. By time when both the point and
    /// the player have one, because frames are not evenly spaced and a frame number worked out from
    /// the time drifts; by frame number otherwise.
    ///
    /// Paused or stepping, the path ends on the frame on screen (1 ms of slack for rounding; frames
    /// are at least 4 ms apart). Until 15 Nov 2026 it always ran two frames ahead, which put the
    /// tip a seventh of the picture's width past the club head on a paused downswing frame.
    /// Playing, the two frames of lead stay: the reported time trails the picture a little.
    static func isRevealed(
        _ point: VideoPlayerViewModel.ProcessedTrailPoint,
        currentFrame: Int,
        currentTime: TimeInterval?,
        isPlaying: Bool = false
    ) -> Bool {
        if let currentTime, currentTime.isFinite, let time = point.time {
            return time <= currentTime + (isPlaying ? 2.0 / 240.0 : 0.001)
        }
        return point.frameIndex <= currentFrame + (isPlaying ? 2 : 0)
    }

    let videoSize: CGSize
    let videoRect: CGRect
    let isVisible: Bool

    // Customization options
    /// Thinner since 17 Nov 2026 (was 3.5 with a 7.5 glow): the owner found the line heavy over the club
    var trailWidth: CGFloat = 2.0
    /// How much wider than the line its soft edge is
    var glowExtra: CGFloat = 2.5
    /// The path after this moment (impact) is drawn fainter, so the way back and the way down stand
    /// out and the follow-through does not cover them. Nil: the whole path at full strength.
    var fadeAfter: TimeInterval?
    /// How strong the path is after `fadeAfter` (0.35 at first; halved on the owner's word the same day)
    var fadedOpacity: Double = ClubPathStyle.fadedOpacity
    /// W1.4: when true, fade trail segments by their source tier and detection
    /// confidence — YOLO measurements are crisp, Kalman extrapolations are
    /// faded. Defaults `false` so production rendering is unchanged.
    var showConfidence: Bool = false
    /// Colour the path by speed (blue slow → orange fast) instead of by swing phase
    var colorBySpeed: Bool = false

    /// Opacity for a trail segment given its source + confidence. Calibrated
    /// so real measurements stay visible and pure extrapolations dim noticeably.
    static func segmentOpacity(source: ClubDetectionSource, confidence: Float) -> Double {
        switch source {
        case .yolo:
            if confidence >= 0.85 { return 1.00 }
            if confidence >= 0.50 { return 0.85 }
            return 0.65
        case .motion:
            // Seen in the picture's change: a measurement, a little less exact than the detector's best
            return 0.85
        case .visionTracker, .opticalFlow, .vtOpticalFlow:
            return 0.70
        case .interpolated:
            return 0.55
        case .kalmanPredicted:
            return 0.40
        }
    }

    /// Per-segment line width — synthetic points get thinner lines so the
    /// honest measurements visually dominate.
    static func segmentWidth(base: CGFloat, source: ClubDetectionSource) -> CGFloat {
        switch source {
        case .yolo, .motion, .visionTracker, .opticalFlow, .vtOpticalFlow: return base
        case .interpolated: return base * 0.75
        case .kalmanPredicted: return base * 0.6
        }
    }

    /// Whether a point is on the fainter stretch after impact
    func isFaded(_ point: VideoPlayerViewModel.ProcessedTrailPoint) -> Bool {
        guard let fadeAfter, let time = point.time else { return false }
        return time > fadeAfter + 0.001
    }

    var body: some View {
        if !isVisible || fullSmoothedTrail.isEmpty {
            Color.clear
        } else {
            Canvas { context, _ in
                let visiblePoints = fullSmoothedTrail
                    .filter {
                        Self.isRevealed($0, currentFrame: currentFrame, currentTime: currentTime, isPlaying: isPlaying)
                    }
                    .map { colorBySpeed ? $0.recolored($0.speedColor) : $0 }
                guard visiblePoints.count >= 2 else { return }

                let transformer = CoordinateTransformer(
                    videoSize: videoSize,
                    viewRect: videoRect,
                    orientation: .portrait
                )

                if showConfidence {
                    drawConfidenceAware(visiblePoints: visiblePoints, transformer: transformer, context: context)
                } else {
                    drawColorGrouped(visiblePoints: visiblePoints, transformer: transformer, context: context)
                }
            }
        }
    }

    // MARK: - A curve through the points

    /// The curve and the stretches between gaps are `ClubPathStyle`'s, shared with the shared
    /// video and the Swings tiles (29 Nov 2026)
    static func curveControls(before: CGPoint, from: CGPoint, to: CGPoint, after: CGPoint) -> (first: CGPoint, second: CGPoint) {
        ClubPathStyle.curveControls(before: before, from: from, to: to, after: after)
    }

    static func stretches(afterGap: [Bool]) -> (first: [Int], last: [Int]) {
        ClubPathStyle.stretches(afterGap: afterGap)
    }

    // MARK: - Production renderer (color-grouped)

    private func drawColorGrouped(
        visiblePoints: [VideoPlayerViewModel.ProcessedTrailPoint],
        transformer: CoordinateTransformer,
        context: GraphicsContext
    ) {
        // The path is a curve through its points, not straight lines between them. At 240 frames
        // a second the points are a few pixels apart and it makes no difference; at 30 the lines
        // were a fifth of the picture long and met at corners no club makes (owner, 17 Nov 2026).
        let positions = visiblePoints.map {
            transformer.transform(Point<NormalizedSpace>(x: $0.point.x, y: $0.point.y), to: ViewSpace.self).cgPoint
        }
        let strokes = ClubPathStyle.strokes(
            positions: positions, colours: visiblePoints.map(\.color),
            faded: visiblePoints.map(isFaded), afterGap: visiblePoints.map(\.afterGap)
        )
        for stroke in strokes {
            let path = Path(stroke.path)
            let strength = stroke.faded ? fadedOpacity : 1.0
            context.stroke(
                path,
                with: .color(stroke.colour.opacity(ClubPathStyle.glowOpacity * strength)),
                style: StrokeStyle(lineWidth: trailWidth + glowExtra, lineCap: .round, lineJoin: .round)
            )
            context.stroke(
                path,
                with: .color(stroke.colour.opacity(strength)),
                style: StrokeStyle(lineWidth: trailWidth, lineCap: .round, lineJoin: .round)
            )
        }
    }

    // MARK: - Debug renderer (confidence-aware, alpha + width by source)

    private func drawConfidenceAware(
        visiblePoints: [VideoPlayerViewModel.ProcessedTrailPoint],
        transformer: CoordinateTransformer,
        context: GraphicsContext
    ) {
        // Render segment-by-segment so each line picks up its own source's
        // opacity + width. ~270 segments per swing — well within budget.
        for i in 1 ..< visiblePoints.count {
            let p0 = visiblePoints[i - 1]
            let p1 = visiblePoints[i]
            // Nothing joins two points the club head went unseen between
            if p1.afterGap { continue }

            let v0 = transformer.transform(
                Point<NormalizedSpace>(x: p0.point.x, y: p0.point.y),
                to: ViewSpace.self
            ).cgPoint
            let v1 = transformer.transform(
                Point<NormalizedSpace>(x: p1.point.x, y: p1.point.y),
                to: ViewSpace.self
            ).cgPoint

            // Use the receiving point's source/confidence for the segment
            let opacity = Self.segmentOpacity(source: p1.source, confidence: p1.confidence) * (isFaded(p1) ? fadedOpacity : 1)
            let width = Self.segmentWidth(base: trailWidth, source: p1.source)

            var segment = Path()
            segment.move(to: v0)
            segment.addLine(to: v1)

            // Glow (skipped for low-opacity sources to avoid muddy compositing)
            if opacity > 0.55 {
                context.stroke(
                    segment,
                    with: .color(p1.color.opacity(opacity * 0.4)),
                    style: StrokeStyle(lineWidth: width + glowExtra, lineCap: .round, lineJoin: .round)
                )
            }
            context.stroke(
                segment,
                with: .color(p1.color.opacity(opacity)),
                style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
            )
        }
    }
}

// MARK: - Preview

#Preview {
    ZStack {
        Color.black

        let containerSize = CGSize(width: 300, height: 533)
        let videoSize = CGSize(width: 1080, height: 1920)
        let videoRect = OverlayLayoutHelper.calculateVideoRect(containerSize: containerSize, videoSize: videoSize)

        ClubTrailOverlayView(
            fullSmoothedTrail: [],
            currentFrame: 0,
            videoSize: videoSize,
            videoRect: videoRect,
            isVisible: true
        )
        .frame(width: 300, height: 533)
    }
}
