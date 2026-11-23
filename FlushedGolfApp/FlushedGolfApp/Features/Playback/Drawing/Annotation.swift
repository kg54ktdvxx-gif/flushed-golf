// MARK: - Annotation.swift

// FlushedGolf - Drawings on a swing
//
// Every position is normalized to the displayed video frame, (0, 0) top-left to (1, 1) bottom-right:
// the same space as the pose keypoints. A drawing therefore stays on the golfer whatever the layout
// (bigger-video mode, rotation, pinch zoom) and can be saved with the swing. The previous drawings
// were stored in screen points, so they drifted off the golfer when the layout changed and could not
// be saved.
//
// Angles and lengths are measured in video space, not normalized space: normalized x and y have
// different scales unless the video is square, so callers pass the video's aspect ratio.

import CoreGraphics
import Foundation
import SwiftUI

// MARK: - DrawingTool

enum DrawingTool: String, CaseIterable, Identifiable, Codable, Sendable {
    case select
    case line
    case angle
    case rectangle
    case circle
    case arrow
    case freehand
    case plane
    case hLine
    case vLine

    var id: String { rawValue }
}

// MARK: - AnnotationShape

enum AnnotationShape: Codable, Equatable, Sendable {
    case line(start: CGPoint, end: CGPoint)
    case arrow(start: CGPoint, end: CGPoint)
    /// Measures the angle at `vertex` between the arms to `first` and `second`
    case angle(vertex: CGPoint, first: CGPoint, second: CGPoint)
    /// Axis-aligned box between two opposite corners
    case box(corner: CGPoint, opposite: CGPoint)
    /// Circle through `edge`, so it stays round on a non-square video
    case circle(center: CGPoint, edge: CGPoint)
    case freehand(points: [CGPoint])
    /// Swing plane line through two points (ball and hands), drawn across the whole video
    case plane(start: CGPoint, end: CGPoint)
    /// Full-width reference line
    case horizontal(y: CGFloat)
    /// Full-height reference line
    case vertical(x: CGFloat)

    // MARK: Handles

    /// Points the user can drag to reshape it, in normalized space
    var handles: [CGPoint] {
        switch self {
        case let .line(start, end), let .arrow(start, end), let .plane(start, end):
            [start, end]
        case let .angle(vertex, first, second):
            [vertex, first, second]
        case let .box(a, b):
            [a, CGPoint(x: b.x, y: a.y), b, CGPoint(x: a.x, y: b.y)]
        case let .circle(center, edge):
            [center, edge]
        case .freehand:
            []
        case let .horizontal(y):
            [CGPoint(x: 0.5, y: y)]
        case let .vertical(x):
            [CGPoint(x: x, y: 0.5)]
        }
    }

    /// The shape with handle `index` moved to `point`. A circle's centre handle moves the whole circle.
    func movingHandle(_ index: Int, to point: CGPoint) -> AnnotationShape {
        switch self {
        case let .line(start, end):
            index == 0 ? .line(start: point, end: end) : .line(start: start, end: point)
        case let .arrow(start, end):
            index == 0 ? .arrow(start: point, end: end) : .arrow(start: start, end: point)
        case let .plane(start, end):
            index == 0 ? .plane(start: point, end: end) : .plane(start: start, end: point)
        case let .angle(vertex, first, second):
            switch index {
            case 0: .angle(vertex: point, first: first, second: second)
            case 1: .angle(vertex: vertex, first: point, second: second)
            default: .angle(vertex: vertex, first: first, second: point)
            }
        case let .box(a, b):
            switch index {
            case 0: .box(corner: point, opposite: b)
            case 1: .box(corner: CGPoint(x: a.x, y: point.y), opposite: CGPoint(x: point.x, y: b.y))
            case 2: .box(corner: a, opposite: point)
            default: .box(corner: CGPoint(x: point.x, y: a.y), opposite: CGPoint(x: b.x, y: point.y))
            }
        case let .circle(center, edge):
            if index == 0 {
                .circle(center: point, edge: CGPoint(x: edge.x + point.x - center.x, y: edge.y + point.y - center.y))
            } else {
                .circle(center: center, edge: point)
            }
        case .freehand:
            self
        case .horizontal:
            .horizontal(y: point.y)
        case .vertical:
            .vertical(x: point.x)
        }
    }

