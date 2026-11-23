import FlushedGolfCore
import Foundation
import SwiftUI

// MARK: - SnapJoint

/// A body or club point a dragged drawing point can snap to, in view space
struct SnapJoint: Equatable {
    let name: String
    let point: CGPoint

    /// Joints of the frame on screen, mapped into the view where the video is drawn in `videoRect`.
    /// Adds the centres of the hips and shoulders, the usual ends of a spine-angle line.
    static func joints(from keypoints: FrameKeypoints?, videoRect: CGRect, minimumConfidence: Float = 0.3) -> [SnapJoint] {
        guard let keypoints, videoRect.width > 0, videoRect.height > 0 else { return [] }
        func view(_ position: SIMD2<Float>) -> CGPoint {
            CGPoint(x: CGFloat(position.x), y: CGFloat(position.y)).denormalized(in: videoRect)
        }

        var joints: [SnapJoint] = []
        for index in KeypointIndex.allCases {
            guard let keypoint = keypoints.keypoint(at: index), keypoint.isValid(threshold: minimumConfidence) else { continue }
            joints.append(SnapJoint(name: Self.sentenceCase(index.name), point: view(keypoint.position)))
        }
        if let left = keypoints.leftHip, let right = keypoints.rightHip,
           left.isValid(threshold: minimumConfidence), right.isValid(threshold: minimumConfidence) {
            joints.append(SnapJoint(name: "Centre of hips", point: view((left.position + right.position) / 2)))
        }
        if let left = keypoints.leftShoulder, let right = keypoints.rightShoulder,
           left.isValid(threshold: minimumConfidence), right.isValid(threshold: minimumConfidence) {
            joints.append(SnapJoint(name: "Centre of shoulders", point: view((left.position + right.position) / 2)))
        }
        return joints
    }

    /// "Left Hip" → "Left hip"
    private static func sentenceCase(_ name: String) -> String {
        guard let first = name.first else { return name }
        return first.uppercased() + name.dropFirst().lowercased()
    }
}

// MARK: - DrawingCanvasView

/// Draws the swing's annotations over the video and, in drawing mode, turns touches into shapes:
/// drag to draw with the current tool, drag a selected shape's handle to reshape it, drag the
/// selected shape to move it, tap a shape to select it.
struct DrawingCanvasView: View {
    @Bindable var state: DrawingState
    /// Where the video is drawn in this view; drawings are stored relative to it
    let videoRect: CGRect
    /// Frame on screen, for shapes drawn on one frame only
    let frameIndex: Int
    /// Joints of the frame on screen, for snapping
    let joints: [SnapJoint]

    @State private var interaction: Interaction?
    /// View-space point being dragged, for the snap label
    @State private var activePoint: CGPoint?

    private static let handleHitRadius: CGFloat = 26
    private static let shapeHitDistance: CGFloat = 16
    private static let jointSnapRadius: CGFloat = 22
    private static let tapSlop: CGFloat = 6
    private static let minimumExtent: CGFloat = 12

    private enum Interaction {
        case reshape(id: UUID, handle: Int, original: AnnotationShape)
        case move(id: UUID, original: AnnotationShape, start: CGPoint)
        case create(start: CGPoint)
        /// Select tool touched empty space
        case idle
    }

    private var aspect: CGFloat {
        videoRect.height > 0 ? videoRect.width / videoRect.height : 1
    }

