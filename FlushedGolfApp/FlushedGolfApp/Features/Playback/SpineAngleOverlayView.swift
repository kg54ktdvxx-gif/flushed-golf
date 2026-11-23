import FlushedGolfCore
import SwiftUI

// MARK: - SpineAngleOverlayView

/// Live spine angle on every frame: the line from the centre of the hips to the centre of the
/// shoulders, a vertical reference from the hips, and the angle between them. Down the line this is
/// the forward bend; face on it is the side bend. Measured in view space, where the video keeps its
/// aspect ratio, so the angle is the one in the video.
struct SpineAngleOverlayView: View {
    let keypoints: FrameKeypoints?
    let videoRect: CGRect

    var confidenceThreshold: Float = 0.3

    private static let color = Color(hex: 0xFFD60A)

    var body: some View {
        Canvas { context, _ in
            guard let spine = Self.spine(from: keypoints, videoRect: videoRect, threshold: confidenceThreshold) else { return }
            let hips = spine.hips
            let shoulders = spine.shoulders
            let length = hypot(shoulders.x - hips.x, shoulders.y - hips.y)
            guard length > 8 else { return }
            let up = CGPoint(x: hips.x, y: hips.y - length)

            var reference = Path()
            reference.move(to: hips)
            reference.addLine(to: up)
            context.stroke(reference, with: .color(Self.color.opacity(0.8)), style: StrokeStyle(lineWidth: 1.6, dash: [4, 4]))

            var line = Path()
            line.move(to: hips)
            line.addLine(to: shoulders)
            context.stroke(line, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 4.4, lineCap: .round))
            context.stroke(line, with: .color(Self.color), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))

            // Arc from the vertical to the spine
            let start = -CGFloat.pi / 2
            let end = atan2(shoulders.y - hips.y, shoulders.x - hips.x)
            var sweep = end - start
            if sweep > .pi { sweep -= 2 * .pi }
            if sweep < -.pi { sweep += 2 * .pi }
            let radius = min(34, length * 0.4)
            var arc = Path()
            for step in 0 ... 20 {
                let t = start + sweep * CGFloat(step) / 20
                let point = CGPoint(x: hips.x + radius * cos(t), y: hips.y + radius * sin(t))
                if step == 0 { arc.move(to: point) } else { arc.addLine(to: point) }
            }
            context.stroke(arc, with: .color(Self.color), lineWidth: 2)

            let label = context.resolve(
                Text(String(format: "%.1f°", spine.degrees))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Self.color)
            )
            let size = label.measure(in: CGSize(width: 200, height: 40))
            // Beside the middle of the spine, on the side away from the bend
            let side: CGFloat = shoulders.x >= hips.x ? 1 : -1
            let center = CGPoint(
                x: (hips.x + shoulders.x) / 2 + side * (size.width / 2 + 16),
                y: (hips.y + shoulders.y) / 2
            )
            let pill = CGRect(x: center.x - size.width / 2 - 7, y: center.y - size.height / 2 - 2, width: size.width + 14, height: size.height + 4)
            context.fill(RoundedRectangle(cornerRadius: 6, style: .continuous).path(in: pill), with: .color(AppColors.Studio.ground.opacity(0.82)))
            context.stroke(RoundedRectangle(cornerRadius: 6, style: .continuous).path(in: pill), with: .color(Self.color), lineWidth: 1)
            context.draw(label, at: center)
        }
        .allowsHitTesting(false)
    }

    /// Hip and shoulder centres in view space, and the spine's angle from vertical in degrees (0–180)
    nonisolated static func spine(
        from keypoints: FrameKeypoints?,
        videoRect: CGRect,
        threshold: Float
    ) -> (hips: CGPoint, shoulders: CGPoint, degrees: CGFloat)? {
        guard let keypoints,
              let leftHip = keypoints.leftHip, let rightHip = keypoints.rightHip,
              let leftShoulder = keypoints.leftShoulder, let rightShoulder = keypoints.rightShoulder,
              [leftHip, rightHip, leftShoulder, rightShoulder].allSatisfy({ $0.isValid(threshold: threshold) })
        else { return nil }

        func view(_ a: Keypoint2D, _ b: Keypoint2D) -> CGPoint {
            let mid = (a.position + b.position) / 2
            return CGPoint(x: CGFloat(mid.x), y: CGFloat(mid.y)).denormalized(in: videoRect)
        }
        let hips = view(leftHip, rightHip)
        let shoulders = view(leftShoulder, rightShoulder)
        let dx = shoulders.x - hips.x
        let dy = hips.y - shoulders.y // up is positive
        guard dx != 0 || dy != 0 else { return nil }
        let degrees = abs(atan2(dx, dy)) * 180 / .pi
        return (hips, shoulders, degrees)
    }
}