    /// The shape moved by `offset` (normalized)
    func translated(by offset: CGVector) -> AnnotationShape {
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + offset.dx, y: p.y + offset.dy) }
        switch self {
        case let .line(start, end): return .line(start: move(start), end: move(end))
        case let .arrow(start, end): return .arrow(start: move(start), end: move(end))
        case let .angle(vertex, first, second): return .angle(vertex: move(vertex), first: move(first), second: move(second))
        case let .box(a, b): return .box(corner: move(a), opposite: move(b))
        case let .circle(center, edge): return .circle(center: move(center), edge: move(edge))
        case let .freehand(points): return .freehand(points: points.map(move))
        case let .plane(start, end): return .plane(start: move(start), end: move(end))
        case let .horizontal(y): return .horizontal(y: y + offset.dy)
        case let .vertical(x): return .vertical(x: x + offset.dx)
        }
    }

    // MARK: Measurements

    /// Interior angle at the vertex in degrees (0–180), measured in video space.
    /// `aspect` is the video's width / height.
    func angleDegrees(aspect: CGFloat) -> CGFloat? {
        guard case let .angle(vertex, first, second) = self else { return nil }
        let v1 = CGVector(dx: (first.x - vertex.x) * aspect, dy: first.y - vertex.y)
        let v2 = CGVector(dx: (second.x - vertex.x) * aspect, dy: second.y - vertex.y)
        let m1 = hypot(v1.dx, v1.dy)
        let m2 = hypot(v2.dx, v2.dy)
        guard m1 > 0, m2 > 0 else { return 0 }
        let cosine = max(-1, min(1, (v1.dx * v2.dx + v1.dy * v2.dy) / (m1 * m2)))
        return acos(cosine) * 180 / .pi
    }

    /// Acute angle between a line, arrow or plane line and the horizontal, in degrees (0–90), in video space
    func inclinationDegrees(aspect: CGFloat) -> CGFloat? {
        let start: CGPoint
        let end: CGPoint
        switch self {
        case let .line(s, e), let .arrow(s, e), let .plane(s, e):
            start = s
            end = e
        default:
            return nil
        }
        let dx = abs(end.x - start.x) * aspect
        let dy = abs(end.y - start.y)
        guard dx > 0 || dy > 0 else { return 0 }
        return atan2(dy, dx) * 180 / .pi
    }
}

// MARK: - Mapping to the screen

extension CGPoint {
    /// Normalized video position → point in a view where the video is drawn in `rect`
    func denormalized(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
    }

    /// Point in a view where the video is drawn in `rect` → normalized video position
    func normalized(in rect: CGRect) -> CGPoint {
        guard rect.width > 0, rect.height > 0 else { return .zero }
        return CGPoint(x: (x - rect.minX) / rect.width, y: (y - rect.minY) / rect.height)
    }
}

extension AnnotationShape {
    /// Shortest distance in view points from `point` (view space) to the drawn stroke.
    /// Boxes and circles count their outline, not their inside, so shapes inside them stay reachable.
    func distance(to point: CGPoint, videoRect rect: CGRect) -> CGFloat {
        func view(_ p: CGPoint) -> CGPoint { p.denormalized(in: rect) }
        switch self {
        case let .line(start, end), let .arrow(start, end):
            return Self.segmentDistance(point, view(start), view(end))
        case let .angle(vertex, first, second):
            return min(
                Self.segmentDistance(point, view(vertex), view(first)),
                Self.segmentDistance(point, view(vertex), view(second))
            )
        case .box:
            let corners = handles.map(view)
            return (0 ..< 4).map { Self.segmentDistance(point, corners[$0], corners[($0 + 1) % 4]) }.min() ?? .infinity
        case let .circle(center, edge):
            let c = view(center)
            let radius = hypot(view(edge).x - c.x, view(edge).y - c.y)
            return abs(hypot(point.x - c.x, point.y - c.y) - radius)
        case let .freehand(points):
            let viewPoints = points.map(view)
            guard viewPoints.count > 1 else {
                return viewPoints.first.map { hypot(point.x - $0.x, point.y - $0.y) } ?? .infinity
            }
            return zip(viewPoints, viewPoints.dropFirst()).map { Self.segmentDistance(point, $0, $1) }.min() ?? .infinity
        case let .plane(start, end):
            guard let (a, b) = Self.extendedSegment(through: view(start), view(end), in: rect) else {
                return hypot(point.x - view(start).x, point.y - view(start).y)
            }
            return Self.segmentDistance(point, a, b)
        case let .horizontal(y):
            return abs(point.y - (rect.minY + y * rect.height))
        case let .vertical(x):
            return abs(point.x - (rect.minX + x * rect.width))
        }
    }

