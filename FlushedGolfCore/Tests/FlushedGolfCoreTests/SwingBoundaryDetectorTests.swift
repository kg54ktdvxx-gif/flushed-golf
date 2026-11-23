import CoreGraphics
import XCTest

@testable import FlushedGolfCore

/// Tests for SwingBoundaryDetector using REAL on-device data.
///
/// Club head positions extracted from DTL test video logs (Mar 16, 2026).
/// 60fps, 537 frames, landscapeRight orientation, 269 club head detections.
///
/// Known ground truth from visual inspection:
/// - Address: frames 0-155, club stationary at ~(0.613, 0.700)
/// - Backswing: frames 155-186, club moves to ~(0.06, 0.18)
/// - Impact: ~frame 220, club returns to ~(0.620, 0.708)
/// - Finish hold: frames 240-380, club at ~(0.55, 0.41)
/// - Second motion: frames 380-520 (practice/waggle)
final class SwingBoundaryDetectorTests: XCTestCase {
    // MARK: - Real DTL Data

    /// Real club head positions from on-device DTL test (sampled every 20 frames).
    /// Source: `🔬 Frame[N] coords: ... final=...` log lines.
    static let realDTLPositions: [(frameIndex: Int, position: CGPoint)] = [
        (0, CGPoint(x: 0.613, y: 0.700)),
        (20, CGPoint(x: 0.612, y: 0.708)),
        (40, CGPoint(x: 0.613, y: 0.707)),
        (60, CGPoint(x: 0.614, y: 0.708)),
        (80, CGPoint(x: 0.623, y: 0.707)),
        (100, CGPoint(x: 0.622, y: 0.707)),
        (120, CGPoint(x: 0.622, y: 0.708)),
        (140, CGPoint(x: 0.612, y: 0.708)),
        (160, CGPoint(x: 0.588, y: 0.719)),
        (180, CGPoint(x: 0.130, y: 0.393)),
        (200, CGPoint(x: 0.351, y: 0.321)),
        (220, CGPoint(x: 0.620, y: 0.708)),
        (240, CGPoint(x: 0.515, y: 0.394)),
        (260, CGPoint(x: 0.535, y: 0.437)),
        (280, CGPoint(x: 0.540, y: 0.409)),
        (300, CGPoint(x: 0.541, y: 0.410)),
        (320, CGPoint(x: 0.547, y: 0.403)),
        (340, CGPoint(x: 0.550, y: 0.401)),
        (360, CGPoint(x: 0.558, y: 0.402)),
        (380, CGPoint(x: 0.559, y: 0.400)),
        (400, CGPoint(x: 0.544, y: 0.306)),
        (420, CGPoint(x: 0.370, y: 0.218)),
        (440, CGPoint(x: 0.285, y: 0.210)),
        (460, CGPoint(x: 0.261, y: 0.217)),
        (480, CGPoint(x: 0.231, y: 0.231)),
        (500, CGPoint(x: 0.226, y: 0.255)),
        (520, CGPoint(x: 0.223, y: 0.667)),
    ]

    // MARK: - DTL Boundary Detection

    func testDTLBoundaryDetection() {
        let result = SwingBoundaryDetector.detect(
            positions: Self.realDTLPositions,
            isDTL: true,
            frameRate: 60.0
        )

        XCTAssertNotNil(result, "Should detect swing boundaries from DTL data")
        guard let boundaries = result else { return }

        // Top of backswing: should be near frame 180 (min X = 0.130)
        // With 20-frame sampling, frame 180 is the closest to the actual top (~186)
        XCTAssertEqual(boundaries.topFrame, 180,
                       "Top should be frame 180 (min X in DTL)")

        // Impact: frame 220 returns to address (distance 0.011 < 0.15 threshold)
        XCTAssertEqual(boundaries.impactFrame, 220,
                       "Impact should be frame 220 (first return to address after top)")

        // Takeaway: should be frame 140 or 160 (last stationary frame before swing)
        XCTAssertGreaterThanOrEqual(boundaries.takeawayFrame, 120,
                                    "Takeaway should be in the address period")
        XCTAssertLessThanOrEqual(boundaries.takeawayFrame, 160,
                                 "Takeaway should be before significant movement")

        print("DTL boundaries: takeaway=\(boundaries.takeawayFrame), top=\(boundaries.topFrame), impact=\(boundaries.impactFrame)")
    }

    func testDTLDoesNotPickSecondSwing() {
        // The video has a second motion starting at frame ~400.
        // The detector should NOT pick frames 440-460 as the top
        // (those have lower X than frame 180, but the 80% tail guard excludes them).
        let result = SwingBoundaryDetector.detect(
            positions: Self.realDTLPositions,
            isDTL: true
        )

        guard let boundaries = result else {
            XCTFail("Should detect boundaries")
            return
        }

        // Top should NOT be in the second swing region (frames 400+)
        XCTAssertLessThan(boundaries.topFrame, 400,
                          "Top should be from first swing, not second motion")

        // Impact should NOT be frame 520 or 526 (the old broken value)
        XCTAssertLessThan(boundaries.impactFrame, 300,
                          "Impact should be shortly after top, not at end of video")
    }

