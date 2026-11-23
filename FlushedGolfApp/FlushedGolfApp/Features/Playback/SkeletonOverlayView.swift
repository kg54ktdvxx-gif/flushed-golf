import AVFoundation
import FlushedGolfCore
import os.log
import SwiftUI
import Synchronization

// MARK: - SkeletonDebugLog

/// Debug logging helper to avoid spamming console
private enum SkeletonDebugLog {
    static let hasLogged = Atomic<Bool>(false)
    static let logger = Logger(subsystem: "com.flushedgolf.app", category: "SkeletonDebug")
}

// MARK: - SkeletonOverlayView

/// Skeleton overlay view that renders 2D pose keypoints on top of video
/// Uses SwiftUI Canvas for 60fps rendering synchronized with video playback
///
/// **Visual style**: Sportsbox AI–inspired with a distinct red spine line,
/// large head indicator, and white limb connections.
///
/// **Phase 3 Update**: Checks cache version to determine if coordinates need transformation
/// - Version 1 (legacy): Coordinates in raw space, apply orientation transformation
/// - Version 2 (Phase 3): Coordinates in display space, use .portrait (identity)
struct SkeletonOverlayView: View {
    let keypoints: FrameKeypoints?
    let videoSize: CGSize
    let videoRect: CGRect
    let isVisible: Bool
    let orientation: FlushedGolfCore.VideoOrientation
    let cacheVersion: Int

    // MARK: - Style Constants

    /// Spine color (red/coral — matches reference screenshot)
    private let spineColor = Color(red: 0.92, green: 0.30, blue: 0.24) // ~#EB4D3D
    /// Limb color (white with slight transparency)
    private let limbColor = Color.white.opacity(0.85)
    /// Joint fill color
    private let jointFillColor = Color.white
    /// Head ring color (matches spine)
    private let headRingColor = Color(red: 0.92, green: 0.30, blue: 0.24)

    // Sizes cut by about a third on 17 Nov 2026 (were 5, 3, 5, 14, 4): the owner found the
    // skeleton heavy over the golfer
    /// Spine line width (the heaviest line)
    private let spineLineWidth: CGFloat = 3
    /// Limb line width (thinner)
    private let limbLineWidth: CGFloat = 2
    /// Regular joint radius
    private let jointRadius: CGFloat = 3
    /// Head circle radius
    private let headRadius: CGFloat = 8
    /// Head ring stroke width
    private let headRingWidth: CGFloat = 2

    var confidenceThreshold: Float = 0.3

    var body: some View {
        Canvas { context, _ in
            guard isVisible, let keypoints else { return }

            // Guard against invalid video size (causes NaN in transforms)
            guard videoSize.width > 0, videoSize.height > 0 else { return }

            // Create coordinate transformer
            // All pipeline v2 data is in display space (post-orientation).
            // Use .portrait (identity) — no additional rotation needed.
            // The Mar 3 "fix" using actual orientation was WRONG: it compensated for
            // VisionPose2DService's double-rotation bug instead of fixing the source.
            let transformer = CoordinateTransformer(
                videoSize: videoSize,
                viewRect: videoRect,
                orientation: .portrait // Identity — v2 display-space data needs no rotation
            )

            // Debug logging (once per session to avoid spam)
            // Use compare-exchange to atomically check and set the flag
            let (exchanged, _) = SkeletonDebugLog.hasLogged.compareExchange(
                expected: false,
                desired: true,
                ordering: .relaxed
            )
            if exchanged, let firstKeypoint = keypoints.keypoints.first {
                SkeletonDebugLog.logger
                    .notice(
                        "🔍 SKELETON DEBUG: videoSize=\(videoSize.width)x\(videoSize.height), videoRect=\(videoRect.origin.x),\(videoRect.origin.y),\(videoRect.width)x\(videoRect.height), videoOrientation=\(String(describing: orientation)), transformOrientation=.portrait, nose=(\(firstKeypoint.x),\(firstKeypoint.y))"
                    )
            }

            // 1. Draw limb connections (white, behind everything)
            drawLimbConnections(context: context, keypoints: keypoints, transformer: transformer)

            // 2. Draw spine line (red, on top of limbs)
            drawSpine(context: context, keypoints: keypoints, transformer: transformer)

            // 3. Draw joints (small white dots)
            drawJoints(context: context, keypoints: keypoints, transformer: transformer)

            // 4. Draw head indicator (large red-ringed circle, topmost layer)
            drawHead(context: context, keypoints: keypoints, transformer: transformer)
        }
    }