    /// Where the infinite line through `a` and `b` enters and leaves `rect` (all in view space),
    /// or nil when the points coincide or the line misses the rect.
    static func extendedSegment(through a: CGPoint, _ b: CGPoint, in rect: CGRect) -> (CGPoint, CGPoint)? {
        let d = CGVector(dx: b.x - a.x, dy: b.y - a.y)
        guard d.dx != 0 || d.dy != 0 else { return nil }
        var low = -CGFloat.infinity
        var high = CGFloat.infinity
        for (origin, delta, minimum, maximum) in [(a.x, d.dx, rect.minX, rect.maxX), (a.y, d.dy, rect.minY, rect.maxY)] {
            if delta == 0 {
                guard origin >= minimum, origin <= maximum else { return nil }
                continue
            }
            let t1 = (minimum - origin) / delta
            let t2 = (maximum - origin) / delta
            low = max(low, min(t1, t2))
            high = min(high, max(t1, t2))
        }
        guard low <= high else { return nil }
        return (
            CGPoint(x: a.x + low * d.dx, y: a.y + low * d.dy),
            CGPoint(x: a.x + high * d.dx, y: a.y + high * d.dy)
        )
    }

    /// Longest extent in view points, used to drop accidental taps that would leave a dot-sized shape
    func extent(videoRect rect: CGRect) -> CGFloat {
        switch self {
        case .horizontal, .vertical:
            return .infinity
        case let .freehand(points):
            let viewPoints = points.map { $0.denormalized(in: rect) }
            return zip(viewPoints, viewPoints.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        default:
            let viewPoints = handles.map { $0.denormalized(in: rect) }
            var longest: CGFloat = 0
            for a in viewPoints {
                for b in viewPoints {
                    longest = max(longest, hypot(b.x - a.x, b.y - a.y))
                }
            }
            return longest
        }
    }

    static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let ab = CGVector(dx: b.x - a.x, dy: b.y - a.y)
        let lengthSquared = ab.dx * ab.dx + ab.dy * ab.dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * ab.dx + (p.y - a.y) * ab.dy) / lengthSquared))
        return hypot(p.x - (a.x + t * ab.dx), p.y - (a.y + t * ab.dy))
    }
}

// MARK: - AnnotationColor

/// Drawing colour as an RGB value, so it can be saved (SwiftUI `Color` is not Codable)
struct AnnotationColor: Codable, Equatable, Hashable, Sendable {
    let rgb: UInt

    var color: Color { Color(hex: rgb) }

    static let yellow = AnnotationColor(rgb: 0xFFD60A)
    static let red = AnnotationColor(rgb: 0xFF6B6B)
    static let cyan = AnnotationColor(rgb: 0x64D2FF)
    static let green = AnnotationColor(rgb: 0x5BC48A)
    static let white = AnnotationColor(rgb: 0xF2F4F5)

    /// Five colours that read on grass, sky and the graphite chrome, and stay distinct from each other
    static let palette: [(name: String, color: AnnotationColor)] = [
        ("Yellow", .yellow), ("Red", .red), ("Cyan", .cyan), ("Green", .green), ("White", .white)
    ]
}

// MARK: - Annotation

struct Annotation: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var shape: AnnotationShape
    var color: AnnotationColor
    var lineWidth: CGFloat
    /// nil: shown for the whole clip. Otherwise shown only on this frame.
    var frameIndex: Int?

    func isVisible(atFrame frame: Int) -> Bool {
        frameIndex == nil || frameIndex == frame
    }
}

// MARK: - SwingAnnotations

/// What is saved on `RecordedSwing.annotationsData`
struct SwingAnnotations: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = SwingAnnotations.currentVersion
    var annotations: [Annotation]

    static func decode(_ data: Data?) -> [Annotation] {
        guard let data, let decoded = try? JSONDecoder().decode(SwingAnnotations.self, from: data) else { return [] }
        return decoded.annotations
    }

    static func encode(_ annotations: [Annotation]) -> Data? {
        guard !annotations.isEmpty else { return nil }
        return try? JSONEncoder().encode(SwingAnnotations(annotations: annotations))
    }
}
