// MARK: - ClubTrackingTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for club tracking utilities

import CoreGraphics
@testable import FlushedGolfCore
import XCTest

@available(iOS 18, macOS 15, *)
final class ClubTrackingTests: XCTestCase {
    // MARK: - ClubHeadTracker Tests

    @MainActor
    func testClubHeadTrackerDefaultInitialization() {
        let tracker = ClubHeadTracker()
        XCTAssertNotNil(tracker)
    }

    /// Note: ClubHeadTracker no longer accepts configuration parameters in init()
    /// These tests have been removed as the API changed
    @MainActor
    func testClubHeadTrackerMultipleInstances() {
        let tracker1 = ClubHeadTracker()
        let tracker2 = ClubHeadTracker()
        XCTAssertNotNil(tracker1)
        XCTAssertNotNil(tracker2)
    }

    // MARK: - ClubDetection Tests

    func testClubDetectionCreation() {
        let detection = ClubDetection(
            frameIndex: 5,
            timestamp: 0.5,
            components: []
        )

        XCTAssertEqual(detection.frameIndex, 5)
        XCTAssertEqual(detection.timestamp, 0.5, accuracy: 0.001)
        XCTAssertTrue(detection.components.isEmpty)
    }

    func testClubDetectionWithComponents() {
        let clubHead = ClubComponent(
            type: .clubHead,
            boundingBox: CGRect(x: 0.3, y: 0.3, width: 0.1, height: 0.1),
            mask: nil,
            confidence: 0.9
        )

        let shaft = ClubComponent(
            type: .shaft,
            boundingBox: CGRect(x: 0.35, y: 0.2, width: 0.05, height: 0.3),
            mask: nil,
            confidence: 0.85
        )

        let detection = ClubDetection(
            frameIndex: 0,
            timestamp: 0,
            components: [clubHead, shaft]
        )

        XCTAssertEqual(detection.components.count, 2)
    }

    // MARK: - ClubComponent Tests

    func testClubComponentCreation() {
        let component = ClubComponent(
            type: .clubHead,
            boundingBox: CGRect(x: 0.2, y: 0.3, width: 0.1, height: 0.1),
            mask: nil,
            confidence: 0.85
        )

        XCTAssertEqual(component.type, .clubHead)
        XCTAssertEqual(component.confidence, 0.85, accuracy: 0.001)
        XCTAssertNil(component.mask)
    }

    func testClubComponentTypes() {
        let types: [ClubComponentType] = [.clubHead, .shaft, .grip]

        for type in types {
            let component = ClubComponent(
                type: type,
                boundingBox: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1),
                mask: nil,
                confidence: 0.8
            )
            XCTAssertEqual(component.type, type)
        }
    }

    func testClubComponentDisplayName() {
        XCTAssertFalse(ClubComponentType.clubHead.displayName.isEmpty)
        XCTAssertFalse(ClubComponentType.shaft.displayName.isEmpty)
        XCTAssertFalse(ClubComponentType.grip.displayName.isEmpty)
    }

    // MARK: - ClubDetection Accessors Tests

    func testClubDetectionClubHeadAccessor() {
        let clubHead = ClubComponent(
            type: .clubHead,
            boundingBox: CGRect(x: 0.3, y: 0.3, width: 0.1, height: 0.1),
            mask: nil,
            confidence: 0.9
        )

        let detection = ClubDetection(
            frameIndex: 0,
            timestamp: 0,
            components: [clubHead]
        )

        XCTAssertNotNil(detection.clubHead)
        XCTAssertEqual(detection.clubHead?.type, .clubHead)
    }

    func testClubDetectionShaftAccessor() {
        let shaft = ClubComponent(
            type: .shaft,
            boundingBox: CGRect(x: 0.3, y: 0.2, width: 0.05, height: 0.3),
            mask: nil,
            confidence: 0.8
        )

        let detection = ClubDetection(
            frameIndex: 0,
            timestamp: 0,
            components: [shaft]
        )

        XCTAssertNotNil(detection.shaft)
        XCTAssertEqual(detection.shaft?.type, .shaft)
    }

    func testClubDetectionGripAccessor() {
        let grip = ClubComponent(
            type: .grip,
            boundingBox: CGRect(x: 0.5, y: 0.4, width: 0.05, height: 0.1),
            mask: nil,
            confidence: 0.85
        )

        let detection = ClubDetection(
            frameIndex: 0,
            timestamp: 0,
            components: [grip]
        )

        XCTAssertNotNil(detection.grip)
        XCTAssertEqual(detection.grip?.type, .grip)
    }

    func testClubDetectionMissingAccessors() {
        let detection = ClubDetection(
            frameIndex: 0,
            timestamp: 0,
            components: []
        )

        XCTAssertNil(detection.clubHead)
        XCTAssertNil(detection.shaft)
        XCTAssertNil(detection.grip)
    }

    // MARK: - Bounding Box Tests

    func testBoundingBoxNormalized() {
        let component = ClubComponent(
            type: .clubHead,
            boundingBox: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0),
            mask: nil,
            confidence: 0.9
        )

        XCTAssertEqual(component.boundingBox.minX, 0.0)
        XCTAssertEqual(component.boundingBox.maxX, 1.0)
        XCTAssertEqual(component.boundingBox.minY, 0.0)
        XCTAssertEqual(component.boundingBox.maxY, 1.0)
    }

    func testBoundingBoxCenter() {
        let component = ClubComponent(
            type: .clubHead,
            boundingBox: CGRect(x: 0.2, y: 0.3, width: 0.2, height: 0.2),
            mask: nil,
            confidence: 0.9
        )

        XCTAssertEqual(component.boundingBox.midX, 0.3, accuracy: 0.001)
        XCTAssertEqual(component.boundingBox.midY, 0.4, accuracy: 0.001)
    }

    // MARK: - Confidence Tests

    func testLowConfidenceComponent() {
        let component = ClubComponent(
            type: .clubHead,
            boundingBox: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1),
            mask: nil,
            confidence: 0.1
        )

        XCTAssertEqual(component.confidence, 0.1, accuracy: 0.001)
    }

    func testHighConfidenceComponent() {
        let component = ClubComponent(
            type: .clubHead,
            boundingBox: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1),
            mask: nil,
            confidence: 0.99
        )

        XCTAssertEqual(component.confidence, 0.99, accuracy: 0.001)
    }
}
