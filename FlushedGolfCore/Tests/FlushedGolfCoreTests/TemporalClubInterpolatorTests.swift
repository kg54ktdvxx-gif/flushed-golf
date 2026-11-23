// MARK: - TemporalClubInterpolatorTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.

import Testing
import Foundation
import CoreGraphics
@testable import FlushedGolfCore

@Suite("TemporalClubInterpolator Tests")
struct TemporalClubInterpolatorTests {
    
    // MARK: - Basic Interpolation Tests
    
    @Test("Interpolates simple 2-frame gap with linear motion")
    func testSimpleGapFill() {
        let interpolator = TemporalClubInterpolator(config: .default)
        
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 3,
                timestamp: 0.1,
                position: CGPoint(x: 0.5, y: 0.6),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        #expect(result.interpolatedCount == 2)
        #expect(result.gapsFilled == 1)
        #expect(result.gapsSkipped == 0)
        #expect(result.allDetections.count == 4)
        
        // Check that interpolated positions are between endpoints
        let interpolated1 = result.allDetections[1]
        #expect(interpolated1.frameIndex == 1)
        #expect(interpolated1.isInterpolated == true)
        #expect(interpolated1.position.x > 0.2 && interpolated1.position.x < 0.5)
        #expect(interpolated1.position.y > 0.3 && interpolated1.position.y < 0.6)
        
        let interpolated2 = result.allDetections[2]
        #expect(interpolated2.frameIndex == 2)
        #expect(interpolated2.isInterpolated == true)
    }
    
    @Test("Skips gaps longer than maxGapSeconds")
    func testLargeGapSkipped() {
        let config = TemporalClubInterpolator.Configuration(maxGapSeconds: 0.2)
        let interpolator = TemporalClubInterpolator(config: config)
        
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 10,
                timestamp: 0.3,  // 300 ms gap (> maxGapSeconds)
                position: CGPoint(x: 0.5, y: 0.6),
                confidence: 0.8
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        #expect(result.interpolatedCount == 0)
        #expect(result.gapsFilled == 0)
        #expect(result.gapsSkipped == 1)
        #expect(result.allDetections.count == 2)  // Only original detections
    }
    
    @Test("Skips gaps with low endpoint confidence")
    func testLowConfidenceSkipped() {
        let interpolator = TemporalClubInterpolator(config: .default)
        
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.2  // Below minEndpointConfidence (0.35)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 3,
                timestamp: 0.1,
                position: CGPoint(x: 0.5, y: 0.6),
                confidence: 0.8
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        #expect(result.interpolatedCount == 0)
        #expect(result.gapsSkipped == 1)
    }
    
    // MARK: - Physics Validation Tests
    
    @Test("Rejects interpolation with club head too far from pivot")
    func testRadiusTooFar() {
        let interpolator = TemporalClubInterpolator(config: .default)
        
        // Create detections where interpolated position would be far from pivot
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 2,
                timestamp: 0.1,
                position: CGPoint(x: 0.9, y: 0.9),  // Far from pivot
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        // Interpolation should be rejected due to radius constraint
        #expect(result.interpolatedCount == 0)
        #expect(result.gapsSkipped == 1)
    }
    