    var body: some View {
        Canvas { context, _ in
            guard state.showsAnnotations else { return }
            for annotation in state.annotations where annotation.isVisible(atFrame: frameIndex) {
                draw(annotation, isSelected: annotation.id == state.selectedID, in: &context)
            }
            if let draft = state.draft {
                draw(draft, isSelected: false, isDraft: true, in: &context)
            }
            if let label = state.snapLabel, let point = activePoint {
                drawPill(
                    "Snapped to \(label.lowercased())",
                    at: CGPoint(x: point.x, y: point.y + 30),
                    fill: AppColors.Studio.ground.opacity(0.88),
                    text: state.currentColor.color,
                    outline: state.currentColor.color.opacity(0.6),
                    size: 11,
                    weight: .semibold,
                    design: .default,
                    in: &context
                )
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if interaction == nil { begin(at: value.startLocation) }
                    change(to: value.location)
                }
                .onEnded { value in
                    end(at: value.location, from: value.startLocation)
                },
            isEnabled: state.isDrawingEnabled
        )
        .allowsHitTesting(state.isDrawingEnabled)
        .accessibilityElement()
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        let count = state.annotations.count(where: { $0.isVisible(atFrame: frameIndex) })
        return count == 1 ? "1 drawing" : "\(count) drawings"
    }

    // MARK: - Gesture

    private func begin(at location: CGPoint) {
        let selected = state.selected.flatMap { $0.isVisible(atFrame: frameIndex) ? $0 : nil }

        // A selected shape's handles win, whatever the tool, so a new shape can be tuned straight away
        if let selected, let handle = nearestHandle(of: selected.shape, to: location) {
            state.beginEdit()
            interaction = .reshape(id: selected.id, handle: handle, original: selected.shape)
            return
        }
        if let selected, selected.shape.distance(to: location, videoRect: videoRect) < Self.shapeHitDistance {
            state.beginEdit()
            interaction = .move(id: selected.id, original: selected.shape, start: location)
            return
        }
        if state.currentTool == .select {
            if let hit = topShape(at: location) {
                state.selectedID = hit.id
                state.beginEdit()
                interaction = .move(id: hit.id, original: hit.shape, start: location)
            } else {
                state.selectedID = nil
                interaction = .idle
            }
            return
        }

        state.selectedID = nil
        let start = snapsWithTool ? snap(location) : location
        interaction = .create(start: start)
        updateDraft(start: start, end: start)
    }

    private func change(to location: CGPoint) {
        guard let interaction else { return }
        switch interaction {
        case let .reshape(id, handle, original):
            let point = reshapeSnaps(original) ? snap(location) : location
            activePoint = point
            state.updateShape(id: id, to: original.movingHandle(handle, to: point.normalized(in: videoRect)))

        case let .move(id, original, start):
            let offset = CGVector(
                dx: (location.x - start.x) / max(videoRect.width, 1),
                dy: (location.y - start.y) / max(videoRect.height, 1)
            )
            state.updateShape(id: id, to: original.translated(by: offset))

        case let .create(start):
            var end = location
            switch state.currentTool {
            case .line, .arrow:
                let snapped = snap(location)
                end = state.snapLabel == nil ? state.snapAngle(location, from: start) : snapped
            case .angle, .plane, .hLine, .vLine:
                end = snap(location)
            default:
                break
            }
            activePoint = end
            updateDraft(start: start, end: end)

        case .idle:
            break
        }
    }

    private func end(at location: CGPoint, from start: CGPoint) {
        defer {
            interaction = nil
            activePoint = nil
            state.snapLabel = nil
            lastSnapName = nil
        }
        guard let interaction else { return }

        switch interaction {
        case .reshape, .move:
            state.endEdit()

        case .create:
            let moved = hypot(location.x - start.x, location.y - start.y)
            let placesOnTap = state.currentTool == .hLine || state.currentTool == .vLine
            guard var draft = state.draft else { return }
            state.draft = nil

            if moved < Self.tapSlop, !placesOnTap {
                // A tap with a drawing tool selects the shape under it instead of leaving a dot
                state.selectedID = topShape(at: location)?.id
                return
            }
            guard draft.shape.extent(videoRect: videoRect) >= Self.minimumExtent else { return }
            if case let .angle(vertex, first, _) = draft.shape {
                draft.shape = .angle(vertex: vertex, first: first, second: Self.defaultSecondArm(vertex: vertex, first: first, aspect: aspect))
            }
            state.add(draft)

        case .idle:
            break
        }
    }