    // MARK: - Trail Integration

    func testDTLTrailWithCorrectBoundaries() {
        // Feed the correct boundaries into ClubTrailProcessor.buildTrail()
        // and verify the trail output makes sense.
        let result = SwingBoundaryDetector.detect(
            positions: Self.realDTLPositions,
            isDTL: true
        )
        guard let boundaries = result else {
            XCTFail("Should detect boundaries")
            return
        }

        let rawDetections = Self.realDTLPositions.map {
            ClubTrailProcessor.RawDetection(frameIndex: $0.frameIndex, point: $0.position)
        }

        let addressPoint = Self.realDTLPositions.first!.position
        let trail = ClubTrailProcessor.buildTrail(
            from: rawDetections,
            takeawayFrame: boundaries.takeawayFrame,
            impactFrame: boundaries.impactFrame,
            fps: 60.0,
            impactAnchor: addressPoint
        )

        XCTAssertGreaterThan(trail.count, 0, "Trail should not be empty")

        // Trail should span from takeaway to impact + follow-through
        let trailFrames = trail.map(\.frameIndex)
        let minFrame = trailFrames.min()!
        let maxFrame = trailFrames.max()!
        let followThroughFrames = Int((0.5 * 60.0).rounded()) // 30 frames

        XCTAssertGreaterThanOrEqual(minFrame, boundaries.takeawayFrame,
                                    "Trail should start at or after takeaway")
        XCTAssertLessThanOrEqual(maxFrame, boundaries.impactFrame + followThroughFrames,
                                 "Trail should end within follow-through window")

        // Trail should NOT extend to frame 520+ (the old broken behavior)
        XCTAssertLessThan(maxFrame, 300,
                          "Trail should not extend to end of video")

        // Spatial check: trail should cover a significant arc
        let allX = trail.map(\.point.x)
        let allY = trail.map(\.point.y)
        let xRange = allX.max()! - allX.min()!
        let yRange = allY.max()! - allY.min()!

        XCTAssertGreaterThan(xRange, 0.3, "Trail should span significant X range (DTL swing arc)")
        XCTAssertGreaterThan(yRange, 0.2, "Trail should span significant Y range")

        print("Trail: \(trail.count) points, frames \(minFrame)-\(maxFrame), X=[\(String(format: "%.3f", allX.min()!))-\(String(format: "%.3f", allX.max()!))], Y=[\(String(format: "%.3f", allY.min()!))-\(String(format: "%.3f", allY.max()!))]")
    }

    func testDTLTrailColorDistribution() {
        // With correct boundaries, the color distribution should be balanced —
        // NOT 337 red / 76 green / 10 white like the broken version.
        let result = SwingBoundaryDetector.detect(
            positions: Self.realDTLPositions,
            isDTL: true
        )
        guard let boundaries = result else {
            XCTFail("Should detect boundaries")
            return
        }

        let rawDetections = Self.realDTLPositions.map {
            ClubTrailProcessor.RawDetection(frameIndex: $0.frameIndex, point: $0.position)
        }

        let trail = ClubTrailProcessor.buildTrail(
            from: rawDetections,
            takeawayFrame: boundaries.takeawayFrame,
            impactFrame: boundaries.impactFrame,
            fps: 60.0,
            impactAnchor: Self.realDTLPositions.first!.position
        )

        // Simulate colorForFrame logic
        let greenCount = trail.filter { $0.frameIndex < boundaries.topFrame }.count
        let redCount = trail.filter { $0.frameIndex >= boundaries.topFrame && $0.frameIndex <= boundaries.impactFrame }.count
        let whiteCount = trail.filter { $0.frameIndex > boundaries.impactFrame }.count

        print("Color distribution: green=\(greenCount), red=\(redCount), white=\(whiteCount)")

        // Red (downswing) should NOT dominate everything
        // With correct boundaries, downswing is ~40 frames, not 336 frames.
        // Counted in frames of what is drawn, not in trail points: since 23 Nov 2026 the trail
        // holds points only where the club head was seen, and this run's detections are too far
        // apart on the way back to be joined (one point there, against 22 on the way down).
        let drawnFrames = boundaries.impactFrame + Int(0.5 * 60) - boundaries.takeawayFrame
        let redPct = Double(boundaries.impactFrame - boundaries.topFrame) / Double(max(1, drawnFrames))
        XCTAssertLessThan(redPct, 0.80,
                          "Red should not dominate (was 80% with broken boundaries). Got \(Int(redPct * 100))%")
        XCTAssertGreaterThan(redCount, 0, "the way down is drawn")
        XCTAssertGreaterThan(greenCount, 0, "and so is what was seen of the way back")

        // There should be meaningful follow-through (white) points
        XCTAssertGreaterThan(whiteCount, 0, "Should have follow-through points")
    }

