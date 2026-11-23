// MARK: - iOS26CompatibilityTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Tests for iOS 26 platform capabilities and compatibility

@testable import FlushedGolfCore
import XCTest

final class iOS26CompatibilityTests: XCTestCase {
    // MARK: - Service Availability Tests

    @available(iOS 18, macOS 15, *)
    func testClubDetectionServiceCreation() {
        let service = YOLOClubDetectionService()
        XCTAssertNotNil(service)
        XCTAssertEqual(service.confidenceThreshold, 0.30)
    }

    @available(iOS 18, macOS 15, *)
    func testSwingPhaseServiceCreation() {
        let service = YOLOSwingPhaseService()
        XCTAssertNotNil(service)
        XCTAssertEqual(service.confidenceThreshold, 0.50)
    }

    @available(iOS 18, macOS 15, *)
    func testPose2DServiceCreation() {
        let service = VisionPose2DService()
        XCTAssertNotNil(service)
        XCTAssertEqual(service.modelType, .appleVision)
    }

    @available(iOS 18, macOS 15, *)
    func testCaptureServiceCreation() {
        let service = AVFoundationCaptureService()
        XCTAssertNotNil(service)
    }

    // MARK: - Test Video Infrastructure Tests

    func testTestVideoCatalogDirectory() throws {
        // Test that we can find the test videos directory
        let directory = TestVideoCatalog.testFootageDirectory

        if directory != nil {
            print("Test footage directory found: \(directory!.path)")
            XCTAssertTrue(try FileManager.default.fileExists(atPath: XCTUnwrap(directory?.path)))
        } else {
            print("Test footage directory not found - some tests will be skipped")
        }
    }

    func testDiscoverVideos() {
        let videos = TestVideoCatalog.discoverVideos()
        print("Discovered \(videos.count) test videos")

        for video in videos {
            print("  - \(video.lastPathComponent)")
        }
    }

    func testKnownVideoAccess() {
        if let url = TestVideoCatalog.url(for: .proTest) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            print("Pro test video found: \(url.lastPathComponent)")
        }

        if let url = TestVideoCatalog.url(for: .samTest) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            print("Sam test video found: \(url.lastPathComponent)")
        }
    }

    func testTestVideoLoaderDiagnostics() {
        TestVideoLoader.shared.printDiagnostics()
    }

    // MARK: - Conditional Compilation Tests

    func testIOS26ConditionalCode() {
        var executedModernPath = false
        var executedFallbackPath = false

        if #available(iOS 26, *) {
            executedModernPath = true
        } else {
            executedFallbackPath = true
        }

        // Exactly one path should execute
        XCTAssertNotEqual(executedModernPath, executedFallbackPath)
    }

    func testIOS17MinimumDeployment() {
        // Code that requires iOS 17 minimum
        if #available(iOS 17, *) {
            // This should always be true with our minimum deployment
            XCTAssertTrue(true)
        } else {
            XCTFail("iOS 17 should be available with minimum deployment target")
        }
    }
}
