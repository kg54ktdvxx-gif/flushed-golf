// MARK: - SwingPhaseServiceTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for the SwingPhase types (the CNN phase model was removed on 23 Nov 2026)

import CoreGraphics
import CoreMedia
@testable import FlushedGolfCore
import XCTest

@available(iOS 18, macOS 14, *)
final class SwingPhaseServiceTests: XCTestCase {
    // MARK: - Phase Type Tests

    func testPhaseTypes_AddressPosition_ValidRange() {
        // Arrange
        let addressPhase = SwingPhase.address

        // Assert
        XCTAssertEqual(addressPhase.displayName, "Address")
        XCTAssertTrue(addressPhase.isKeyPhase)
        XCTAssertFalse(addressPhase.isDownswing)
    }

    func testPhaseTypes_ImpactPosition_ValidRange() {
        // Arrange
        let impactPhase = SwingPhase.impact

        // Assert
        XCTAssertEqual(impactPhase.displayName, "Impact")
        XCTAssertTrue(impactPhase.isKeyPhase)
        XCTAssertTrue(impactPhase.isDownswing)
    }

    func testPhaseTypes_TopOfBackswing_ValidRange() {
        // Arrange
        let topPhase = SwingPhase.top

        // Assert
        XCTAssertEqual(topPhase.displayName, "Top")
        XCTAssertTrue(topPhase.isKeyPhase)
        XCTAssertTrue(topPhase.isBackswing)
    }

    // MARK: - Phase Sequence Tests

    func testPhaseSequence_ValidSwing_ReturnsCorrectOrder() {
        // Arrange - Expected order for a valid swing
        let expectedOrder: [SwingPhase] = [
            .address, .toeUp, .midBackswing, .top,
            .midDownswing, .impact, .followThrough, .finish
        ]

        // Act & Assert - Each phase should allow transition to next
        for i in 0 ..< (expectedOrder.count - 1) {
            let current = expectedOrder[i]
            let next = expectedOrder[i + 1]

            XCTAssertTrue(
                current.validNextPhases.contains(next),
                "\(current) should be able to transition to \(next)"
            )
        }
    }

    func testPhaseSequence_InvalidSkip_NotAllowed() {
        // Arrange
        let addressPhase = SwingPhase.address
        let impactPhase = SwingPhase.impact

        // Assert - Can't skip directly from address to impact
        XCTAssertFalse(
            addressPhase.validNextPhases.contains(impactPhase),
            "Should not be able to skip from address to impact"
        )
    }

    // MARK: - Phase Timing Tests

    func testPhaseTimings_ProSwing_WithinExpectedRanges() {
        // Arrange - Pro swing reference timings
        // Backswing: ~0.8-1.0s
        // Downswing: ~0.25-0.35s
        let proBackswingDuration: ClosedRange<Double> = 0.7 ... 1.2
        let proDownswingDuration: ClosedRange<Double> = 0.2 ... 0.4

        let mockBackswingDuration = 0.84
        let mockDownswingDuration = 0.28

        // Assert
        XCTAssertTrue(proBackswingDuration.contains(mockBackswingDuration))
        XCTAssertTrue(proDownswingDuration.contains(mockDownswingDuration))
    }

    // MARK: - Key Phase Detection Tests

    func testKeyPhases_AreCorrectlyIdentified() {
        // Arrange
        let keyPhases = SwingPhase.allCases.filter(\.isKeyPhase)

        // Assert
        XCTAssertTrue(keyPhases.contains(.address))
        XCTAssertTrue(keyPhases.contains(.top))
        XCTAssertTrue(keyPhases.contains(.impact))
        XCTAssertTrue(keyPhases.contains(.finish))
        XCTAssertEqual(keyPhases.count, 4)
    }

    // MARK: - Backswing vs Downswing Tests

    func testBackswingPhases_CorrectlyIdentified() {
        // Arrange
        let backswingPhases = SwingPhase.allCases.filter(\.isBackswing)

        // Assert
        XCTAssertTrue(backswingPhases.contains(.address))
        XCTAssertTrue(backswingPhases.contains(.toeUp))
        XCTAssertTrue(backswingPhases.contains(.midBackswing))
        XCTAssertTrue(backswingPhases.contains(.top))
    }

    func testDownswingPhases_CorrectlyIdentified() {
        // Arrange
        let downswingPhases = SwingPhase.allCases.filter(\.isDownswing)

        // Assert
        XCTAssertTrue(downswingPhases.contains(.midDownswing))
        XCTAssertTrue(downswingPhases.contains(.impact))
    }

    // MARK: - Phase Transition Tests

    func testPhaseTransition_AddressToToeUp_IsValid() {
        XCTAssertTrue(SwingPhase.address.canTransition(to: .toeUp))
    }

    func testPhaseTransition_TopToMidDownswing_IsValid() {
        XCTAssertTrue(SwingPhase.top.canTransition(to: .midDownswing))
    }

    func testPhaseTransition_ImpactToFollowThrough_IsValid() {
        XCTAssertTrue(SwingPhase.impact.canTransition(to: .followThrough))
    }

    func testPhaseTransition_FinishToBackground_IsValid() {
        XCTAssertTrue(SwingPhase.finish.canTransition(to: .background))
    }

    // MARK: - SwingPhaseDetection Tests

    func testSwingPhaseDetection_Creation() {
        // Arrange & Act
        let detection = SwingPhaseDetection(
            frameIndex: 42,
            timestamp: 0.175,
            phase: .impact,
            confidence: 0.95,
            boundingBox: nil,
            allConfidences: [.impact: 0.95]
        )

        // Assert
        XCTAssertEqual(detection.frameIndex, 42)
        XCTAssertEqual(detection.timestamp, 0.175, accuracy: 0.001)
        XCTAssertEqual(detection.phase, .impact)
        XCTAssertEqual(detection.confidence, 0.95, accuracy: 0.01)
    }

    // MARK: - Helpers

    private func createMockPixelBuffer(frameIndex: Int) -> (CVPixelBuffer, Int, TimeInterval) {
        let width = 160 // CNN model input size
        let height = 160
        let frameRate = 240.0

        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ]
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )

        guard let buffer = pixelBuffer else {
            fatalError("Failed to create pixel buffer for test")
        }

        let timestamp = Double(frameIndex) / frameRate

        return (buffer, frameIndex, timestamp)
    }
}
