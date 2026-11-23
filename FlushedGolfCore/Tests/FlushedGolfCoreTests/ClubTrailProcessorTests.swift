import CoreGraphics
import Foundation
import XCTest

@testable import FlushedGolfCore

// MARK: - ClubTrailProcessorTests

/// Tests for ClubTrailProcessor — the display-level trail builder.
///
/// These tests use synthetic swing data to validate gap-filling and
/// frame bounding without requiring device builds.
///
/// Rollback note (Mar 12, 2026): If trail still looks wrong on device,
/// revert ClubTrailProcessor.swift and restore the raw-position-only
/// code in VideoPlayerViewModel+FrameAccess.swift:updateTrailCache().
final class ClubTrailProcessorTests: XCTestCase {
    // MARK: - Helpers

    /// Generate a synthetic golf swing arc (semicircular path).
    static func syntheticSwingArc(
        frames: [Int],
        centerX: CGFloat = 0.5,
        centerY: CGFloat = 0.5,
        radius: CGFloat = 0.3
    ) -> [ClubTrailProcessor.RawDetection] {
        let totalFrames = (frames.max() ?? 100) - (frames.min() ?? 0) + 1
        let startFrame = frames.min() ?? 0

        return frames.map { frame in
            let progress = CGFloat(frame - startFrame) / CGFloat(max(totalFrames - 1, 1))
            let angle = progress * .pi
            let x = centerX + radius * cos(angle)
            let y = centerY - radius * sin(angle)
            return ClubTrailProcessor.RawDetection(frameIndex: frame, point: CGPoint(x: x, y: y))
        }
    }

    // MARK: - Basic Behavior

    func testEmptyInput() {
        let result = ClubTrailProcessor.buildTrail(from: [], takeawayFrame: nil, impactFrame: nil, fps: 60)
        XCTAssertTrue(result.isEmpty)
    }

    func testSingleDetection() {
        let result = ClubTrailProcessor.buildTrail(
            from: [.init(frameIndex: 0, point: .init(x: 0.5, y: 0.7))],
            takeawayFrame: nil, impactFrame: nil, fps: 60
        )
        XCTAssertTrue(result.isEmpty, "Need >= 2 detections")
    }

    func testConsecutiveFramesNoInterpolation() {
        let detections = Self.syntheticSwingArc(frames: Array(10 ... 20))
        let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 60)

