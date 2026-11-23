import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import XCTest

// MARK: - CoordinateTransformerTests

/// Comprehensive tests for the Type-Safe CoordinateTransformer.
final class CoordinateTransformerTests: XCTestCase {
    // MARK: - Property-Based Tests

    func testTransformerReversibility() {
        let orientations: [VideoOrientation] = [.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown]
        let viewRect = CGRect(x: 0, y: 0, width: 390, height: 844)

        for orientation in orientations {
            let transformer = CoordinateTransformer(
                videoSize: CGSize(width: 1920, height: 1080),
                viewRect: viewRect,
                orientation: orientation
            )

            // Test 100 random points
            for _ in 0 ..< 100 {
                let original = Point<NormalizedSpace>(
                    x: .random(in: 0 ... 1),
                    y: .random(in: 0 ... 1)
                )

                // normalized → view → normalized
                let toView = transformer.transform(original, to: ViewSpace.self)
                let backToNormalized = transformer.transform(toView, to: NormalizedSpace.self)

                // Should be approximately equal (floating point tolerance)
                XCTAssertLessThan(
                    abs(backToNormalized.x - original.x),
                    0.01,
                    "X coordinate not reversible for \(orientation): \(original.x) → \(backToNormalized.x)"
                )
                XCTAssertLessThan(
                    abs(backToNormalized.y - original.y),
                    0.01,
                    "Y coordinate not reversible for \(orientation): \(original.y) → \(backToNormalized.y)"
                )
            }
        }
    }

    func testLinePreservation() {
        let transformer = CoordinateTransformer(
            videoSize: CGSize(width: 1920, height: 1080),
            viewRect: CGRect(x: 0, y: 0, width: 390, height: 844),
            orientation: .portrait
        )

        // Create straight line in normalized space (diagonal)
        let line = [
            Point<NormalizedSpace>(x: 0.2, y: 0.2),
            Point<NormalizedSpace>(x: 0.5, y: 0.5),
            Point<NormalizedSpace>(x: 0.8, y: 0.8)
        ]

        // Transform to view space
        let transformedLine = line.map { transformer.transform($0, to: ViewSpace.self) }
        let cgPoints = transformedLine.map(\.cgPoint)

        // Verify collinearity (all points on same line)
        XCTAssertTrue(areCollinear(cgPoints), "Transformed points should remain collinear")
    }

    func testAllOrientations() {
        let viewRect = CGRect(x: 0, y: 0, width: 390, height: 844)

        for orientation in [VideoOrientation.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown] {
            let transformer = CoordinateTransformer(
                videoSize: CGSize(width: 1920, height: 1080),
                viewRect: viewRect,
                orientation: orientation
            )

            // Test corners of normalized space
            let corners = [
                Point<NormalizedSpace>(x: 0, y: 0), // Bottom-left in normalized
                Point<NormalizedSpace>(x: 1, y: 0), // Bottom-right
                Point<NormalizedSpace>(x: 1, y: 1), // Top-right
                Point<NormalizedSpace>(x: 0, y: 1) // Top-left
            ]

            for corner in corners {
                let transformed = transformer.transform(corner, to: ViewSpace.self)

                // Verify point is within view bounds (with some margin for rounding)
                XCTAssertGreaterThanOrEqual(transformed.x, -1, "X coordinate should be >= -1 for \(orientation)")
                XCTAssertGreaterThanOrEqual(transformed.y, -1, "Y coordinate should be >= -1 for \(orientation)")
                XCTAssertLessThanOrEqual(
                    transformed.x,
                    viewRect.width + 1,
                    "X coordinate should be <= view width for \(orientation)"
                )
                XCTAssertLessThanOrEqual(
                    transformed.y,
                    viewRect.height + 1,
                    "Y coordinate should be <= view height for \(orientation)"
                )
            }
        }
    }

    func testCenterPointTransformation() {
        let viewRect = CGRect(x: 0, y: 0, width: 390, height: 844)

        for orientation in [VideoOrientation.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown] {
            let transformer = CoordinateTransformer(
                videoSize: CGSize(width: 1920, height: 1080),
                viewRect: viewRect,
                orientation: orientation
            )

            // Center of normalized space
            let center = Point<NormalizedSpace>(x: 0.5, y: 0.5)

            let transformed = transformer.transform(center, to: ViewSpace.self)

            // Center should be approximately at view center (accounting for aspect ratio)
            let expectedCenterX = viewRect.width / 2
            let expectedCenterY = viewRect.height / 2

            // Allow some margin for aspect ratio differences
            let margin: CGFloat = 150
            XCTAssertLessThan(
                abs(transformed.x - expectedCenterX),
                margin,
                "Center X not near view center for \(orientation): \(transformed.x) vs \(expectedCenterX)"
            )
            XCTAssertLessThan(
                abs(transformed.y - expectedCenterY),
                margin,
                "Center Y not near view center for \(orientation): \(transformed.y) vs \(expectedCenterY)"
            )
        }
    }
}

// MARK: - Helper Functions

private func areCollinear(_ points: [CGPoint]) -> Bool {
    guard points.count >= 3 else { return true }

    let first = points[0]
    let second = points[1]

    // Calculate slope between first two points
    let dx = second.x - first.x
    let dy = second.y - first.y

    // Check if all other points have same slope
    for i in 2 ..< points.count {
        let point = points[i]
        let crossProduct = (point.x - first.x) * dy - (point.y - first.y) * dx

        // Allow small tolerance for floating point errors
        if abs(crossProduct) > 0.1 {
            return false
        }
    }

    return true
}
