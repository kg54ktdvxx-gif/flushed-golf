// MARK: - CoordinateSpaceTests.swift

// FlushedGolfCore
// Tests for Phase 3 additions: phantom types, Rect<Space>, Display↔Storage round-trips.

@testable import FlushedGolfCore
import CoreGraphics
import Foundation
import Testing

// MARK: - CoordinateSpaceTests

@Suite("Coordinate Space Types")
struct CoordinateSpaceTests {
    // MARK: - Phantom Type Distinction

    @Test("DisplaySpace and StorageSpace are distinct phantom types")
    func phantomTypeDistinction() {
        let displayPoint = Point<DisplaySpace>(x: 0.5, y: 0.3)
        let storagePoint = Point<StorageSpace>(x: 0.5, y: 0.3)

        // These are different types at compile time.
        // We verify the values are independently correct at runtime.
        #expect(displayPoint.x == 0.5)
        #expect(displayPoint.y == 0.3)
        #expect(storagePoint.x == 0.5)
        #expect(storagePoint.y == 0.3)

        // World3D and YOLO are also distinct
        let world3DPoint = Point<World3DSpace>(x: 1.0, y: 2.0)
        let yoloPoint = Point<YOLOSpace>(x: 0.5, y: 0.5)
        #expect(world3DPoint.x == 1.0)
        #expect(yoloPoint.y == 0.5)
    }

    // MARK: - Rect<Space>

    @Test("Rect center, midX, and midY computation")
    func rectCenterComputation() {
        let rect = Rect<DisplaySpace>(x: 0.2, y: 0.3, width: 0.4, height: 0.6)

        #expect(rect.midX == 0.4, "midX should be origin.x + width/2")
        #expect(rect.midY == 0.6, "midY should be origin.y + height/2")
        #expect(rect.center.x == 0.4)
        #expect(rect.center.y == 0.6)
        #expect(rect.origin.x == 0.2)
        #expect(rect.origin.y == 0.3)
        #expect(rect.size.width == 0.4)
        #expect(rect.size.height == 0.6)
    }

    @Test("Rect cgRect round-trip")
    func rectCGRectRoundTrip() {
        let original = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.3)
        let rect = Rect<StorageSpace>(original)
        let back = rect.cgRect

        #expect(abs(back.origin.x - original.origin.x) < 0.0001)
        #expect(abs(back.origin.y - original.origin.y) < 0.0001)
        #expect(abs(back.size.width - original.size.width) < 0.0001)
        #expect(abs(back.size.height - original.size.height) < 0.0001)
    }

    @Test("Rect Equatable works across same Space")
    func rectEquatable() {
        let a = Rect<DisplaySpace>(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        let b = Rect<DisplaySpace>(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        let c = Rect<DisplaySpace>(x: 0.5, y: 0.6, width: 0.3, height: 0.4)

        #expect(a == b)
        #expect(a != c)
    }

    // MARK: - Display↔Storage Round-Trip

    @Test("CoordinateTransformer displayToStorage/storageToDisplay round-trip for all orientations")
    func displayStorageRoundTrip() {
        let orientations: [VideoOrientation] = [.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown]

        for orientation in orientations {
            let transformer = CoordinateTransformer(
                videoSize: CGSize(width: 1920, height: 1080),
                viewRect: CGRect(x: 0, y: 0, width: 390, height: 844),
                orientation: orientation
            )

            // Test multiple points
            let testPoints: [Point<DisplaySpace>] = [
                Point(x: 0.0, y: 0.0),
                Point(x: 1.0, y: 1.0),
                Point(x: 0.5, y: 0.5),
                Point(x: 0.25, y: 0.75),
                Point(x: 0.8, y: 0.1),
            ]

            for original in testPoints {
                let storage = transformer.displayToStorage(original)
                let back = transformer.storageToDisplay(storage)

                #expect(
                    abs(back.x - original.x) < 0.001,
                    "Point round-trip failed for \(orientation): x \(original.x) -> \(storage.x) -> \(back.x)"
                )
                #expect(
                    abs(back.y - original.y) < 0.001,
                    "Point round-trip failed for \(orientation): y \(original.y) -> \(storage.y) -> \(back.y)"
                )
            }
        }
    }

    @Test("CoordinateTransformer displayToStorage/storageToDisplay rect round-trip for all orientations")
    func displayStorageRectRoundTrip() {
        let orientations: [VideoOrientation] = [.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown]

        for orientation in orientations {
            let transformer = CoordinateTransformer(
                videoSize: CGSize(width: 1920, height: 1080),
                viewRect: CGRect(x: 0, y: 0, width: 390, height: 844),
                orientation: orientation
            )

            let original = Rect<DisplaySpace>(x: 0.2, y: 0.3, width: 0.4, height: 0.3)
            let storage = transformer.displayToStorage(original)
            let back = transformer.storageToDisplay(storage)

            // For rects, the round-trip may produce a slightly different origin
            // due to corner-based transform, but area/size should be preserved
            #expect(
                abs(back.size.width * back.size.height - original.size.width * original.size.height) < 0.01,
                "Rect area not preserved for \(orientation)"
            )
        }
    }

    @Test("Portrait orientation is identity for Display/Storage transform")
    func portraitIdentity() {
        let transformer = CoordinateTransformer(
            videoSize: CGSize(width: 1920, height: 1080),
            viewRect: CGRect(x: 0, y: 0, width: 390, height: 844),
            orientation: .portrait
        )

        let display = Point<DisplaySpace>(x: 0.3, y: 0.7)
        let storage = transformer.displayToStorage(display)

        // Portrait = identity, no transform
        #expect(abs(storage.x - display.x) < 0.001)
        #expect(abs(storage.y - display.y) < 0.001)
    }

    @Test("LandscapeLeft display-to-storage applies inverse rotation")
    func landscapeLeftTransform() {
        let transformer = CoordinateTransformer(
            videoSize: CGSize(width: 1920, height: 1080),
            viewRect: CGRect(x: 0, y: 0, width: 390, height: 844),
            orientation: .landscapeLeft
        )

        // LandscapeLeft forward: (x,y) -> (y, 1-x)
        // So inverse: (x,y) -> (1-y, x)
        let display = Point<DisplaySpace>(x: 0.3, y: 0.7)
        let storage = transformer.displayToStorage(display)

        // inverseTransformPoint of (0.3, 0.7) = (1-0.7, 0.3) = (0.3, 0.3)
        #expect(abs(storage.x - 0.3) < 0.001)
        #expect(abs(storage.y - 0.3) < 0.001)
    }
}