        XCTAssertEqual(result.count, 11)
        XCTAssertTrue(result.allSatisfy { !$0.isInterpolated })
    }

    // MARK: - Gap Filling

    func testTwoFrameGapFilled() {
        let detections = [
            ClubTrailProcessor.RawDetection(frameIndex: 10, point: .init(x: 0.3, y: 0.5)),
            ClubTrailProcessor.RawDetection(frameIndex: 12, point: .init(x: 0.35, y: 0.48)),
        ]
        let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 60)

        XCTAssertEqual(result.count, 3, "2 real + 1 interpolated")
        XCTAssertEqual(result[0].frameIndex, 10)
        XCTAssertFalse(result[0].isInterpolated)
        XCTAssertTrue(result[1].isInterpolated)
        XCTAssertEqual(result[1].frameIndex, 11)
        XCTAssertEqual(result[2].frameIndex, 12)
        XCTAssertFalse(result[2].isInterpolated)
    }

    func testHalfDensityGapFilling() {
        // Every other frame — matches real device scenario (~50% density)
        let allFrames = Array(stride(from: 164, to: 256, by: 2))
        let detections = Self.syntheticSwingArc(frames: allFrames)

        let result = ClubTrailProcessor.buildTrail(
            from: detections, takeawayFrame: 164, impactFrame: 226, fps: 60
        )

        XCTAssertGreaterThan(result.count, detections.count, "Gap filling should increase point count")

        let realPoints = result.filter { !$0.isInterpolated }
        XCTAssertEqual(realPoints.count, detections.count, "Real detections preserved")

        let interpolated = result.filter(\.isInterpolated)
        XCTAssertEqual(interpolated.count, detections.count - 1,
                       "Each 2-frame gap → 1 interpolated point")
    }

    func testInterpolationFollowsArc() {
        // Gentle arc with a 3-frame gap — endpoints close enough (<0.15) for Catmull-Rom.
        // The surrounding points curve upward, so Catmull-Rom should deviate from straight line.
        let detections = [
            ClubTrailProcessor.RawDetection(frameIndex: 0, point: .init(x: 0.50, y: 0.50)),
            ClubTrailProcessor.RawDetection(frameIndex: 1, point: .init(x: 0.47, y: 0.42)),
            // Gap: frames 2, 3 missing (gap=3, distance ~0.09 < 0.15 → Catmull-Rom)
            ClubTrailProcessor.RawDetection(frameIndex: 4, point: .init(x: 0.40, y: 0.38)),
            ClubTrailProcessor.RawDetection(frameIndex: 5, point: .init(x: 0.38, y: 0.44)),
        ]

        let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 60)

        let gapPoints = result.filter { $0.frameIndex > 1 && $0.frameIndex < 4 }
        XCTAssertFalse(gapPoints.isEmpty, "Gap should be filled")

        // With Catmull-Rom, the interpolated points should follow the curve
        // rather than sitting exactly on the straight line between endpoints.
        // Straight line from (0.47, 0.42) to (0.40, 0.38): midpoint = (0.435, 0.40)
        if let midGapPoint = gapPoints.first {
            let straightMidX: CGFloat = 0.435
            let straightMidY: CGFloat = 0.40
            let devX = abs(midGapPoint.point.x - straightMidX)
            let devY = abs(midGapPoint.point.y - straightMidY)
            // At least one axis should deviate (Catmull-Rom curves through control points)
            let totalDev = devX + devY
            XCTAssertGreaterThan(totalDev, 0.001,
                                 "Catmull-Rom should deviate from straight line, point=\(midGapPoint.point)")
        }
    }

    // MARK: - Frame Bounding

    func testTakeawayFilter() {
        let detections = Self.syntheticSwingArc(frames: Array(0 ... 20))
        let result = ClubTrailProcessor.buildTrail(
            from: detections, takeawayFrame: 10, impactFrame: nil, fps: 60
        )

        let minFrame = result.map(\.frameIndex).min() ?? 0
        XCTAssertGreaterThanOrEqual(minFrame, 10, "No points before takeaway")
    }

    func testImpactFollowThrough() {
        let detections = Self.syntheticSwingArc(frames: Array(0 ... 100))
        let result = ClubTrailProcessor.buildTrail(
            from: detections, takeawayFrame: 0, impactFrame: 50, fps: 60, followThroughDuration: 0.5
        )

        let maxFrame = result.map(\.frameIndex).max() ?? 0
        XCTAssertLessThanOrEqual(maxFrame, 80, "Trail ends at impact(50) + follow-through(30)")
    }

    func testNoImpactFrameShowsAll() {
        let detections = Self.syntheticSwingArc(frames: Array(10 ... 100))
        let result = ClubTrailProcessor.buildTrail(
            from: detections, takeawayFrame: 10, impactFrame: nil, fps: 60
        )

        let maxFrame = result.map(\.frameIndex).max() ?? 0
        XCTAssertEqual(maxFrame, 100)
    }

    // MARK: - Large Gap Handling

    func testLargeJumpUsesLinear() {
        // Endpoints > 0.15 apart
        let detections = [
            ClubTrailProcessor.RawDetection(frameIndex: 0, point: .init(x: 0.1, y: 0.1)),
            ClubTrailProcessor.RawDetection(frameIndex: 4, point: .init(x: 0.5, y: 0.5)),
        ]
        let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 60)

        let interpPoints = result.filter(\.isInterpolated)
        XCTAssertFalse(interpPoints.isEmpty)

        for p in interpPoints {
            let deviation = abs(p.point.x - p.point.y)
            XCTAssertLessThan(deviation, 0.02, "Linear should stay on y=x line, deviation=\(deviation)")
        }
    }

    /// The longest gap that is filled: 0.15 s, nine frames at 60 a second
    func testTheLongestGapThatIsFilled() {
        let detections = [
            ClubTrailProcessor.RawDetection(frameIndex: 0, point: .init(x: 0.5, y: 0.5)),
            ClubTrailProcessor.RawDetection(frameIndex: 9, point: .init(x: 0.55, y: 0.48)),
        ]
        let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 60)

        XCTAssertEqual(result.filter(\.isInterpolated).count, 8, "every frame between the two")
        XCTAssertFalse(result.contains(where: \.afterGap))
    }

    // MARK: - Where the club head was not seen

    /// Until 23 Nov 2026 every gap was joined, whatever its length: on the phone's swings, a
    /// straight line across up to 0.57 s in which no club head was found
    func testAStretchWithNoClubHeadIsNotJoined() {
        let detections = [
            ClubTrailProcessor.RawDetection(frameIndex: 0, point: .init(x: 0.50, y: 0.50)),
            ClubTrailProcessor.RawDetection(frameIndex: 1, point: .init(x: 0.51, y: 0.49)),
            ClubTrailProcessor.RawDetection(frameIndex: 11, point: .init(x: 0.60, y: 0.30)),
            ClubTrailProcessor.RawDetection(frameIndex: 12, point: .init(x: 0.61, y: 0.29)),
        ]
        // 10 frames at 60 a second is 0.167 s: longer than the analysis itself would fill
        let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 60)
        XCTAssertEqual(result.map(\.frameIndex), [0, 1, 11, 12], "nothing put between")
        XCTAssertEqual(result.map(\.afterGap), [false, false, true, false], "the point after the stretch says so")

        // The same frames at 240 a second are 0.042 s apart: filled, as before
        let fast = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 240)
        XCTAssertEqual(fast.count, 13)
        XCTAssertFalse(fast.contains(where: \.afterGap))
        // And 37 frames at 240 a second are 0.154 s
        let wide = [
            ClubTrailProcessor.RawDetection(frameIndex: 0, point: .init(x: 0.5, y: 0.5)),
            ClubTrailProcessor.RawDetection(frameIndex: 37, point: .init(x: 0.55, y: 0.48)),
        ]
        XCTAssertEqual(ClubTrailProcessor.buildTrail(from: wide, takeawayFrame: nil, impactFrame: nil, fps: 240).map(\.afterGap), [false, true])
    }

    /// A head marked on the picture's border may be outside it, its mark where the club crosses
    /// the border: those marks are left out, and the path starts again where the head comes
    /// back in, however short the time
    func testThePathStopsAtThePicturesBorderAndStartsAgainFromIt() {
        var detections: [ClubTrailProcessor.RawDetection] = []
        for frame in 0 ..< 10 { detections.append(.init(frameIndex: frame, point: .init(x: 0.90 + 0.008 * CGFloat(frame), y: 0.50))) }
        // Six frames on the right border, sliding up it
        for frame in 10 ..< 16 { detections.append(.init(frameIndex: frame, point: .init(x: 0.998, y: 0.50 - 0.02 * CGFloat(frame - 9)))) }
        for frame in 16 ..< 26 { detections.append(.init(frameIndex: frame, point: .init(x: 0.975 - 0.008 * CGFloat(frame - 16), y: 0.36))) }
        let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 240)

        XCTAssertEqual(result.map(\.frameIndex), Array(0 ..< 10) + Array(16 ..< 26), "the marks on the border are left out")
        XCTAssertEqual(result.filter(\.afterGap).map(\.frameIndex), [16], "and nothing joins the two sides of them")
        XCTAssertFalse(result.contains { ClubInFrame.isOnBorder($0.point) })
        // The marks beside the border are a head seen, in the picture: 2.8% and 2.5% in
        XCTAssertEqual(result.first { $0.frameIndex == 9 }.map { Double($0.point.x) } ?? 0, 0.972, accuracy: 1e-9)
        XCTAssertEqual(result.first { $0.frameIndex == 16 }.map { Double($0.point.x) } ?? 0, 0.975, accuracy: 1e-9)
    }

    /// A head close to the edge and in sight is drawn like any other (on three range swings of
    /// 20 Nov 2026 the club head rested 4% to 6% from the picture's right edge)
    func testAHeadBesideTheEdgeAndInSightIsDrawn() {
        var detections: [ClubTrailProcessor.RawDetection] = []
        for frame in 0 ..< 30 { detections.append(.init(frameIndex: frame, point: .init(x: 0.985, y: 0.70 - 0.005 * CGFloat(frame)))) }
        let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 240)
        XCTAssertEqual(result.count, 30, "1.5% from the edge: seen")
        XCTAssertFalse(result.contains(where: \.afterGap))
    }

    func testAFewMarksOnTheBorderCanBeStraysAndAreKept() {
        var detections: [ClubTrailProcessor.RawDetection] = []
        for frame in 0 ..< 10 { detections.append(.init(frameIndex: frame, point: .init(x: 0.90 + 0.008 * CGFloat(frame), y: 0.50))) }
        for frame in 10 ..< 13 { detections.append(.init(frameIndex: frame, point: .init(x: 0.995, y: 0.50))) }
        for frame in 13 ..< 23 { detections.append(.init(frameIndex: frame, point: .init(x: 0.975 - 0.008 * CGFloat(frame - 13), y: 0.50))) }
        let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 240)
        XCTAssertEqual(result.count, 23)
        XCTAssertFalse(result.contains(where: \.afterGap))
    }

    /// A path that begins or ends on the border has nothing before it, or after it, to be parted from
    func testAPathThatBeginsOrEndsOnTheBorder() {
        var detections: [ClubTrailProcessor.RawDetection] = []
        for frame in 0 ..< 6 { detections.append(.init(frameIndex: frame, point: .init(x: 0.995, y: 0.50))) }
        for frame in 6 ..< 16 { detections.append(.init(frameIndex: frame, point: .init(x: 0.90, y: 0.50 - 0.01 * CGFloat(frame)))) }
        for frame in 16 ..< 22 { detections.append(.init(frameIndex: frame, point: .init(x: 0.50, y: 0.005))) }
        let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: 240)
        XCTAssertEqual(result.map(\.frameIndex), Array(6 ..< 16))
        XCTAssertEqual(result.first?.afterGap, false, "a path's first point is never after a gap")
        XCTAssertFalse(result.contains(where: \.afterGap))

        // Nothing but the border: no path
        XCTAssertTrue(ClubTrailProcessor.buildTrail(from: Array(detections[0 ..< 6]), takeawayFrame: nil, impactFrame: nil, fps: 240).isEmpty)
    }

    // MARK: - Real-World Scenario

    func testRealWorldDTLScenario() {
        // Simulate actual device: 60fps, mixed density, 92-frame window
        var detectionFrames: [Int] = []
        for f in 164 ... 256 {
            if f < 190 {
                if f % 2 == 0 { detectionFrames.append(f) }
            } else if f < 220 {
                if f % 3 == 0 { detectionFrames.append(f) }
            } else {
                if f % 2 == 0 { detectionFrames.append(f) }
            }
        }

        let detections = Self.syntheticSwingArc(frames: detectionFrames)
        let result = ClubTrailProcessor.buildTrail(
            from: detections, takeawayFrame: 164, impactFrame: 226, fps: 60, followThroughDuration: 0.5
        )

        XCTAssertGreaterThan(result.count, detections.count, "Gap filling adds points")

        // Check no huge gaps remain in output
        let sorted = result.sorted { $0.frameIndex < $1.frameIndex }
        var maxGap = 0
        for i in 1 ..< sorted.count {
            maxGap = max(maxGap, sorted[i].frameIndex - sorted[i - 1].frameIndex)
        }
        XCTAssertLessThanOrEqual(maxGap, 3, "Max gap after interpolation: \(maxGap)")

        // Downswing coverage
        let downswingPoints = result.filter { $0.frameIndex >= 190 && $0.frameIndex <= 220 }
        XCTAssertGreaterThanOrEqual(downswingPoints.count, 15,
                                    "Downswing needs ≥15 points, got \(downswingPoints.count)")
    }

    // MARK: - Catmull-Rom

    func testCatmullRomEndpoints() {
        let p0 = CGPoint(x: 0.0, y: 0.0)
        let p1 = CGPoint(x: 0.3, y: 0.4)
        let p2 = CGPoint(x: 0.7, y: 0.6)
        let p3 = CGPoint(x: 1.0, y: 1.0)

        let atStart = ClubTrailProcessor.catmullRom(t: 0, p0: p0, p1: p1, p2: p2, p3: p3)
        let atEnd = ClubTrailProcessor.catmullRom(t: 1, p0: p0, p1: p1, p2: p2, p3: p3)

        XCTAssertEqual(atStart.x, p1.x, accuracy: 0.001)
        XCTAssertEqual(atStart.y, p1.y, accuracy: 0.001)
        XCTAssertEqual(atEnd.x, p2.x, accuracy: 0.001)
        XCTAssertEqual(atEnd.y, p2.y, accuracy: 0.001)
    }

    func testCatmullRomCollinear() {
        let mid = ClubTrailProcessor.catmullRom(
            t: 0.5,
            p0: CGPoint(x: 0.0, y: 0.0),
            p1: CGPoint(x: 0.25, y: 0.25),
            p2: CGPoint(x: 0.75, y: 0.75),
            p3: CGPoint(x: 1.0, y: 1.0)
        )
        XCTAssertEqual(mid.x, 0.5, accuracy: 0.01)
        XCTAssertEqual(mid.y, 0.5, accuracy: 0.01)
    }

    // MARK: - Impact Anchor

    func testImpactAnchorInsertedWhenNoDetectionNearImpact() {
        // Simulate a swing where detections stop short of impact (motion blur gap).
        // Detections at frames 164-210 (every 2 frames), then gap until 230.
        let preImpactFrames = stride(from: 164, through: 210, by: 2).map { $0 }
        let postImpactFrames = stride(from: 230, through: 260, by: 2).map { $0 }

        let preDetections = Self.syntheticSwingArc(frames: preImpactFrames)
        let postDetections = Self.syntheticSwingArc(frames: postImpactFrames)
        let allDetections = preDetections + postDetections

        let ballPosition = CGPoint(x: 0.62, y: 0.71)

        let result = ClubTrailProcessor.buildTrail(
            from: allDetections,
            takeawayFrame: 164,
            impactFrame: 226,
            fps: 60,
            impactAnchor: ballPosition
        )

        // The impact anchor should be in the trail
        let atImpact = result.filter { $0.frameIndex == 226 }
        XCTAssertFalse(atImpact.isEmpty, "Impact anchor should be present at frame 226")

        if let anchor = atImpact.first {
            XCTAssertEqual(anchor.point.x, 0.62, accuracy: 0.001)
            XCTAssertEqual(anchor.point.y, 0.71, accuracy: 0.001)
        }
    }

    func testImpactAnchorAlwaysReplacesAtImpactFrame() {
        // Per ClubTrailProcessor.swift:105: "ALWAYS insert impact anchor at the
        // impact frame, replacing any existing detection. The club physically
        // MUST pass through the ball at impact." The ball position is treated
        // as ground truth; Kalman-predicted detections near impact are often
        // wrong because the constant-acceleration model overshoots.
        let frames = stride(from: 164, through: 240, by: 2).map { $0 }
        let detections = Self.syntheticSwingArc(frames: frames)

        let ballPosition = CGPoint(x: 0.62, y: 0.71)

        let result = ClubTrailProcessor.buildTrail(
            from: detections,
            takeawayFrame: 164,
            impactFrame: 226,
            fps: 60,
            impactAnchor: ballPosition
        )

        // Even though frame 226 had a detection in the input, the anchor wins.
        let atImpact = result.filter { $0.frameIndex == 226 }
        XCTAssertEqual(atImpact.count, 1, "Anchor produces exactly one point at impact")

        if let point = atImpact.first {
            XCTAssertEqual(point.point.x, ballPosition.x, accuracy: 0.001,
                           "Position should match ball anchor, not arc detection")
            XCTAssertEqual(point.point.y, ballPosition.y, accuracy: 0.001,
                           "Position should match ball anchor, not arc detection")
        }
    }

    func testImpactAnchorCompletesArc() {
        // Verify that the anchor creates smooth interpolation through ball position.
        // Detections: 164-200 (backswing+downswing), gap at impact, 240-260 (follow-through)
        let preFrames = stride(from: 164, through: 200, by: 2).map { $0 }
        let postFrames = stride(from: 240, through: 260, by: 2).map { $0 }
        let detections = Self.syntheticSwingArc(frames: preFrames + postFrames)

        let ballPosition = CGPoint(x: 0.62, y: 0.71)

        let withAnchor = ClubTrailProcessor.buildTrail(
            from: detections,
            takeawayFrame: 164,
            impactFrame: 226,
            fps: 60,
            impactAnchor: ballPosition
        )

        let withoutAnchor = ClubTrailProcessor.buildTrail(
            from: detections,
            takeawayFrame: 164,
            impactFrame: 226,
            fps: 60
        )

        // With anchor should have more points (the anchor plus interpolation to/from it)
        XCTAssertGreaterThan(withAnchor.count, withoutAnchor.count,
            "Anchor should add interpolated points through impact")
    }

    func testCatmullRomDegenerate() {
        let result = ClubTrailProcessor.catmullRom(
            t: 0.5,
            p0: CGPoint(x: 0.5, y: 0.5),
            p1: CGPoint(x: 0.5, y: 0.5),
            p2: CGPoint(x: 0.8, y: 0.8),
            p3: CGPoint(x: 0.8, y: 0.8)
        )
        XCTAssertTrue(result.x >= 0.5 && result.x <= 0.8)
        XCTAssertTrue(result.y >= 0.5 && result.y <= 0.8)
    }

    // MARK: - Timing constants scale with frame rate

    func testGapPolicyIsInSecondsNotFrames() {
        // An 8-frame gap over a short, curved span: 133 ms at 60 fps (longer than the
        // 83 ms arc limit → linear fill), 33 ms at 240 fps (an arc, Catmull-Rom).
        let detections = [
            ClubTrailProcessor.RawDetection(frameIndex: 0, point: .init(x: 0.50, y: 0.50)),
            ClubTrailProcessor.RawDetection(frameIndex: 1, point: .init(x: 0.47, y: 0.42)),
            ClubTrailProcessor.RawDetection(frameIndex: 9, point: .init(x: 0.40, y: 0.38)),
            ClubTrailProcessor.RawDetection(frameIndex: 10, point: .init(x: 0.38, y: 0.44)),
        ]
        func maxDeviationFromChord(fps: Double) -> CGFloat {
            let result = ClubTrailProcessor.buildTrail(from: detections, takeawayFrame: nil, impactFrame: nil, fps: fps)
            let gap = result.filter { $0.frameIndex > 1 && $0.frameIndex < 9 }
            XCTAssertFalse(gap.isEmpty, "\(Int(fps)) fps: gap should be filled")
            let a = detections[1].point, b = detections[2].point
            return gap.map { p -> CGFloat in
                // Distance from the chord a→b
                let t = ((p.point.x - a.x) * (b.x - a.x) + (p.point.y - a.y) * (b.y - a.y)) / (pow(b.x - a.x, 2) + pow(b.y - a.y, 2))
                let proj = CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y))
                return hypot(p.point.x - proj.x, p.point.y - proj.y)
            }.max() ?? 0
        }
        XCTAssertLessThan(maxDeviationFromChord(fps: 60), 0.001, "133 ms gap at 60 fps is filled linearly")
        XCTAssertGreaterThan(maxDeviationFromChord(fps: 240), 0.001, "33 ms gap at 240 fps is filled with an arc")

        // So is the longest gap that is joined at all: 30 frames are 0.125 s at 240 fps, and
        // half a second at 60
        let wide = [
            ClubTrailProcessor.RawDetection(frameIndex: 0, point: .init(x: 0.5, y: 0.5)),
            ClubTrailProcessor.RawDetection(frameIndex: 30, point: .init(x: 0.55, y: 0.48)),
        ]
        let at60 = ClubTrailProcessor.buildTrail(from: wide, takeawayFrame: nil, impactFrame: nil, fps: 60)
        let at240 = ClubTrailProcessor.buildTrail(from: wide, takeawayFrame: nil, impactFrame: nil, fps: 240)
        XCTAssertEqual(at60.filter(\.isInterpolated).count, 0)
        XCTAssertEqual(at60.map(\.afterGap), [false, true])
        XCTAssertEqual(at240.filter(\.isInterpolated).count, 29)
        XCTAssertFalse(at240.contains(where: \.afterGap))
    }

    /// With the ball's place given, the path is carried to it at impact whatever the gap: the
    /// club passes through the ball
    func testTheGapToTheImpactAnchorIsStillAnArc() {
        let detections = [
            ClubTrailProcessor.RawDetection(frameIndex: 0, point: .init(x: 0.30, y: 0.20)),
            ClubTrailProcessor.RawDetection(frameIndex: 1, point: .init(x: 0.32, y: 0.22)),
            ClubTrailProcessor.RawDetection(frameIndex: 60, point: .init(x: 0.80, y: 0.70)),
        ]
        let result = ClubTrailProcessor.buildTrail(
            from: detections, takeawayFrame: 0, impactFrame: 50, fps: 240, impactAnchor: CGPoint(x: 0.7, y: 0.8)
        )
        XCTAssertFalse(result.first { $0.frameIndex == 50 }?.afterGap ?? true, "49 frames, 0.2 s, and joined")
        XCTAssertTrue(result.contains { $0.isInterpolated && $0.frameIndex < 50 })
    }
}
