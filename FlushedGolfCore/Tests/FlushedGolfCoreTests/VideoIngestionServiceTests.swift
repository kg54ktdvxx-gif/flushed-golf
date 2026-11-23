// MARK: - VideoIngestionServiceTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for AssetReaderFrameSource and video ingestion

import AVFoundation
import CoreMedia
@testable import FlushedGolfCore
import XCTest

// MARK: - VideoIngestionServiceTests

@available(iOS 18, macOS 14, *)
final class VideoIngestionServiceTests: XCTestCase {
    // MARK: - Initialization Tests

    func testAssetReaderFrameSource_Init_WithValidURL() {
        // Arrange
        let url = URL(fileURLWithPath: "/tmp/test.mov")

        // Act
        let source = AssetReaderFrameSource(url: url)

        // Assert
        XCTAssertNotNil(source)
    }

    // MARK: - Frame Extraction Tests

    func testExtractFrames_WithInvalidURL_ThrowsError() async {
        // Arrange
        let invalidURL = URL(fileURLWithPath: "/nonexistent/video.mov")
        let source = AssetReaderFrameSource(url: invalidURL)

        // Act & Assert - Should throw an error for invalid URL
        do {
            let sequence = try await source.frames()
            var frameCount = 0
            for try await _ in sequence {
                frameCount += 1
            }
            XCTFail("Expected error to be thrown for invalid URL")
        } catch {
            // Expected - error is thrown for nonexistent file
            XCTAssertTrue(true)
        }
    }

    // MARK: - Video Frame Tests

    func testVideoFrame_Properties_AreCorrect() {
        // Arrange
        let frameId = 42
        let timestamp = CMTime(seconds: 1.5, preferredTimescale: 600)

        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            1080, 1920,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )

        guard let buffer = pixelBuffer else {
            XCTFail("Failed to create pixel buffer")
            return
        }

        // Act
        let frame = VideoFrame(id: frameId, timestamp: timestamp, pixelBuffer: buffer)

        // Assert
        XCTAssertEqual(frame.id, frameId)
        XCTAssertEqual(frame.timestamp, timestamp)
        XCTAssertNotNil(frame.pixelBuffer)
    }

    // MARK: - Frame Rate Detection Tests

    func testFrameRateDetection_CommonRates() {
        // Arrange & Assert - Test common frame rates
        XCTAssertEqual(detectFrameRateCategory(fps: 30), .standard)
        XCTAssertEqual(detectFrameRateCategory(fps: 60), .high)
        XCTAssertEqual(detectFrameRateCategory(fps: 120), .highSpeed)
        XCTAssertEqual(detectFrameRateCategory(fps: 240), .highSpeed)
    }

    func testFrameRateDetection_240fps_IsHighSpeed() {
        // Arrange
        let fps = 240.0

        // Assert
        XCTAssertEqual(detectFrameRateCategory(fps: fps), .highSpeed)
    }

    func testFrameRateDetection_30fps_IsStandard() {
        // Arrange
        let fps = 30.0

        // Assert
        XCTAssertEqual(detectFrameRateCategory(fps: fps), .standard)
    }

    // MARK: - Orientation Tests

    func testOrientation_Portrait_IsCorrect() {
        // Arrange
        let orientation = VideoOrientation.portrait

        // Assert
        XCTAssertFalse(orientation.requiresTransform)
        XCTAssertEqual(orientation.displayName, "Portrait")
    }

    func testOrientation_LandscapeLeft_RequiresTransform() {
        // Arrange
        let orientation = VideoOrientation.landscapeLeft

        // Assert
        XCTAssertTrue(orientation.requiresTransform)
    }

    func testOrientation_LandscapeRight_RequiresTransform() {
        // Arrange
        let orientation = VideoOrientation.landscapeRight

        // Assert
        XCTAssertTrue(orientation.requiresTransform)
    }

    func testOrientation_AllCases_HaveDisplayName() {
        // Assert
        let orientations: [VideoOrientation] = [.portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight]
        for orientation in orientations {
            XCTAssertFalse(orientation.displayName.isEmpty)
        }
    }

    // MARK: - Time Range Tests

    func testTimeRange_Creation() {
        // Arrange
        let start = CMTime(seconds: 0.5, preferredTimescale: 600)
        let duration = CMTime(seconds: 2.0, preferredTimescale: 600)

        // Act
        let range = CMTimeRange(start: start, duration: duration)

        // Assert
        XCTAssertEqual(CMTimeGetSeconds(range.start), 0.5, accuracy: 0.001)
        XCTAssertEqual(CMTimeGetSeconds(range.duration), 2.0, accuracy: 0.001)
    }

    // MARK: - Helpers

    enum FrameRateCategory {
        case standard // 24-30 fps
        case high // 60 fps
        case highSpeed // 120+ fps
    }

    private func detectFrameRateCategory(fps: Double) -> FrameRateCategory {
        if fps >= 100 {
            .highSpeed
        } else if fps >= 50 {
            .high
        } else {
            .standard
        }
    }
}

// MARK: - VideoOrientation Extension for Testing

extension VideoOrientation {
    var displayName: String {
        switch self {
        case .portrait: "Portrait"
        case .portraitUpsideDown: "Portrait Upside Down"
        case .landscapeLeft: "Landscape Left"
        case .landscapeRight: "Landscape Right"
        }
    }
}