    // MARK: - Coordinate Helper

    /// Transform a normalized keypoint to view coordinates
    private func viewPoint(for keypoint: Keypoint2D, transformer: CoordinateTransformer) -> CGPoint? {
        guard keypoint.isValid(threshold: confidenceThreshold) else { return nil }
        let normalized = Point<NormalizedSpace>(x: CGFloat(keypoint.position.x), y: CGFloat(keypoint.position.y))
        let point = transformer.transform(normalized, to: ViewSpace.self).cgPoint
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return point
    }

    /// Compute the midpoint of two keypoints (e.g. midHip, midShoulder)
    private func midpoint(a: Keypoint2D, b: Keypoint2D, transformer: CoordinateTransformer) -> CGPoint? {
        guard a.isValid(threshold: confidenceThreshold),
              b.isValid(threshold: confidenceThreshold) else { return nil }
        let mx = (a.position.x + b.position.x) / 2
        let my = (a.position.y + b.position.y) / 2
        let normalized = Point<NormalizedSpace>(x: CGFloat(mx), y: CGFloat(my))
        let point = transformer.transform(normalized, to: ViewSpace.self).cgPoint
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return point
    }

    // MARK: - Spine Drawing (Red / Coral)

    /// Draws the spine line: midHip → midShoulder → nose
    private func drawSpine(context: GraphicsContext, keypoints: FrameKeypoints, transformer: CoordinateTransformer) {
        guard videoRect.width > 0, videoRect.height > 0 else { return }

        let lh = keypoints.keypoints[safe: KeypointIndex.leftHip.rawValue]
        let rh = keypoints.keypoints[safe: KeypointIndex.rightHip.rawValue]
        let ls = keypoints.keypoints[safe: KeypointIndex.leftShoulder.rawValue]
        let rs = keypoints.keypoints[safe: KeypointIndex.rightShoulder.rawValue]
        let nose = keypoints.keypoints[safe: KeypointIndex.nose.rawValue]

        guard let lh, let rh, let ls, let rs else { return }

        let midHipPt = midpoint(a: lh, b: rh, transformer: transformer)
        let midShoulderPt = midpoint(a: ls, b: rs, transformer: transformer)
        let nosePt = nose.flatMap { viewPoint(for: $0, transformer: transformer) }

        // Draw available segments of the spine
        var spinePath = Path()
        var started = false

        if let p = midHipPt {
            spinePath.move(to: p)
            started = true
        }
        if let p = midShoulderPt {
            if started { spinePath.addLine(to: p) } else { spinePath.move(to: p)
                started = true
            }
        }
        if let p = nosePt {
            if started { spinePath.addLine(to: p) } else { spinePath.move(to: p) }
        }

        guard started else { return }

        context.stroke(
            spinePath,
            with: .color(spineColor),
            style: StrokeStyle(lineWidth: spineLineWidth, lineCap: .round, lineJoin: .round)
        )
    }

    // MARK: - Limb Connections (White / Gray)