    /// Second arm of a new angle: straight up or down from the corner, the same way as the first arm.
    /// Most golf angles are read against the vertical (spine tilt, shaft lean, posture); dragging the
    /// third point measures anything else.
    nonisolated static func defaultSecondArm(vertex: CGPoint, first: CGPoint, aspect: CGFloat) -> CGPoint {
        let dx = (first.x - vertex.x) * aspect
        let dy = first.y - vertex.y
        let length = max(hypot(dx, dy), 0.05)
        let direction: CGFloat = dy > 0 ? 1 : -1
        return CGPoint(x: vertex.x, y: vertex.y + direction * length)
    }

    // MARK: - Draft

    private func updateDraft(start: CGPoint, end: CGPoint) {
        let a = start.normalized(in: videoRect)
        let b = end.normalized(in: videoRect)
        let shape: AnnotationShape? = switch state.currentTool {
        case .line: .line(start: a, end: b)
        case .arrow: .arrow(start: a, end: b)
        case .angle: .angle(vertex: a, first: b, second: b)
        case .rectangle: .box(corner: a, opposite: b)
        case .circle: .circle(center: a, edge: b)
        case .freehand:
            if case let .freehand(points) = state.draft?.shape {
                .freehand(points: points + [b])
            } else {
                .freehand(points: [a])
            }
        case .plane: .plane(start: a, end: b)
        case .hLine: .horizontal(y: b.y)
        case .vLine: .vertical(x: b.x)
        case .select: nil
        }
        guard let shape else { return }
        state.draft = Annotation(
            id: state.draft?.id ?? UUID(),
            shape: shape,
            color: state.currentColor,
            lineWidth: state.currentLineWidth,
            frameIndex: state.drawsOnCurrentFrameOnly ? frameIndex : nil
        )
    }

    // MARK: - Snapping

    @State private var lastSnapName: String?

    private var snapsWithTool: Bool {
        switch state.currentTool {
        case .line, .arrow, .angle, .plane, .hLine, .vLine: true
        default: false
        }
    }

    private func reshapeSnaps(_ shape: AnnotationShape) -> Bool {
        switch shape {
        case .line, .arrow, .angle, .plane, .horizontal, .vertical: true
        default: false
        }
    }