    @Test("Rejects interpolation with excessive velocity")
    func testVelocityTooHigh() {
        let config = TemporalClubInterpolator.Configuration(maxVelocity: 5.0)
        let interpolator = TemporalClubInterpolator(config: config)
        
        // Create detections with very fast motion
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.1, y: 0.1),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.1)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 2,
                timestamp: 0.01,  // Very short time → high velocity
                position: CGPoint(x: 0.5, y: 0.5),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.1)
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        // Interpolation should be rejected due to velocity constraint
        #expect(result.interpolatedCount == 0)
        #expect(result.gapsSkipped == 1)
    }
    
    @Test("Accepts interpolation with valid radius and velocity")
    func testValidPhysics() {
        let interpolator = TemporalClubInterpolator(config: .default)
        
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 3,
                timestamp: 0.1,
                position: CGPoint(x: 0.3, y: 0.4),  // Small, realistic movement
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        #expect(result.interpolatedCount == 2)
        #expect(result.gapsFilled == 1)
        #expect(result.gapsSkipped == 0)
        
        // Verify all interpolated positions have valid radius
        for detection in result.allDetections where detection.isInterpolated {
            if let pivot = detection.pivot {
                let dx = Float(detection.position.x - pivot.x)
                let dy = Float(detection.position.y - pivot.y)
                let radius = sqrt(dx*dx + dy*dy)
                
                #expect(radius >= 0.08)  // minRadius
                #expect(radius <= 0.50)  // maxRadius
            }
        }
    }
    
    // MARK: - Confidence Decay Tests
    
    @Test("Linear confidence decay")
    func testLinearConfidenceDecay() {
        let config = TemporalClubInterpolator.Configuration(confidenceDecay: .linear)
        let interpolator = TemporalClubInterpolator(config: config)
        
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 3,
                timestamp: 0.1,
                position: CGPoint(x: 0.3, y: 0.4),
                confidence: 0.6,
                pivot: CGPoint(x: 0.1, y: 0.2)
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        #expect(result.interpolatedCount == 2)
        
        // Check that confidence decreases linearly
        let conf1 = result.allDetections[1].confidence
        let conf2 = result.allDetections[2].confidence

        // Midpoint should be roughly halfway between endpoints
        let expectedMid: Float = 0.8 + (0.6 - 0.8) * 0.5
        #expect(abs(conf2 - expectedMid) < 0.05)
    }
    
    @Test("Quadratic confidence decay")
    func testQuadraticConfidenceDecay() {
        let config = TemporalClubInterpolator.Configuration(confidenceDecay: .quadratic)
        let interpolator = TemporalClubInterpolator(config: config)
        
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 3,
                timestamp: 0.1,
                position: CGPoint(x: 0.3, y: 0.4),
                confidence: 0.6,
                pivot: CGPoint(x: 0.1, y: 0.2)
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        #expect(result.interpolatedCount == 2)
        
        // Quadratic decay should keep confidence higher near start
        let conf1 = result.allDetections[1].confidence
        let conf2 = result.allDetections[2].confidence
        
        #expect(conf1 > conf2)
    }
    
    // MARK: - Multiple Gaps Tests
    
    @Test("Handles multiple gaps in sequence")
    func testMultipleGaps() {
        let interpolator = TemporalClubInterpolator(config: .default)
        
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 3,
                timestamp: 0.1,
                position: CGPoint(x: 0.3, y: 0.4),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 6,
                timestamp: 0.2,
                position: CGPoint(x: 0.4, y: 0.5),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        #expect(result.gapsFilled == 2)
        #expect(result.interpolatedCount == 4)  // 2 per gap
        #expect(result.allDetections.count == 7)  // 3 original + 4 interpolated
    }
    
    @Test("Handles no gaps (consecutive frames)")
    func testNoGaps() {
        let interpolator = TemporalClubInterpolator(config: .default)
        
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 1,
                timestamp: 0.033,
                position: CGPoint(x: 0.3, y: 0.4),
                confidence: 0.8
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 2,
                timestamp: 0.066,
                position: CGPoint(x: 0.4, y: 0.5),
                confidence: 0.8
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        #expect(result.interpolatedCount == 0)
        #expect(result.gapsFilled == 0)
        #expect(result.gapsSkipped == 0)
        #expect(result.allDetections.count == 3)
    }
    
    // MARK: - Edge Cases
    
    @Test("Handles empty input")
    func testEmptyInput() {
        let interpolator = TemporalClubInterpolator(config: .default)
        let result = interpolator.interpolate([])
        
        #expect(result.interpolatedCount == 0)
        #expect(result.gapsFilled == 0)
        #expect(result.gapsSkipped == 0)
        #expect(result.allDetections.isEmpty)
    }
    
    @Test("Handles single detection")
    func testSingleDetection() {
        let interpolator = TemporalClubInterpolator(config: .default)
        
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        #expect(result.interpolatedCount == 0)
        #expect(result.gapsFilled == 0)
        #expect(result.gapsSkipped == 0)
        #expect(result.allDetections.count == 1)
    }
    
    @Test("Preserves original detection ordering")
    func testPreservesOrdering() {
        let interpolator = TemporalClubInterpolator(config: .default)
        
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 5,
                timestamp: 0.2,
                position: CGPoint(x: 0.3, y: 0.4),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        // Verify all detections are in ascending frame order
        for i in 1..<result.allDetections.count {
            #expect(result.allDetections[i].frameIndex > result.allDetections[i-1].frameIndex)
        }
    }
    
    @Test("Hermite spline produces smooth motion")
    func testSmoothMotion() {
        let interpolator = TemporalClubInterpolator(config: .default)
        
        // Create detections with constant velocity (linear motion)
        let detections = [
            TemporalClubInterpolator.Detection(
                frameIndex: 0,
                timestamp: 0.0,
                position: CGPoint(x: 0.2, y: 0.3),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            ),
            TemporalClubInterpolator.Detection(
                frameIndex: 4,
                timestamp: 0.1,
                position: CGPoint(x: 0.4, y: 0.5),
                confidence: 0.8,
                pivot: CGPoint(x: 0.1, y: 0.2)
            )
        ]
        
        let result = interpolator.interpolate(detections)
        
        #expect(result.interpolatedCount == 3)
        
        // For linear motion with Hermite spline, positions should be evenly spaced
        // (Hermite reduces to linear when velocities are constant)
        let positions = result.allDetections.map { $0.position.x }
        
        // Check spacing is roughly uniform
        let gap1 = positions[1] - positions[0]
        let gap2 = positions[2] - positions[1]
        let gap3 = positions[3] - positions[2]
        
        #expect(abs(gap2 - gap1) < 0.02)  // Roughly equal spacing
        #expect(abs(gap3 - gap2) < 0.02)
    }

    @Test("Target-based interpolation evaluates the spline at the given timestamps only")
    func testTargetsInterpolatedAtGivenTimestamps() {
        let interpolator = TemporalClubInterpolator(config: .default)
        let pivot = CGPoint(x: 0.1, y: 0.2)
        let detections = [
            TemporalClubInterpolator.Detection(frameIndex: 0, timestamp: 0.0, position: CGPoint(x: 0.2, y: 0.3), confidence: 0.8, pivot: pivot),
            TemporalClubInterpolator.Detection(frameIndex: 24, timestamp: 0.1, position: CGPoint(x: 0.5, y: 0.6), confidence: 0.8, pivot: pivot),
        ]
        // The pipeline processed only frames 8 and 16 inside the gap
        let targets = [
            TemporalClubInterpolator.Target(frameIndex: 16, timestamp: 0.1 * 16 / 24, pivot: pivot),
            TemporalClubInterpolator.Target(frameIndex: 8, timestamp: 0.1 * 8 / 24, pivot: pivot),
        ]

        let result = interpolator.interpolate(detections, targets: targets)

        #expect(result.interpolatedCount == 2)
        #expect(result.gapsFilled == 1)
        #expect(result.allDetections.map(\.frameIndex) == [0, 8, 16, 24])
        let p8 = result.allDetections[1]
        #expect(p8.isInterpolated)
        #expect(abs(p8.timestamp - 0.1 / 3) < 1e-9)
        // Linear motion with zero endpoint velocities: the Hermite curve is monotonic between the endpoints
        #expect(p8.position.x > 0.2 && p8.position.x < result.allDetections[2].position.x)
        #expect(result.allDetections[2].position.x < 0.5)
    }

    @Test("Target-based interpolation with no targets inside a gap leaves it alone")
    func testNoTargetsNoInterpolation() {
        let interpolator = TemporalClubInterpolator(config: .default)
        let detections = [
            TemporalClubInterpolator.Detection(frameIndex: 0, timestamp: 0.0, position: CGPoint(x: 0.2, y: 0.3), confidence: 0.8),
            TemporalClubInterpolator.Detection(frameIndex: 3, timestamp: 0.1, position: CGPoint(x: 0.5, y: 0.6), confidence: 0.8),
        ]
        let result = interpolator.interpolate(detections, targets: [])
        #expect(result.interpolatedCount == 0)
        #expect(result.gapsFilled == 0)
        #expect(result.gapsSkipped == 0)
        #expect(result.allDetections.count == 2)
    }

    // MARK: - End speed and overshoot (19 Nov 2026)

    /// Detections at 240 frames a second at `position(frame)`, leaving out `missing`
    private static func track(
        frames: ClosedRange<Int>, missing: ClosedRange<Int>, position: (Int) -> CGPoint
    ) -> [TemporalClubInterpolator.Detection] {
        frames.filter { !missing.contains($0) }.map { frame in
            TemporalClubInterpolator.Detection(
                frameIndex: frame, timestamp: Double(frame) / 240, position: position(frame), confidence: 0.8, pivot: nil
            )
        }
    }

    /// Along the straight line from `start` to `end`, as a share of it: 0 at the start, 1 at the end
    private static func along(_ point: CGPoint, from start: CGPoint, to end: CGPoint) -> Double {
        let dx = end.x - start.x, dy = end.y - start.y
        return Double(((point.x - start.x) * dx + (point.y - start.y) * dy) / (dx * dx + dy * dy))
    }

    @Test("A wobble on the frame before a gap does not send the fill the wrong way")
    func wobbleBeforeTheGap() {
        // Moving down and right at about 2.5 and 2.8 frame heights a second; the head kept on the
        // frame before the gap sits behind the line, as on a 17 Nov downswing (frame 996). Read
        // off that frame alone the head was going backwards, the fill set off the wrong way, the
        // direction check refused it, and the player drew a straight line across the gap.
        let detections = Self.track(frames: 0 ... 40, missing: 21 ... 27) { frame in
            let base = CGPoint(x: 0.3 + 2.5 * Double(frame) / 240, y: 0.3 + 2.8 * Double(frame) / 240)
            return frame == 20 ? CGPoint(x: base.x - 0.025, y: base.y - 0.01) : base
        }
        let result = TemporalClubInterpolator(config: .default).interpolate(detections)
        let filled = result.allDetections.filter(\.isInterpolated)
        #expect(filled.count == 7, "\(filled.count) of 7 frames filled")
        let start = detections.first { $0.frameIndex == 20 }!.position
        let end = detections.first { $0.frameIndex == 28 }!.position
        let shares = filled.map { Self.along($0.position, from: start, to: end) }
        #expect(shares == shares.sorted() && (shares.first ?? -1) > 0, "fill along the gap: \(shares)")
    }

    @Test("A fast entry into a gap does not overshoot its end and come back")
    func fastEntryDoesNotOvershoot() {
        // Going up fast into the gap, a little further on and slow at its far end, as in a 17 Nov
        // backswing (frames 444-474): the fill went 50 px past the end, turned and came back.
        let detections = Self.track(frames: 0 ... 50, missing: 11 ... 39) { frame in
            frame <= 10
                ? CGPoint(x: 0.5, y: 0.8 - 4.0 * Double(frame) / 240)
                : CGPoint(x: 0.5, y: 0.8 - 4.0 * 10 / 240 - 0.06 - 0.5 * Double(frame - 40) / 240)
        }
        let result = TemporalClubInterpolator(config: .default).interpolate(detections)
        let filled = result.allDetections.filter(\.isInterpolated)
        #expect(filled.count == 29, "\(filled.count) of 29 frames filled")
        let start = detections.first { $0.frameIndex == 10 }!.position
        let end = detections.first { $0.frameIndex == 40 }!.position
        let furthest = filled.map { Self.along($0.position, from: start, to: end) }.max() ?? 0
        #expect(furthest <= 1.0, "the fill went \(String(format: "%.2f", furthest)) of the way, past the end")
    }
}