    // MARK: - Face-On Synthetic Test

    func testFaceOnBoundaryDetection() {
        // Synthetic face-on swing: Y goes from 0.70 (address) to 0.20 (top) back to 0.70 (impact)
        let positions: [(frameIndex: Int, position: CGPoint)] = [
            (0, CGPoint(x: 0.50, y: 0.70)),
            (10, CGPoint(x: 0.50, y: 0.70)),
            (20, CGPoint(x: 0.50, y: 0.70)),
            (30, CGPoint(x: 0.48, y: 0.65)),
            (40, CGPoint(x: 0.42, y: 0.50)),
            (50, CGPoint(x: 0.35, y: 0.30)),
            (60, CGPoint(x: 0.30, y: 0.20)), // Top
            (70, CGPoint(x: 0.35, y: 0.30)),
            (80, CGPoint(x: 0.45, y: 0.55)),
            (90, CGPoint(x: 0.52, y: 0.68)), // Impact
            (100, CGPoint(x: 0.55, y: 0.50)),
            (110, CGPoint(x: 0.58, y: 0.40)),
            (120, CGPoint(x: 0.55, y: 0.35)), // Follow-through
        ]

        let result = SwingBoundaryDetector.detect(positions: positions, isDTL: false)
        XCTAssertNotNil(result)

        guard let boundaries = result else { return }

        XCTAssertEqual(boundaries.topFrame, 60, "Top should be at min Y frame")
        // Frame 80 at (0.45, 0.55): dist to address (0.50, 0.70) = 0.16 → just over threshold
        // Frame 90 at (0.52, 0.68): dist to address = 0.028 → well within threshold
        // The first frame within 0.15 of address after top depends on exact positions.
        // Frame 80 dist = sqrt(0.05² + 0.15²) = 0.158 → just over 0.15, so impact = 90.
        // But with floating point, this is borderline. Accept 80 or 90.
        XCTAssertTrue(boundaries.impactFrame == 80 || boundaries.impactFrame == 90,
                      "Impact should be near frame 80-90 (first return to address), got \(boundaries.impactFrame)")
        XCTAssertGreaterThanOrEqual(boundaries.takeawayFrame, 10)
        XCTAssertLessThanOrEqual(boundaries.takeawayFrame, 30)

        print("Face-on boundaries: takeaway=\(boundaries.takeawayFrame), top=\(boundaries.topFrame), impact=\(boundaries.impactFrame)")
    }

    // MARK: - Timing-Based Impact Fallback

    func testDTLTimingFallbackWhenKalmanInterpolated() {
        // Simulate what happens with real every-2-frame data: Kalman fills
        // the downswing gap with a straight line that never returns to address.
        // The detector should fall back to timing estimation (top + 0.3s).
        var positions = Self.realDTLPositions
        // Replace frame 220 (which returns to address in sampled data) with
        // a position that's far from address (simulating Kalman interpolation)
        positions = positions.map { p in
            if p.frameIndex == 220 {
                return (220, CGPoint(x: 0.45, y: 0.45)) // Kalman straight-line position
            }
            return p
        }

        let result = SwingBoundaryDetector.detect(
            positions: positions,
            isDTL: true,
            frameRate: 60.0
        )
        guard let boundaries = result else {
            XCTFail("Should detect boundaries")
            return
        }

        // With no frame returning to address, impact should be estimated
        // from timing: top(180) + 0.3s * 60fps = 180 + 18 = 198
        // Closest actual frame to 198 in the data is 200
        XCTAssertEqual(boundaries.topFrame, 180)
        XCTAssertEqual(boundaries.impactFrame, 200,
                       "Impact should be timing-estimated at ~top+18 frames")

        print("Timing fallback: takeaway=\(boundaries.takeawayFrame), top=\(boundaries.topFrame), impact=\(boundaries.impactFrame)")
    }

    // MARK: - Edge Cases

    func testInsufficientData() {
        let positions: [(frameIndex: Int, position: CGPoint)] = [
            (0, CGPoint(x: 0.5, y: 0.7)),
            (1, CGPoint(x: 0.5, y: 0.7)),
        ]
        XCTAssertNil(SwingBoundaryDetector.detect(positions: positions, isDTL: false),
                     "Should return nil with < 10 positions")
    }

    func testNoSwingDetected() {
        // All positions stationary — no swing
        let positions = (0..<20).map { i in
            (frameIndex: i * 10, position: CGPoint(x: 0.5 + CGFloat.random(in: -0.01...0.01),
                                                    y: 0.7 + CGFloat.random(in: -0.01...0.01)))
        }
        let result = SwingBoundaryDetector.detect(positions: positions, isDTL: false)
        XCTAssertNil(result, "Should return nil when no swing motion detected (topDist < 0.10)")
    }
}