    /// Nearest joint within reach, or the point itself. Sets the snap label and ticks once on arrival.
    private func snap(_ location: CGPoint) -> CGPoint {
        guard state.snapsToJoints,
              let nearest = joints.min(by: { distance($0.point, location) < distance($1.point, location) }),
              distance(nearest.point, location) < Self.jointSnapRadius
        else {
            state.snapLabel = nil
            lastSnapName = nil
            return location
        }
        if lastSnapName != nearest.name {
            lastSnapName = nearest.name
            UISelectionFeedbackGenerator().selectionChanged()
        }
        state.snapLabel = nearest.name
        return nearest.point
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    // MARK: - Hit testing

    private func nearestHandle(of shape: AnnotationShape, to location: CGPoint) -> Int? {
        let handles = shape.handles.map { $0.denormalized(in: videoRect) }
        guard let index = handles.indices.min(by: { distance(handles[$0], location) < distance(handles[$1], location) }),
              distance(handles[index], location) < Self.handleHitRadius
        else { return nil }
        return index
    }

    /// Top-most visible shape whose stroke is under the finger
    private func topShape(at location: CGPoint) -> Annotation? {
        state.annotations.reversed().first {
            $0.isVisible(atFrame: frameIndex) && $0.shape.distance(to: location, videoRect: videoRect) < Self.shapeHitDistance
        }
    }

    // MARK: - Rendering

    private func draw(_ annotation: Annotation, isSelected: Bool, isDraft: Bool = false, in context: inout GraphicsContext) {
        let color = annotation.color.color
        let width = annotation.lineWidth
        func view(_ p: CGPoint) -> CGPoint { p.denormalized(in: videoRect) }

        switch annotation.shape {
        case let .line(start, end):
            var path = Path()
            path.move(to: view(start))
            path.addLine(to: view(end))
            stroke(path, color: color, width: width, isSelected: isSelected, in: &context)
            if isSelected || isDraft, let degrees = annotation.shape.inclinationDegrees(aspect: aspect) {
                let mid = CGPoint(x: (view(start).x + view(end).x) / 2, y: (view(start).y + view(end).y) / 2 - 18)
                drawPill(String(format: "%.1f°", degrees), at: mid, fill: AppColors.Studio.ground.opacity(0.85), text: color, size: 12, in: &context)
            }

        case let .arrow(start, end):
            let tail = view(start)
            let tip = view(end)
            var path = Path()
            path.move(to: tail)
            path.addLine(to: tip)
            let angle = atan2(tip.y - tail.y, tip.x - tail.x)
            let headLength = max(12, width * 4)
            let headWidth = headLength * 0.6
            var head = Path()
            head.move(to: tip)
            head.addLine(to: CGPoint(
                x: tip.x - headLength * cos(angle) + headWidth * sin(angle),
                y: tip.y - headLength * sin(angle) - headWidth * cos(angle)
            ))
            head.addLine(to: CGPoint(
                x: tip.x - headLength * cos(angle) - headWidth * sin(angle),
                y: tip.y - headLength * sin(angle) + headWidth * cos(angle)
            ))
            head.closeSubpath()
            stroke(path, color: color, width: width, isSelected: isSelected, in: &context)
            context.fill(head, with: .color(color))

        case let .angle(vertex, first, second):
            let v = view(vertex)
            let a = view(first)
            let b = view(second)
            var arms = Path()
            arms.move(to: a)
            arms.addLine(to: v)
            if isDraft {
                // While dragging the first arm there is no second arm yet
                stroke(arms, color: color, width: width, isSelected: false, in: &context)
                break
            }
            arms.addLine(to: b)
            stroke(arms, color: color, width: width, isSelected: isSelected, in: &context)

            // Arc over the interior angle
            let startAngle = atan2(a.y - v.y, a.x - v.x)
            var sweep = atan2(b.y - v.y, b.x - v.x) - startAngle
            if sweep > .pi { sweep -= 2 * .pi }
            if sweep < -.pi { sweep += 2 * .pi }
            let radius = min(30, hypot(a.x - v.x, a.y - v.y) * 0.45, hypot(b.x - v.x, b.y - v.y) * 0.45)
            var arc = Path()
            for step in 0 ... 24 {
                let t = startAngle + sweep * CGFloat(step) / 24
                let point = CGPoint(x: v.x + radius * cos(t), y: v.y + radius * sin(t))
                if step == 0 { arc.move(to: point) } else { arc.addLine(to: point) }
            }
            context.stroke(arc, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineCap: .round))

            if let degrees = annotation.shape.angleDegrees(aspect: aspect) {
                let bisector = startAngle + sweep / 2
                let labelCenter: CGPoint
                if abs(sweep) < 50 * .pi / 180 {
                    // A narrow angle has no room between its arms: read it behind the corner
                    labelCenter = CGPoint(x: v.x - 34 * cos(bisector), y: v.y - 34 * sin(bisector))
                } else {
                    // Far enough along the bisector to clear both arms
                    let distance = min(80, max(radius + 30, 22 / sin(abs(sweep) / 2)))
                    labelCenter = CGPoint(x: v.x + distance * cos(bisector), y: v.y + distance * sin(bisector))
                }
                drawPill(String(format: "%.1f°", degrees), at: labelCenter, fill: color, text: AppColors.Studio.ground, size: 15, in: &context)
            }

        case let .box(corner, opposite):
            let rect = CGRect(
                x: min(view(corner).x, view(opposite).x),
                y: min(view(corner).y, view(opposite).y),
                width: abs(view(opposite).x - view(corner).x),
                height: abs(view(opposite).y - view(corner).y)
            )
            stroke(RoundedRectangle(cornerRadius: 3).path(in: rect), color: color, width: width, isSelected: isSelected, in: &context)

        case let .circle(center, edge):
            let c = view(center)
            let radius = distance(c, view(edge))
            let rect = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
            stroke(Circle().path(in: rect), color: color, width: width, isSelected: isSelected, in: &context)

        case let .freehand(points):
            guard points.count > 1 else { break }
            var path = Path()
            path.move(to: view(points[0]))
            for point in points.dropFirst() {
                path.addLine(to: view(point))
            }
            stroke(path, color: color, width: width, isSelected: isSelected, in: &context)

        case let .plane(start, end):
            let a = view(start)
            let b = view(end)
            if let (from, to) = AnnotationShape.extendedSegment(through: a, b, in: videoRect) {
                var path = Path()
                path.move(to: from)
                path.addLine(to: to)
                stroke(path, color: color, width: width, isSelected: isSelected, dash: [10, 6], in: &context)
            }
            // The two points the plane was drawn through (ball and hands)
            for point in [a, b] {
                let dot = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
                context.fill(Circle().path(in: dot), with: .color(color))
            }
            if let degrees = annotation.shape.inclinationDegrees(aspect: aspect) {
                let side: CGFloat = b.x >= a.x ? 1 : -1
                drawPill(
                    String(format: "Plane %.0f°", degrees),
                    at: CGPoint(x: b.x + side * 48, y: b.y - 16),
                    fill: AppColors.Studio.ground.opacity(0.85),
                    text: color,
                    size: 12,
                    in: &context
                )
            }

        case let .horizontal(y):
            let lineY = videoRect.minY + y * videoRect.height
            var path = Path()
            path.move(to: CGPoint(x: videoRect.minX, y: lineY))
            path.addLine(to: CGPoint(x: videoRect.maxX, y: lineY))
            stroke(path, color: color, width: width, isSelected: isSelected, dash: [8, 5], in: &context)

        case let .vertical(x):
            let lineX = videoRect.minX + x * videoRect.width
            var path = Path()
            path.move(to: CGPoint(x: lineX, y: videoRect.minY))
            path.addLine(to: CGPoint(x: lineX, y: videoRect.maxY))
            stroke(path, color: color, width: width, isSelected: isSelected, dash: [8, 5], in: &context)
        }

        if isSelected {
            for handle in annotation.shape.handles.map(view) {
                let rect = CGRect(x: handle.x - 7, y: handle.y - 7, width: 14, height: 14)
                context.fill(Circle().path(in: rect), with: .color(.white))
                context.stroke(Circle().path(in: rect), with: .color(color), lineWidth: 2.5)
            }
        }
    }

