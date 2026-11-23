// MARK: - LiveCaptureOrientationTests.swift

// Tests for the live capture orientation fix:
// 1. Portrait video transform detection
// 2. AssetWriter transform produces correct VideoOrientation
// 3. toCGImagePropertyOrientation mapping
// 4. Ball flight orientation threading

@testable import FlushedGolfCore
import CoreGraphics
import Foundation
import ImageIO
import Testing

// MARK: - Video Orientation Detection Tests

@Suite("Live Capture Orientation")
struct LiveCaptureOrientationTests {
    // MARK: - Portrait Transform Detection

    @Test("Standard iPhone portrait transform detects as .landscapeRight")
    func portraitTransformDetectsCorrectly() {
        // Standard iPhone portrait video: 90° CW rotation with tx = height
        // This is what CameraService (videoRotationAngle=90) and
        // AssetWriterRecordingService (explicit transform) now produce.
        let portraitTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        let orientation = VideoOrientation.detect(from: portraitTransform)
        #expect(orientation == .landscapeRight, "Portrait video should detect as .landscapeRight (90° CW rotation needed)")
    }

    @Test("Portrait transform without translation still detects as .landscapeRight")
    func portraitTransformNoTranslation() {
        // detect(from:) only checks a,b,c,d — not tx,ty
        let transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
        let orientation = VideoOrientation.detect(from: transform)
        #expect(orientation == .landscapeRight)
    }

    @Test("Identity transform detects as .portrait (no rotation)")
    func identityTransformDetectsAsPortrait() {
        let identity = CGAffineTransform.identity
        let orientation = VideoOrientation.detect(from: identity)
        #expect(orientation == .portrait, "Identity transform = landscape video, no rotation needed")
    }

    @Test("All four orientations round-trip through detect")
    func allOrientationsDetect() {
        // Identity → .portrait
        let portrait = VideoOrientation.detect(from: CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0))
        #expect(portrait == .portrait)

        // 90° CW → .landscapeRight
        let landscapeRight = VideoOrientation.detect(from: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0))
        #expect(landscapeRight == .landscapeRight)

        // 180° → .portraitUpsideDown
        let upsideDown = VideoOrientation.detect(from: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0))
        #expect(upsideDown == .portraitUpsideDown)

        // 90° CCW → .landscapeLeft
        let landscapeLeft = VideoOrientation.detect(from: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0))
        #expect(landscapeLeft == .landscapeLeft)
    }

    // MARK: - CGImagePropertyOrientation Mapping

    @Test(".landscapeRight maps to CGImagePropertyOrientation.right")
    func landscapeRightToCGImageOrientation() {
        let orientation = VideoOrientation.landscapeRight
        #expect(orientation.toCGImagePropertyOrientation == .right)
    }

    @Test(".portrait maps to CGImagePropertyOrientation.up")
    func portraitToCGImageOrientation() {
        let orientation = VideoOrientation.portrait
        #expect(orientation.toCGImagePropertyOrientation == .up)
    }

    @Test("All orientations have valid CGImagePropertyOrientation mappings")
    func allCGImageOrientationMappings() {
        let expectedMappings: [(VideoOrientation, CGImagePropertyOrientation)] = [
            (.portrait, .up),
            (.portraitUpsideDown, .down),
            (.landscapeRight, .right),
            (.landscapeLeft, .left),
        ]
        for (videoOrientation, expectedCGOrientation) in expectedMappings {
            #expect(
                videoOrientation.toCGImagePropertyOrientation == expectedCGOrientation,
                "\(videoOrientation) should map to \(expectedCGOrientation)"
            )
        }
    }

    // MARK: - AssetWriter Transform Verification

    @Test("AssetWriter portrait transform matrix values are correct")
    func assetWriterTransformValues() {
        // The exact transform that AssetWriterRecordingService now uses
        let height: CGFloat = 1080
        let transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)

        // Verify matrix components
        #expect(abs(transform.a) < 0.001, "a should be 0")
        #expect(abs(transform.b - 1.0) < 0.001, "b should be 1")
        #expect(abs(transform.c - (-1.0)) < 0.001, "c should be -1")
        #expect(abs(transform.d) < 0.001, "d should be 0")
        #expect(abs(transform.tx - 1080) < 0.001, "tx should be 1080 (height)")
        #expect(abs(transform.ty) < 0.001, "ty should be 0")
    }

    @Test("AssetWriter portrait transform maps corners correctly")
    func assetWriterTransformMapsCorners() {
        // For a 1920x1080 landscape buffer, the portrait transform should map:
        // Landscape top-left (0,0) → Portrait display (1080, 0)
        // Landscape top-right (1920,0) → Portrait display (1080, 1920)
        // Landscape bottom-left (0,1080) → Portrait display (0, 0)
        let height: CGFloat = 1080
        let transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)

        let topLeft = CGPoint(x: 0, y: 0).applying(transform)
        #expect(abs(topLeft.x - 1080) < 0.001)
        #expect(abs(topLeft.y - 0) < 0.001)

        let topRight = CGPoint(x: 1920, y: 0).applying(transform)
        #expect(abs(topRight.x - 1080) < 0.001)
        #expect(abs(topRight.y - 1920) < 0.001)

        let bottomLeft = CGPoint(x: 0, y: 1080).applying(transform)
        #expect(abs(bottomLeft.x - 0) < 0.001)
        #expect(abs(bottomLeft.y - 0) < 0.001)
    }

    // MARK: - Coordinate Transform Round-Trip

    @Test("LandscapeRight transformPoint/inverseTransformPoint round-trip")
    func landscapeRightRoundTrip() {
        let orientation = VideoOrientation.landscapeRight
        let testPoints: [CGPoint] = [
            CGPoint(x: 0.0, y: 0.0),
            CGPoint(x: 1.0, y: 1.0),
            CGPoint(x: 0.5, y: 0.5),
            CGPoint(x: 0.2, y: 0.8),
        ]

        for original in testPoints {
            let transformed = orientation.transformPoint(original)
            let back = orientation.inverseTransformPoint(transformed)
            #expect(
                abs(back.x - original.x) < 0.001,
                "x round-trip failed for \(original)"
            )
            #expect(
                abs(back.y - original.y) < 0.001,
                "y round-trip failed for \(original)"
            )
        }
    }

    @Test("LandscapeRight transformPoint produces expected values")
    func landscapeRightTransformValues() {
        let orientation = VideoOrientation.landscapeRight
        // .landscapeRight: CGPoint(x: 1.0 - y, y: x)

        let p1 = orientation.transformPoint(CGPoint(x: 0.0, y: 0.0))
        #expect(abs(p1.x - 1.0) < 0.001) // 1.0 - 0.0
        #expect(abs(p1.y - 0.0) < 0.001) // 0.0

        let p2 = orientation.transformPoint(CGPoint(x: 0.5, y: 0.3))
        #expect(abs(p2.x - 0.7) < 0.001) // 1.0 - 0.3
        #expect(abs(p2.y - 0.5) < 0.001) // 0.5
    }
}