    private func drawLimbConnections(
        context: GraphicsContext,
        keypoints: FrameKeypoints,
        transformer: CoordinateTransformer
    ) {
        guard videoRect.width > 0, videoRect.height > 0 else { return }

        // Limb connections — everything except spine (midHip-midShoulder-nose)
        let limbConnections: [(KeypointIndex, KeypointIndex)] = [
            // Torso cross-braces
            (.leftShoulder, .rightShoulder),
            (.leftHip, .rightHip),
            // Shoulder-to-hip (side torso frame)
            (.leftShoulder, .leftHip),
            (.rightShoulder, .rightHip),
            // Left arm
            (.leftShoulder, .leftElbow),
            (.leftElbow, .leftWrist),
            // Right arm
            (.rightShoulder, .rightElbow),
            (.rightElbow, .rightWrist),
            // Left leg
            (.leftHip, .leftKnee),
            (.leftKnee, .leftAnkle),
            // Right leg
            (.rightHip, .rightKnee),
            (.rightKnee, .rightAnkle)
        ]

        for (startIdx, endIdx) in limbConnections {
            guard let startKp = keypoints.keypoints[safe: startIdx.rawValue],
                  let endKp = keypoints.keypoints[safe: endIdx.rawValue],
                  let startPt = viewPoint(for: startKp, transformer: transformer),
                  let endPt = viewPoint(for: endKp, transformer: transformer) else {
                continue
            }

            let avgConf = Double((startKp.confidence + endKp.confidence) / 2)

            var path = Path()
            path.move(to: startPt)
            path.addLine(to: endPt)

            context.stroke(
                path,
                with: .color(limbColor.opacity(avgConf)),
                style: StrokeStyle(lineWidth: limbLineWidth, lineCap: .round)
            )
        }
    }

    // MARK: - Joint Drawing (Small White Dots)

    private func drawJoints(context: GraphicsContext, keypoints: FrameKeypoints, transformer: CoordinateTransformer) {
        guard videoRect.width > 0, videoRect.height > 0 else { return }

        // Draw all joints EXCEPT nose (nose gets the special head treatment)
        for (index, keypoint) in keypoints.keypoints.enumerated() {
            guard index != KeypointIndex.nose.rawValue,
                  // Skip face keypoints — they clutter the view
                  index != KeypointIndex.leftEye.rawValue,
                  index != KeypointIndex.rightEye.rawValue,
                  index != KeypointIndex.leftEar.rawValue,
                  index != KeypointIndex.rightEar.rawValue,
                  let point = viewPoint(for: keypoint, transformer: transformer) else {
                continue
            }

            let opacity = Double(keypoint.confidence)

            // White filled circle
            let circle = Circle().path(in: CGRect(
                x: point.x - jointRadius,
                y: point.y - jointRadius,
                width: jointRadius * 2,
                height: jointRadius * 2
            ))

            context.fill(circle, with: .color(jointFillColor.opacity(opacity)))

            // Subtle border
            context.stroke(
                circle,
                with: .color(Color.white.opacity(opacity * 0.5)),
                lineWidth: 0.75
            )
        }

        // Also draw virtual midHip and midShoulder as small joints
        let lh = keypoints.keypoints[safe: KeypointIndex.leftHip.rawValue]
        let rh = keypoints.keypoints[safe: KeypointIndex.rightHip.rawValue]
        let ls = keypoints.keypoints[safe: KeypointIndex.leftShoulder.rawValue]
        let rs = keypoints.keypoints[safe: KeypointIndex.rightShoulder.rawValue]

        if let lh, let rh, let pt = midpoint(a: lh, b: rh, transformer: transformer) {
            let avgConf = Double((lh.confidence + rh.confidence) / 2)
            let circle = Circle().path(in: CGRect(
                x: pt.x - jointRadius,
                y: pt.y - jointRadius,
                width: jointRadius * 2,
                height: jointRadius * 2
            ))
            context.fill(circle, with: .color(jointFillColor.opacity(avgConf)))
        }
        if let ls, let rs, let pt = midpoint(a: ls, b: rs, transformer: transformer) {
            let avgConf = Double((ls.confidence + rs.confidence) / 2)
            let circle = Circle().path(in: CGRect(
                x: pt.x - jointRadius,
                y: pt.y - jointRadius,
                width: jointRadius * 2,
                height: jointRadius * 2
            ))
            context.fill(circle, with: .color(jointFillColor.opacity(avgConf)))
        }
    }

    // MARK: - Head Drawing (Large Red-Ringed Circle)