    /// Stroke with a dark under-stroke so drawings read on bright grass and sky, and a glow when selected
    private func stroke(
        _ path: Path,
        color: Color,
        width: CGFloat,
        isSelected: Bool,
        dash: [CGFloat] = [],
        in context: inout GraphicsContext
    ) {
        if isSelected {
            context.stroke(path, with: .color(color.opacity(0.35)), style: StrokeStyle(lineWidth: width + 8, lineCap: .round, lineJoin: .round))
        }
        context.stroke(path, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: width + 2, lineCap: .round, lineJoin: .round, dash: dash))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
    }

    private func drawPill(
        _ string: String,
        at center: CGPoint,
        fill: Color,
        text: Color,
        outline: Color? = nil,
        size: CGFloat,
        weight: Font.Weight = .heavy,
        design: Font.Design = .monospaced,
        in context: inout GraphicsContext
    ) {
        let resolved = context.resolve(
            Text(string).font(.system(size: size, weight: weight, design: design)).foregroundStyle(text)
        )
        let textSize = resolved.measure(in: CGSize(width: 400, height: 100))
        let rect = CGRect(
            x: center.x - textSize.width / 2 - 8,
            y: center.y - textSize.height / 2 - 3,
            width: textSize.width + 16,
            height: textSize.height + 6
        )
        let pill = RoundedRectangle(cornerRadius: 7, style: .continuous).path(in: rect)
        context.fill(pill, with: .color(fill))
        if let outline {
            context.stroke(pill, with: .color(outline), lineWidth: 1)
        }
        context.draw(resolved, at: center)
    }
}
