@testable import FlushedGolf
import XCTest

/// Geometry, measurement and persistence of swing drawings (Annotation.swift)
final class AnnotationTests: XCTestCase {
    private let portraitAspect: CGFloat = 9.0 / 16.0

    // MARK: - Mapping

    func testNormalizedRoundTrip() {
        let rect = CGRect(x: 40, y: 100, width: 300, height: 533)
        let point = CGPoint(x: 0.25, y: 0.8)
        let back = point.denormalized(in: rect).normalized(in: rect)
        XCTAssertEqual(back.x, point.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, point.y, accuracy: 1e-9)
    }

    func testDenormalized_usesVideoRectOrigin() {
        let rect = CGRect(x: 40, y: 100, width: 300, height: 500)
        XCTAssertEqual(CGPoint(x: 0, y: 0).denormalized(in: rect), CGPoint(x: 40, y: 100))
        XCTAssertEqual(CGPoint(x: 1, y: 1).denormalized(in: rect), CGPoint(x: 340, y: 600))
    }

    func testNormalized_emptyRectReturnsZero() {
        XCTAssertEqual(CGPoint(x: 5, y: 5).normalized(in: .zero), .zero)
    }

    // MARK: - Handles

    func testBoxHandles_areFourCorners() {
        let box = AnnotationShape.box(corner: CGPoint(x: 0.1, y: 0.2), opposite: CGPoint(x: 0.5, y: 0.6))
        XCTAssertEqual(box.handles, [
            CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.5, y: 0.2), CGPoint(x: 0.5, y: 0.6), CGPoint(x: 0.1, y: 0.6)
        ])
    }

    func testBoxMovingCornerHandle_keepsOppositeCorner() {
        let box = AnnotationShape.box(corner: CGPoint(x: 0.1, y: 0.2), opposite: CGPoint(x: 0.5, y: 0.6))
        let moved = box.movingHandle(1, to: CGPoint(x: 0.7, y: 0.1))
        XCTAssertEqual(moved.handles[1], CGPoint(x: 0.7, y: 0.1))
        XCTAssertEqual(moved.handles[3], CGPoint(x: 0.1, y: 0.6), "Opposite corner must not move")
    }

    func testLineMovingHandle() {
        let line = AnnotationShape.line(start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.9, y: 0.9))
        XCTAssertEqual(
            line.movingHandle(1, to: CGPoint(x: 0.5, y: 0.2)),
            .line(start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.5, y: 0.2))
        )
    }

    func testAngleMovingEachHandle() {
        let angle = AnnotationShape.angle(vertex: .zero, first: CGPoint(x: 1, y: 0), second: CGPoint(x: 0, y: 1))
        let p = CGPoint(x: 0.3, y: 0.3)
        XCTAssertEqual(angle.movingHandle(0, to: p), .angle(vertex: p, first: CGPoint(x: 1, y: 0), second: CGPoint(x: 0, y: 1)))
        XCTAssertEqual(angle.movingHandle(1, to: p), .angle(vertex: .zero, first: p, second: CGPoint(x: 0, y: 1)))
        XCTAssertEqual(angle.movingHandle(2, to: p), .angle(vertex: .zero, first: CGPoint(x: 1, y: 0), second: p))
    }

    func testCircleCentreHandle_movesWholeCircle() {
        let circle = AnnotationShape.circle(center: CGPoint(x: 0.5, y: 0.5), edge: CGPoint(x: 0.6, y: 0.5))
        guard case let .circle(center, edge) = circle.movingHandle(0, to: CGPoint(x: 0.2, y: 0.3)) else {
            return XCTFail("Still a circle")
        }
        XCTAssertEqual(center, CGPoint(x: 0.2, y: 0.3))
        XCTAssertEqual(edge.x, 0.3, accuracy: 1e-9, "Edge moves with the centre, keeping the radius")
        XCTAssertEqual(edge.y, 0.3, accuracy: 1e-9)
    }

    func testCircleEdgeHandle_resizes() {
        let circle = AnnotationShape.circle(center: CGPoint(x: 0.5, y: 0.5), edge: CGPoint(x: 0.6, y: 0.5))
        XCTAssertEqual(
            circle.movingHandle(1, to: CGPoint(x: 0.8, y: 0.5)),
            .circle(center: CGPoint(x: 0.5, y: 0.5), edge: CGPoint(x: 0.8, y: 0.5))
        )
    }

    func testReferenceLineHandles() {
        XCTAssertEqual(AnnotationShape.horizontal(y: 0.4).movingHandle(0, to: CGPoint(x: 0.9, y: 0.7)), .horizontal(y: 0.7))
        XCTAssertEqual(AnnotationShape.vertical(x: 0.4).movingHandle(0, to: CGPoint(x: 0.9, y: 0.7)), .vertical(x: 0.9))
    }

    func testFreehandHasNoHandles() {
        XCTAssertTrue(AnnotationShape.freehand(points: [.zero, CGPoint(x: 1, y: 1)]).handles.isEmpty)
    }

    func testTranslated_movesEveryPoint() {
        let offset = CGVector(dx: 0.1, dy: -0.2)
        XCTAssertEqual(
            AnnotationShape.angle(vertex: CGPoint(x: 0.5, y: 0.5), first: CGPoint(x: 0.6, y: 0.5), second: CGPoint(x: 0.5, y: 0.4))
                .translated(by: offset),
            .angle(vertex: CGPoint(x: 0.6, y: 0.3), first: CGPoint(x: 0.7, y: 0.3), second: CGPoint(x: 0.6, y: 0.2))
        )
        XCTAssertEqual(AnnotationShape.horizontal(y: 0.5).translated(by: offset), .horizontal(y: 0.3))
        XCTAssertEqual(AnnotationShape.vertical(x: 0.5).translated(by: offset), .vertical(x: 0.6))
    }

    // MARK: - Measurements

    func testAngleDegrees_rightAngleSquareVideo() throws {
        let angle = AnnotationShape.angle(vertex: .zero, first: CGPoint(x: 1, y: 0), second: CGPoint(x: 0, y: 1))
        XCTAssertEqual(try XCTUnwrap(angle.angleDegrees(aspect: 1)), 90, accuracy: 1e-6)
    }

    func testAngleDegrees_measuredInVideoSpaceNotNormalizedSpace() throws {
        // 0.2 of the width of a 9:16 video is as long as 0.1125 of its height
        let vertex = CGPoint(x: 0.5, y: 0.5)
        let first = CGPoint(x: 0.7, y: 0.5)
        let second = CGPoint(x: 0.5 + 0.2, y: 0.5 - 0.1125)
        let angle = AnnotationShape.angle(vertex: vertex, first: first, second: second)
        XCTAssertEqual(try XCTUnwrap(angle.angleDegrees(aspect: portraitAspect)), 45, accuracy: 1e-6)
        XCTAssertNotEqual(try XCTUnwrap(angle.angleDegrees(aspect: 1)), 45, accuracy: 1, "Ignoring the aspect would misread it")
    }

    func testAngleDegrees_straightLineIs180() throws {
        let angle = AnnotationShape.angle(vertex: CGPoint(x: 0.5, y: 0.5), first: CGPoint(x: 0.2, y: 0.5), second: CGPoint(x: 0.8, y: 0.5))
        XCTAssertEqual(try XCTUnwrap(angle.angleDegrees(aspect: portraitAspect)), 180, accuracy: 1e-6)
    }

    func testAngleDegrees_zeroLengthArmIsZero() {
        let angle = AnnotationShape.angle(vertex: .zero, first: .zero, second: CGPoint(x: 1, y: 0))
        XCTAssertEqual(angle.angleDegrees(aspect: 1), 0)
    }

    func testAngleDegrees_nilForOtherShapes() {
        XCTAssertNil(AnnotationShape.line(start: .zero, end: CGPoint(x: 1, y: 1)).angleDegrees(aspect: 1))
    }

    func testInclination() throws {
        XCTAssertEqual(
            try XCTUnwrap(AnnotationShape.line(start: .zero, end: CGPoint(x: 1, y: 0)).inclinationDegrees(aspect: 1)), 0, accuracy: 1e-6
        )
        XCTAssertEqual(
            try XCTUnwrap(AnnotationShape.arrow(start: .zero, end: CGPoint(x: 0, y: 1)).inclinationDegrees(aspect: 1)), 90, accuracy: 1e-6
        )
        // Equal video-space run and rise on a 9:16 video
        let diagonal = AnnotationShape.line(start: CGPoint(x: 0.5, y: 0.5), end: CGPoint(x: 0.7, y: 0.5 - 0.1125))
        XCTAssertEqual(try XCTUnwrap(diagonal.inclinationDegrees(aspect: portraitAspect)), 45, accuracy: 1e-6)
        XCTAssertNil(AnnotationShape.horizontal(y: 0.5).inclinationDegrees(aspect: 1))
    }

    // MARK: - Plane line

    func testExtendedSegment_runsEdgeToEdge() throws {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        // Ball at bottom middle, hands up and to the left: the plane leaves through the left edge
        let (a, b) = try XCTUnwrap(AnnotationShape.extendedSegment(through: CGPoint(x: 200, y: 400), CGPoint(x: 100, y: 300), in: rect))
        let ends = Set([a, b].map { "\(Int($0.x.rounded())),\(Int($0.y.rounded()))" })
        XCTAssertEqual(ends, ["0,200", "200,400"], "Leaves through the left edge, starts at the ball on the bottom edge")
    }

    func testExtendedSegment_horizontalAndVertical() throws {
        let rect = CGRect(x: 10, y: 20, width: 100, height: 200)
        let (left, right) = try XCTUnwrap(AnnotationShape.extendedSegment(through: CGPoint(x: 50, y: 60), CGPoint(x: 60, y: 60), in: rect))
        XCTAssertEqual(Set([left.x, right.x]), [10, 110])
        XCTAssertEqual(left.y, 60)
        XCTAssertEqual(right.y, 60)
        let (top, bottom) = try XCTUnwrap(AnnotationShape.extendedSegment(through: CGPoint(x: 50, y: 60), CGPoint(x: 50, y: 70), in: rect))
        XCTAssertEqual(Set([top.y, bottom.y]), [20, 220])
        XCTAssertEqual(top.x, 50)
        XCTAssertEqual(bottom.x, 50)
    }

    func testExtendedSegment_nilForCoincidentPointsOrMiss() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertNil(AnnotationShape.extendedSegment(through: CGPoint(x: 5, y: 5), CGPoint(x: 5, y: 5), in: rect))
        XCTAssertNil(AnnotationShape.extendedSegment(through: CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 10), in: rect))
    }

    func testPlane_handlesInclinationAndHitTesting() throws {
        let plane = AnnotationShape.plane(start: CGPoint(x: 0.5, y: 1), end: CGPoint(x: 0.25, y: 0.75))
        XCTAssertEqual(plane.handles.count, 2)
        XCTAssertEqual(try XCTUnwrap(plane.inclinationDegrees(aspect: 1)), 45, accuracy: 1e-6)
        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        // A point on the extension beyond the hands still hits it
        XCTAssertEqual(plane.distance(to: CGPoint(x: 20, y: 220), videoRect: rect), 0, accuracy: 1e-6)
        XCTAssertEqual(
            plane.movingHandle(1, to: CGPoint(x: 0.3, y: 0.7)),
            .plane(start: CGPoint(x: 0.5, y: 1), end: CGPoint(x: 0.3, y: 0.7))
        )
    }

    // MARK: - Hit testing

    private let rect = CGRect(x: 0, y: 0, width: 400, height: 400)

    func testDistance_line() {
        let line = AnnotationShape.line(start: CGPoint(x: 0, y: 0.5), end: CGPoint(x: 1, y: 0.5))
        XCTAssertEqual(line.distance(to: CGPoint(x: 200, y: 210), videoRect: rect), 10, accuracy: 1e-6)
        XCTAssertEqual(line.distance(to: CGPoint(x: 450, y: 200), videoRect: rect), 50, accuracy: 1e-6, "Beyond the end measures to the end")
    }

    func testDistance_boxCountsOutlineNotInside() {
        let box = AnnotationShape.box(corner: CGPoint(x: 0.25, y: 0.25), opposite: CGPoint(x: 0.75, y: 0.75))
        XCTAssertEqual(box.distance(to: CGPoint(x: 200, y: 200), videoRect: rect), 100, accuracy: 1e-6)
        XCTAssertEqual(box.distance(to: CGPoint(x: 100, y: 200), videoRect: rect), 0, accuracy: 1e-6)
    }

    func testDistance_circleRing() {
        let circle = AnnotationShape.circle(center: CGPoint(x: 0.5, y: 0.5), edge: CGPoint(x: 0.75, y: 0.5))
        XCTAssertEqual(circle.distance(to: CGPoint(x: 200, y: 200), videoRect: rect), 100, accuracy: 1e-6)
        XCTAssertEqual(circle.distance(to: CGPoint(x: 200, y: 100), videoRect: rect), 0, accuracy: 1e-6)
    }

    func testDistance_referenceLines() {
        XCTAssertEqual(AnnotationShape.horizontal(y: 0.5).distance(to: CGPoint(x: 10, y: 190), videoRect: rect), 10, accuracy: 1e-6)
        XCTAssertEqual(AnnotationShape.vertical(x: 0.5).distance(to: CGPoint(x: 230, y: 10), videoRect: rect), 30, accuracy: 1e-6)
    }

    func testExtent() {
        XCTAssertEqual(AnnotationShape.line(start: .zero, end: CGPoint(x: 0.03, y: 0.04)).extent(videoRect: rect), 20, accuracy: 1e-6)
        XCTAssertEqual(AnnotationShape.horizontal(y: 0.5).extent(videoRect: rect), .infinity)
        XCTAssertEqual(
            AnnotationShape.freehand(points: [.zero, CGPoint(x: 0.1, y: 0), CGPoint(x: 0.1, y: 0.1)]).extent(videoRect: rect),
            80,
            accuracy: 1e-6
        )
    }

    // MARK: - Default second arm of a new angle

    func testDefaultSecondArm_isVerticalOnTheFirstArmsSide() {
        let up = DrawingCanvasView.defaultSecondArm(vertex: CGPoint(x: 0.5, y: 0.6), first: CGPoint(x: 0.6, y: 0.3), aspect: portraitAspect)
        XCTAssertEqual(up.x, 0.5, accuracy: 1e-9)
        XCTAssertLessThan(up.y, 0.6, "First arm points up, so does the second")

        let down = DrawingCanvasView.defaultSecondArm(vertex: CGPoint(x: 0.5, y: 0.4), first: CGPoint(x: 0.6, y: 0.7), aspect: portraitAspect)
        XCTAssertGreaterThan(down.y, 0.4)
    }

    func testDefaultSecondArm_reads45ForA45DegreeFirstArm() throws {
        let vertex = CGPoint(x: 0.5, y: 0.6)
        let first = CGPoint(x: 0.5 + 0.2, y: 0.6 - 0.1125) // 45° from vertical in video space
        let second = DrawingCanvasView.defaultSecondArm(vertex: vertex, first: first, aspect: portraitAspect)
        let angle = AnnotationShape.angle(vertex: vertex, first: first, second: second)
        XCTAssertEqual(try XCTUnwrap(angle.angleDegrees(aspect: portraitAspect)), 45, accuracy: 1e-6)
    }

    // MARK: - Visibility

    func testWholeClipAnnotation_visibleOnEveryFrame() {
        let annotation = Annotation(shape: .horizontal(y: 0.5), color: .yellow, lineWidth: 3)
        XCTAssertTrue(annotation.isVisible(atFrame: 0))
        XCTAssertTrue(annotation.isVisible(atFrame: 500))
    }

    func testFrameOnlyAnnotation_visibleOnItsFrameOnly() {
        let annotation = Annotation(shape: .horizontal(y: 0.5), color: .yellow, lineWidth: 3, frameIndex: 388)
        XCTAssertTrue(annotation.isVisible(atFrame: 388))
        XCTAssertFalse(annotation.isVisible(atFrame: 387))
        XCTAssertFalse(annotation.isVisible(atFrame: 389))
    }

    // MARK: - Persistence

    func testEncodeDecode_roundTripsEveryShape() {
        let shapes: [AnnotationShape] = [
            .line(start: CGPoint(x: 0.1, y: 0.2), end: CGPoint(x: 0.3, y: 0.4)),
            .arrow(start: CGPoint(x: 0.1, y: 0.2), end: CGPoint(x: 0.3, y: 0.4)),
            .angle(vertex: CGPoint(x: 0.5, y: 0.5), first: CGPoint(x: 0.6, y: 0.4), second: CGPoint(x: 0.5, y: 0.3)),
            .box(corner: CGPoint(x: 0.1, y: 0.1), opposite: CGPoint(x: 0.2, y: 0.3)),
            .circle(center: CGPoint(x: 0.5, y: 0.5), edge: CGPoint(x: 0.6, y: 0.5)),
            .freehand(points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.2, y: 0.25), CGPoint(x: 0.3, y: 0.2)]),
            .plane(start: CGPoint(x: 0.6, y: 0.9), end: CGPoint(x: 0.45, y: 0.6)),
            .horizontal(y: 0.42),
            .vertical(x: 0.58)
        ]
        let annotations = shapes.enumerated().map { index, shape in
            Annotation(shape: shape, color: .cyan, lineWidth: 5, frameIndex: index.isMultiple(of: 2) ? nil : index)
        }
        XCTAssertEqual(SwingAnnotations.decode(SwingAnnotations.encode(annotations)), annotations)
    }

    func testEncode_emptyIsNil() {
        XCTAssertNil(SwingAnnotations.encode([]))
    }

    func testDecode_missingOrCorruptIsEmpty() {
        XCTAssertEqual(SwingAnnotations.decode(nil), [])
        XCTAssertEqual(SwingAnnotations.decode(Data("not json".utf8)), [])
    }

    func testEncodedDocumentCarriesVersion() throws {
        let data = try XCTUnwrap(SwingAnnotations.encode([Annotation(shape: .vertical(x: 0.5), color: .white, lineWidth: 2)]))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, SwingAnnotations.currentVersion)
    }
}