    private func drawHead(context: GraphicsContext, keypoints: FrameKeypoints, transformer: CoordinateTransformer) {
        guard let noseKp = keypoints.keypoints[safe: KeypointIndex.nose.rawValue],
              let center = viewPoint(for: noseKp, transformer: transformer) else { return }

        let opacity = Double(noseKp.confidence)

        // Dark filled circle (inner)
        let innerCircle = Circle().path(in: CGRect(
            x: center.x - headRadius,
            y: center.y - headRadius,
            width: headRadius * 2,
            height: headRadius * 2
        ))
        // A light tint, not a solid disc: the golfer's head stays visible under it
        context.fill(innerCircle, with: .color(Color(white: 0.15).opacity(opacity * 0.35)))

        // Red/coral ring (outer stroke)
        context.stroke(
            innerCircle,
            with: .color(headRingColor.opacity(opacity)),
            lineWidth: headRingWidth
        )

        // Small white dot in center
        let dotRadius: CGFloat = 2
        let centerDot = Circle().path(in: CGRect(
            x: center.x - dotRadius,
            y: center.y - dotRadius,
            width: dotRadius * 2,
            height: dotRadius * 2
        ))
        context.fill(centerDot, with: .color(Color.white.opacity(opacity)))
    }
}

// MARK: - Safe Array Access

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Preview

#Preview {
    ZStack {
        Color.black

        // Mock skeleton data
        let containerSize = CGSize(width: 300, height: 533)
        let videoSize = CGSize(width: 1080, height: 1920)
        let videoRect = OverlayLayoutHelper.calculateVideoRect(containerSize: containerSize, videoSize: videoSize)

        SkeletonOverlayView(
            keypoints: createMockKeypoints(),
            videoSize: videoSize,
            videoRect: videoRect,
            isVisible: true,
            orientation: .portrait,
            cacheVersion: 1
        )
        .frame(width: 300, height: 533)
    }
}

private func createMockKeypoints() -> FrameKeypoints {
    // Create a simple T-pose for preview
    let keypoints = [
        Keypoint2D(position: SIMD2<Float>(0.5, 0.2), confidence: 0.9), // nose
        Keypoint2D(position: SIMD2<Float>(0.48, 0.18), confidence: 0.9), // leftEye
        Keypoint2D(position: SIMD2<Float>(0.52, 0.18), confidence: 0.9), // rightEye
        Keypoint2D(position: SIMD2<Float>(0.46, 0.17), confidence: 0.8), // leftEar
        Keypoint2D(position: SIMD2<Float>(0.54, 0.17), confidence: 0.8), // rightEar
        Keypoint2D(position: SIMD2<Float>(0.42, 0.35), confidence: 0.95), // leftShoulder
        Keypoint2D(position: SIMD2<Float>(0.58, 0.35), confidence: 0.95), // rightShoulder
        Keypoint2D(position: SIMD2<Float>(0.38, 0.5), confidence: 0.9), // leftElbow
        Keypoint2D(position: SIMD2<Float>(0.62, 0.5), confidence: 0.9), // rightElbow
        Keypoint2D(position: SIMD2<Float>(0.35, 0.65), confidence: 0.85), // leftWrist
        Keypoint2D(position: SIMD2<Float>(0.65, 0.65), confidence: 0.85), // rightWrist
        Keypoint2D(position: SIMD2<Float>(0.45, 0.6), confidence: 0.9), // leftHip
        Keypoint2D(position: SIMD2<Float>(0.55, 0.6), confidence: 0.9), // rightHip
        Keypoint2D(position: SIMD2<Float>(0.44, 0.75), confidence: 0.85), // leftKnee
        Keypoint2D(position: SIMD2<Float>(0.56, 0.75), confidence: 0.85), // rightKnee
        Keypoint2D(position: SIMD2<Float>(0.43, 0.9), confidence: 0.8), // leftAnkle
        Keypoint2D(position: SIMD2<Float>(0.57, 0.9), confidence: 0.8) // rightAnkle
    ]

    return FrameKeypoints(
        frameId: UUID(),
        frameIndex: 0,
        timestamp: 0.0,
        keypoints: keypoints,
        boundingBox: NormalizedRect(x: 0.3, y: 0.1, width: 0.4, height: 0.8),
        clubKeypoints: nil,
        isSmoothed: false
    )
}
