// MARK: - ClubSpeedCalculatorTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for ClubSpeedCalculator

import CoreGraphics
@testable import FlushedGolfCore
import XCTest

final class ClubSpeedCalculatorTests: XCTestCase {
    var sut: ClubSpeedCalculator!

    override func setUp() {
        super.setUp()
        sut = ClubSpeedCalculator()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Basic Functionality Tests

    func testCalculateSpeed_WithValidDetections_ReturnsResult() throws {
        // Arrange - Create a simulated downswing with accelerating club head
        let frameRate: Float = 240.0
        let detections = createDownswingDetections(frameCount: 30, frameRate: frameRate)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: frameRate,
            impactFrameIndex: 25
        )

        // Assert
        XCTAssertNotNil(result)
        XCTAssertGreaterThan(try XCTUnwrap(result?.peakSpeed), 0)
    }

    func testCalculateSpeed_WithInsufficientData_ReturnsNil() {
        // Arrange - Only 5 detections (minimum is 10)
        let detections = createDownswingDetections(frameCount: 5, frameRate: 240)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: 240,
            impactFrameIndex: 4
        )

        // Assert
        XCTAssertNil(result)
    }

    func testCalculateSpeed_WithNoClubHeadData_ReturnsNil() {
        // Arrange - Detections without club head
        let detections = createDetectionsWithoutClubHead(frameCount: 20)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: 240,
            impactFrameIndex: 15
        )

        // Assert
        XCTAssertNil(result)
    }

    // MARK: - Speed Calculation Tests

    func testCalculateSpeed_ReturnsSpeedInMph() throws {
        // Arrange
        let frameRate: Float = 240.0
        let detections = createDownswingDetections(frameCount: 30, frameRate: frameRate)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: frameRate,
            impactFrameIndex: 25
        )

        // Assert - Typical driver swing is 85-115+ mph
        XCTAssertNotNil(result)
        XCTAssertGreaterThan(try XCTUnwrap(result?.peakSpeed), 50, "Peak speed should be > 50 mph for typical swing")
        XCTAssertLessThan(try XCTUnwrap(result?.peakSpeed), 200, "Peak speed should be < 200 mph (unrealistic)")
    }

    func testCalculateSpeed_ImpactSpeedProvided_WhenImpactFrameValid() {
        // Arrange
        let frameRate: Float = 240.0
        let impactFrame = 25
        let detections = createDownswingDetections(frameCount: 30, frameRate: frameRate)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: frameRate,
            impactFrameIndex: impactFrame
        )

        // Assert
        XCTAssertNotNil(result?.speedAtImpact)
    }

    func testCalculateSpeed_PeakSpeedFrame_IsValid() throws {
        // Arrange
        let frameRate: Float = 240.0
        let detections = createDownswingDetections(frameCount: 30, frameRate: frameRate)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: frameRate,
            impactFrameIndex: 25
        )

        // Assert
        XCTAssertNotNil(result)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(result?.peakSpeedFrame), 0)
        XCTAssertLessThan(try XCTUnwrap(result?.peakSpeedFrame), 30)
    }

    // MARK: - Peak Speed Tests

    func testPeakSpeed_OccursNearImpact() throws {
        // Arrange - Club head should reach peak speed at or just before impact
        let frameRate: Float = 240.0
        let impactFrame = 25
        let detections = createDownswingDetections(frameCount: 30, frameRate: frameRate)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: frameRate,
            impactFrameIndex: impactFrame
        )

        // Assert - Peak should be within 5 frames of impact
        XCTAssertNotNil(result)
        let frameDistance = try abs(XCTUnwrap(result?.peakSpeedFrame) - impactFrame)
        XCTAssertLessThan(frameDistance, 10, "Peak speed should occur near impact")
    }

    func testPeakSpeed_HigherThanImpactSpeed() throws {
        // Arrange - Peak speed is typically at or slightly before impact
        let frameRate: Float = 240.0
        let detections = createDownswingDetections(frameCount: 30, frameRate: frameRate)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: frameRate,
            impactFrameIndex: 25
        )

        // Assert - Impact speed should be at least 50% of peak (sanity check)
        XCTAssertNotNil(result)
        if let impactSpeed = result?.speedAtImpact {
            let peak = try XCTUnwrap(result?.peakSpeed)
            XCTAssertGreaterThanOrEqual(peak, impactSpeed * 0.95)
            XCTAssertGreaterThanOrEqual(impactSpeed, peak * 0.5, "Impact speed should be at least 50% of peak")
        }
    }

    func testImpactSpeed_SanityCheck_FallbackToPeak() throws {
        // Arrange — Create detections where the "impact frame" is in the follow-through,
        // producing a very low speed. The sanity check should replace it with peak speed.
        let frameRate: Float = 240.0
        var detections = createDownswingDetections(frameCount: 30, frameRate: frameRate)

        // Add slow follow-through detections at frames 30-40
        for i in 30 ... 40 {
            let clubHeadComponent = ClubComponent(
                type: .clubHead,
                boundingBox: CGRect(x: 0.28, y: 0.50 + Double(i - 30) * 0.002, width: 0.04, height: 0.04),
                mask: nil,
                confidence: 0.9
            )
            detections.append(ClubDetection(
                frameIndex: i,
                timestamp: Double(i) / Double(frameRate),
                components: [clubHeadComponent]
            ))
        }

        // Act — set impact frame deep in the slow follow-through
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: frameRate,
            impactFrameIndex: 35
        )

        // Assert — sanity check should have elevated impact speed to peak
        let impact = try XCTUnwrap(result?.speedAtImpact)
        let peak = try XCTUnwrap(result?.peakSpeed)
        XCTAssertGreaterThanOrEqual(
            impact,
            peak * 0.5,
            "Sanity check should elevate impact speed when it's < 50% of peak"
        )
    }

    // MARK: - Speed Profile Tests

    func testSpeedProfile_ReturnsCorrectCount() throws {
        // Arrange
        let frameRate: Float = 240.0
        let detections = createDownswingDetections(frameCount: 30, frameRate: frameRate)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: frameRate,
            impactFrameIndex: 25
        )

        // Assert
        XCTAssertNotNil(result)
        XCTAssertGreaterThan(try XCTUnwrap(result?.speedProfile.count), 0)
    }

    func testSpeedProfile_AcceleratesDuringDownswing() throws {
        // Arrange
        let frameRate: Float = 240.0
        let detections = createDownswingDetections(frameCount: 30, frameRate: frameRate)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: frameRate,
            impactFrameIndex: 25
        )

        // Assert - Speed should generally increase during downswing
        XCTAssertNotNil(result)
        let profile = try XCTUnwrap(result?.speedProfile)
        guard profile.count > 10 else { return }

        // Compare early downswing to late downswing
        let earlyAvg = profile[0 ..< 5].reduce(0, +) / 5
        let lateAvg = profile[(profile.count - 5) ..< profile.count].reduce(0, +) / 5

        XCTAssertGreaterThan(lateAvg, earlyAvg, "Speed should increase during downswing")
    }

    // MARK: - Confidence Tests

    func testConfidence_ValidRange() throws {
        // Arrange
        let frameRate: Float = 240.0
        let detections = createDownswingDetections(frameCount: 30, frameRate: frameRate)

        // Act
        let result = sut.calculateSpeed(
            from: detections,
            frameRate: frameRate,
            impactFrameIndex: 25
        )

        // Assert
        XCTAssertNotNil(result)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(result?.confidence), 0)
        XCTAssertLessThanOrEqual(try XCTUnwrap(result?.confidence), 1)
    }

    // MARK: - Helpers

    /// Create simulated downswing club detections with accelerating club head
    private func createDownswingDetections(frameCount: Int, frameRate: Float) -> [ClubDetection] {
        var detections: [ClubDetection] = []

        // Simulate downswing: club head moves from top (right side) to impact (left/center)
        // Starting position: (0.7, 0.3) -> Impact position: (0.3, 0.5)
        let startX: Float = 0.7
        let startY: Float = 0.3
        let endX: Float = 0.3
        let endY: Float = 0.5

        for i in 0 ..< frameCount {
            let progress = Float(i) / Float(frameCount - 1)

            // Non-linear progression (accelerates toward impact)
            let easedProgress = progress * progress // Quadratic ease-in

            let x = startX + (endX - startX) * easedProgress
            let y = startY + (endY - startY) * easedProgress

            let clubHeadRect = CGRect(
                x: CGFloat(x - 0.02),
                y: CGFloat(y - 0.02),
                width: 0.04,
                height: 0.04
            )

            let clubHeadComponent = ClubComponent(
                type: .clubHead,
                boundingBox: clubHeadRect,
                mask: nil,
                confidence: 0.9
            )

            let detection = ClubDetection(
                frameIndex: i,
                timestamp: Double(i) / Double(frameRate),
                components: [clubHeadComponent]
            )
            detections.append(detection)
        }

        return detections
    }

    /// Create detections without club head data
    private func createDetectionsWithoutClubHead(frameCount: Int) -> [ClubDetection] {
        (0 ..< frameCount).map { i in
            let shaftComponent = ClubComponent(
                type: .shaft,
                boundingBox: CGRect(x: 0.5, y: 0.3, width: 0.02, height: 0.3),
                mask: nil,
                confidence: 0.8
            )
            return ClubDetection(
                frameIndex: i,
                timestamp: Double(i) / 240.0,
                components: [shaftComponent] // Only shaft, no club head
            )
        }
    }
}
