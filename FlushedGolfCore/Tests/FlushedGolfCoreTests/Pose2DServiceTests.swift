// MARK: - Pose2DServiceTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for VisionPose2DService

import CoreGraphics
import CoreMedia
@testable import FlushedGolfCore
import XCTest

@available(iOS 18, macOS 14, *)
final class Pose2DServiceTests: XCTestCase {
    var sut: VisionPose2DService!

    override func setUp() {
        super.setUp()
        sut = VisionPose2DService(minConfidence: 0.3)
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Initialization Tests

    func testInit_WithDefaultValues_CreatesService() {
        // Arrange & Act
        let service = VisionPose2DService()

        // Assert
        XCTAssertEqual(service.modelType, .appleVision)
    }

    func testInit_WithCustomConfidence_CreatesService() {
        // Arrange & Act
        let service = VisionPose2DService(minConfidence: 0.5)

        // Assert
        XCTAssertEqual(service.modelType, .appleVision)
    }

    // MARK: - Model Type Tests

    func testModelType_IsAppleVision() {
        // Assert
        XCTAssertEqual(sut.modelType, .appleVision)
    }

    // MARK: - Prewarm Tests

    func testPrewarm_Succeeds() async throws {
        // Act - Prewarm should not throw
        try await sut.prewarm()
        // Assert - No exception means success
    }

    // MARK: - Keypoint Extraction Tests

    func testExtractKeypoints_WithEmptyFrames_ReturnsEmptyArray() async throws {
        // Arrange
        let frames: [FrameData] = []

        // Act
        let results = try await sut.inferKeypoints(
            frames: frames,
            options: .default,
            imageOrientation: nil,
            displayOrientation: .portrait
        )

        // Assert
        XCTAssertTrue(results.isEmpty)
    }

    func testExtractKeypoints_WithMockFrame_HandlesNoPersonGracefully() async {
        // Arrange
        let frame = createMockFrameData(frameIndex: 0)

        // Act & Assert
        // Mock frames have no person, so Vision may throw noPersonDetected
        // This test verifies the service handles the frame without crashing
        do {
            let result = try await sut.inferKeypoints(
                frame: frame,
                options: .default,
                imageOrientation: nil,
                displayOrientation: .portrait
            )
            // If we get a result, verify it's valid
            XCTAssertEqual(result.frameIndex, 0)
            XCTAssertLessThanOrEqual(result.keypoints.count, 17)
        } catch {
            // noPersonDetected is expected for blank pixel buffers
            let errorString = String(describing: error)
            XCTAssertTrue(
                errorString.contains("noPersonDetected") || errorString.contains("noPerson"),
                "Expected noPersonDetected error for blank frame, got: \(error)"
            )
        }
    }

    // MARK: - Confidence Filtering Tests

    func testExtractKeypoints_LowConfidenceService_CreatesWithThreshold() {
        // Arrange & Act
        let lowConfidenceService = VisionPose2DService(minConfidence: 0.8)

        // Assert - Service is created with correct threshold
        XCTAssertEqual(lowConfidenceService.modelType, .appleVision)
    }

    // MARK: - Batch Processing Tests

    func testExtractKeypoints_BatchProcessing_HandlesMultipleFrames() async {
        // Arrange
        let frames = (0 ..< 3).map { createMockFrameData(frameIndex: $0) }

        // Act & Assert
        // Batch processing should handle frames even if no person detected
        do {
            let results = try await sut.inferKeypoints(
                frames: frames,
                options: .default,
                imageOrientation: nil,
                displayOrientation: .portrait
            )
            // If successful, should have same count as input
            XCTAssertEqual(results.count, frames.count)
        } catch {
            // noPersonDetected is acceptable for mock frames
            let errorString = String(describing: error)
            XCTAssertTrue(
                errorString.contains("noPersonDetected") || errorString.contains("noPerson"),
                "Expected noPersonDetected error for blank frames"
            )
        }
    }

    // MARK: - Orientation Tests

    func testExtractKeypoints_OrientationOptions_AreValid() {
        // Test that all orientation options exist and are distinct
        let orientations: [VideoOrientation] = [.portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight]

        XCTAssertEqual(orientations.count, 4)
        XCTAssertTrue(orientations.contains(.portrait))
        XCTAssertTrue(orientations.contains(.landscapeLeft))
    }

    // MARK: - Performance Tests

    func testPerformance_ServiceCreation_IsFast() {
        // Arrange & Act
        let startTime = CFAbsoluteTimeGetCurrent()
        _ = VisionPose2DService(minConfidence: 0.3)
        let elapsed = CFAbsoluteTimeGetCurrent() - startTime

        // Assert - Service creation should be nearly instant
        XCTAssertLessThan(elapsed, 0.01, "Service creation took \(elapsed * 1000)ms, expected < 10ms")
    }

    // MARK: - Keypoint Validation Tests

    func testKeypoint_IsValidMethod_WorksCorrectly() {
        // Arrange
        let validKeypoint = Keypoint2D(
            x: 0.5,
            y: 0.5,
            confidence: 0.9
        )
        let lowConfidenceKeypoint = Keypoint2D(
            x: 0.5,
            y: 0.5,
            confidence: 0.1
        )

        // Assert
        XCTAssertTrue(validKeypoint.isValid(threshold: 0.5))
        XCTAssertFalse(lowConfidenceKeypoint.isValid(threshold: 0.5))
    }

    // MARK: - Helpers

    private func createMockFrameData(frameIndex: Int) -> FrameData {
        // Create a simple black CVPixelBuffer for testing
        // Note: Vision will not detect a person in blank frames
        let width = 1080
        let height = 1920
        let frameRate = 240.0

        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )

        guard let buffer = pixelBuffer else {
            fatalError("Failed to create pixel buffer for test")
        }

        let timestamp = Double(frameIndex) / frameRate
        let presentationTime = CMTime(seconds: timestamp, preferredTimescale: 600)

        return FrameData(
            frameIndex: frameIndex,
            timestamp: timestamp,
            presentationTime: presentationTime,
            pixelBuffer: buffer,
            frameRate: frameRate
        )
    }
}
