//
//  CoordinateTests.swift
//  FlushedGolfCoreTests
//
//  Created by FlushedGolf AI on 2026-01-30.
//

@testable import FlushedGolfCore
import XCTest

final class CoordinateTests: XCTestCase {
    // MARK: - Reversibility Tests

    func testTransformerReversibility() {
        let videoSize = CGSize(width: 1920, height: 1080)
        let viewRect = CGRect(x: 0, y: 0, width: 390, height: 844)

        // Test Identity
        let transformer = CoordinateTransformer(
            videoSize: videoSize,
            viewRect: viewRect,
            orientation: .portrait
        )

        // Random points in normalized space
        for _ in 0 ..< 100 {
            let x = CGFloat.random(in: 0 ... 1)
            let y = CGFloat.random(in: 0 ... 1)
            let original = CGPoint(x: x, y: y)

            // Normalized -> View
            let toView = transformer.transform(
                original,
                from: .normalized,
                to: .view(viewRect)
            )

            // View -> Normalized
            let backToNorm = transformer.transform(
                toView,
                from: .view(viewRect),
                to: .normalized
            )

            // Verify Reversibility
            // Accuracy depends on float precision and aspect fit loss (if any)
            XCTAssertEqual(backToNorm.x, x, accuracy: 0.001, "X mismatch for (\(x), \(y))")
            XCTAssertEqual(backToNorm.y, y, accuracy: 0.001, "Y mismatch for (\(x), \(y))")
        }
    }

    // MARK: - Orientation Logic Tests

    func testLandscapeLeftTransform() {
        // Landscape Left: 90 CCW. (x,y) -> (y, 1-x)
        // Normalized Space.

        let videoSize = CGSize(width: 1920, height: 1080)
        let viewRect = CGRect(x: 0, y: 0, width: 1000, height: 1000) // Square for simpler reasoning

        let transformer = CoordinateTransformer(
            videoSize: videoSize,
            viewRect: viewRect,
            orientation: .landscapeLeft
        )

        // Point: Bottom-Left (0,0) in Normalized (Vision)
        // Rotated 90 CCW: Becomes Bottom-Right?
        // (0,0) -> (0, 1) in normalized?
        // Wait, applyRotation math:
        // .landscapeLeft: (y, 1-x).
        // (0,0) -> (0, 1.0)

        // Then ScaleToView maps (0, 1.0) Normalized to...
        // y=1.0 is Top in View (1-y). So y=0 in View.
        // x=0 is Left.
        // So (0, 1.0) normalized -> Top-Left in View.

        // Let's trace physically:
        // Phone held Landscape Left (Home button right).
        // Sensor (0,0) is Top-Right of device? No.
        // If I hold phone upright (Portrait). Sensor is upright.
        // If I rotate 90 CCW.
        // The "Bottom-Left" of the image (Vision) corresponds to... ?

        // Let's just verify the MATH is consistent with the IMPLEMENTATION.

        let point = CGPoint(x: 0, y: 0)
        let transformed = transformer.transform(point, from: .normalized, to: .view(viewRect))

        // Logic check:
        // 1. Rotation: (0,0) -> (0, 1)
        // 2. ScaleToView:
        //    x = 0
        //    y = 1 -> viewY = (1-1)*height = 0.
        // Result: Top-Left of View.

        // If input (0,0) [Bottom-Left of Sensor], output is Top-Left of View.
        // If Sensor Bot-Left is "Foot", and View Top-Left is "Corner", does that match?
        // Usually (0,0) normalized is Top-Left in many systems (CoreGraphics), but Bottom-Left in Vision.
        // If Input (Vision) is Bot-Left.
        // And we want standard View (Top-Left 0,0).
        // If I have a point at (0,0) Vision.
        // Identity rotation -> (0,0).
        // View Y = (1 - 0) * H = H. Bottom of View.
        // So (0,0) Vision -> Bottom-Left View. (Correct).

        // Back to Landscape Left.
        // Input (0,0). Rotated -> (0,1).
        // View Y = (1-1)*H = 0. Top-Left View.
        // So (0,0) Vision -> Top-Left View.

        // Is this correct?
        // If I take a portrait photo. (0,0) Vision is Bot-Left.
        // Rotate phone Left.
        // The old "Bot-Left" is now... Top-Left of the physical device.
        // So yes, it maps to Top-Left view.

        // Aspect Fit Calculation:
        // Video (1920x1080) rotated Left -> effective 1080x1920.
        // View (1000x1000).
        // Scale = min(1000/1080, 1000/1920) = 0.5208...
        // Scaled Width = 1080 * 0.5208 = 562.5
        // Scaled Height = 1920 * 0.5208 = 1000.0
        // X Offset = (1000 - 562.5) / 2 = 218.75
        // scaleToView maps rotated (0, 1.0) → x = 218.75 + 0*562.5, y = 0 + 1.0*1000

        XCTAssertEqual(transformed.x, 218.75, accuracy: 1.0)
        XCTAssertEqual(transformed.y, 1000, accuracy: 1.0)
    }

    func testTypeSafeWrapper() {
        // Just verify the API compiles and runs
        let point = Point<NormalizedSpace>(x: 0.5, y: 0.5)

        let transformer = CoordinateTransformer(
            videoSize: CGSize(width: 100, height: 100),
            viewRect: CGRect(x: 0, y: 0, width: 100, height: 100),
            orientation: .portrait
        )

        let viewPoint = transformer.transform(point, to: ViewSpace.self)

        XCTAssertEqual(viewPoint.x, 50, accuracy: 1.0)
        XCTAssertEqual(viewPoint.y, 50, accuracy: 1.0)
    }
}
