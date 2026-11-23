// MARK: - TrackingInfrastructureTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Tests for tracking infrastructure: frame extraction, pose detection, club detection, phase detection

import AVFoundation
@testable import FlushedGolfCore
import XCTest

/// Tests for the tracking infrastructure that extracts and analyzes golf swings
@available(iOS 18, macOS 15, *)
final class TrackingInfrastructureTests: XCTestCase {
    var captureService: AVFoundationCaptureService!

    override func setUp() {
        super.setUp()
        captureService = AVFoundationCaptureService()
    }

    override func tearDown() {
        captureService = nil
        super.tearDown()
    }

    // MARK: - Video Discovery Tests

    func testVideoDiscovery() throws {
        TestVideoLoader.shared.printDiagnostics()

        // Test videos are gitignored; a fresh checkout has none. Skip rather than fail.
        guard TestFootage.any else {
            throw XCTSkip("No test videos available. \(TestFootage.enableHint)")
        }

        let videos = TestVideoCatalog.discoverVideos()
        print("\nDiscovered \(videos.count) test videos")

        XCTAssertGreaterThan(videos.count, 0, "Should discover at least one test video")
    }

    func testKnownVideoURLs() throws {
        guard TestFootage.hasAny(of: [.proTest, .samTest]) else {
            throw XCTSkip("Neither pro_test nor sam3_test video available. \(TestFootage.enableHint)")
        }

        // Test pro video
        if let proURL = TestVideoCatalog.url(for: .proTest) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: proURL.path))
            print("Pro test video: \(proURL.lastPathComponent)")
        }

        // Test sam video
        if let samURL = TestVideoCatalog.url(for: .samTest) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: samURL.path))
            print("Sam test video: \(samURL.lastPathComponent)")
        }
    }

    // MARK: - Video Info Tests

    func testGetVideoInfo() async throws {
        guard let videoURL = TestVideoCatalog.url(for: .proTest) else {
            throw XCTSkip("Pro test video not available")
        }

        let info = try await captureService.getVideoInfo(from: videoURL)

        print("Video info for \(info.url.lastPathComponent):")
        print("  Resolution: \(info.resolution)")
        print("  Frame rate: \(info.frameRate) fps")
        print("  Duration: \(String(format: "%.2f", info.duration))s")
        print("  Codec: \(info.codec)")
        print("  Portrait: \(info.isPortrait)")
        print("  Estimated frames: \(info.estimatedFrameCount)")

        XCTAssertGreaterThan(info.width, 0)
        XCTAssertGreaterThan(info.height, 0)
        XCTAssertGreaterThan(info.frameRate, 0)
        XCTAssertGreaterThan(info.duration, 0)
    }

    // MARK: - Frame Extraction Tests

    func testFrameExtraction() async throws {
        guard let videoURL = TestVideoCatalog.url(for: .proTest) else {
            throw XCTSkip("Pro test video not available")
        }

        let options = FrameExtractionOptions(
            targetFrameRate: 10.0, // Extract at 10 fps for faster testing
            maxFrames: 10
        )

        let frames = try await captureService.extractFrames(from: videoURL, options: options)

        print("Extracted \(frames.count) frames at 10 fps")

        XCTAssertGreaterThan(frames.count, 0, "Should extract at least one frame")
        XCTAssertLessThanOrEqual(frames.count, 10, "Should not exceed max frames")

        // Verify frame data
        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(frame.frameIndex, index)
            XCTAssertGreaterThan(frame.width, 0)
            XCTAssertGreaterThan(frame.height, 0)
            XCTAssertNotNil(frame.pixelBuffer)

            if index > 0 {
                XCTAssertGreaterThan(
                    frame.timestamp,
                    frames[index - 1].timestamp,
                    "Timestamps should be increasing"
                )
            }
        }

        if let firstFrame = frames.first {
            print("First frame: \(firstFrame.width)x\(firstFrame.height) @ \(firstFrame.timestamp)s")
        }
    }

    func testFrameExtractionPerformance() async throws {
        guard let videoURL = TestVideoCatalog.url(for: .proTest) else {
            throw XCTSkip("Pro test video not available")
        }

        // Extract at full rate
        let options = FrameExtractionOptions(
            targetFrameRate: nil, // Use video's native frame rate
            maxFrames: 50
        )

        let startTime = CFAbsoluteTimeGetCurrent()
        let frames = try await captureService.extractFrames(from: videoURL, options: options)
        let elapsed = CFAbsoluteTimeGetCurrent() - startTime

        print("Extracted \(frames.count) frames in \(String(format: "%.2f", elapsed))s")
        print("Average: \(String(format: "%.1f", elapsed / Double(frames.count) * 1000))ms per frame")

        XCTAssertGreaterThan(frames.count, 0)
    }

    // MARK: - Pose Detection Tests

    func testPoseDetectionServiceCreation() {
        let service = VisionPose2DService()
        XCTAssertEqual(service.modelType, .appleVision)
    }

    func testPoseDetectionOnFrames() async throws {
        guard let videoURL = TestVideoCatalog.url(for: .proTest) else {
            throw XCTSkip("Pro test video not available")
        }

        // Extract frames
        let extractOptions = FrameExtractionOptions(targetFrameRate: 10.0, maxFrames: 5)
        let frames = try await captureService.extractFrames(from: videoURL, options: extractOptions)

        guard !frames.isEmpty else {
            throw XCTSkip("No frames extracted")
        }

        // Run pose detection
        let poseService = VisionPose2DService()
        let poseOptions = PoseEstimationOptions(
            confidenceThreshold: 0.3,
            detectClub: false,
            maxPersons: 1
        )

        let keypoints = try await poseService.inferKeypoints(
            frames: frames,
            options: poseOptions,
            imageOrientation: nil,
            displayOrientation: VideoOrientation.portrait
        )

        print("Detected keypoints for \(keypoints.count) frames")

        XCTAssertEqual(keypoints.count, frames.count, "Should have keypoints for each frame")

        for (index, kp) in keypoints.enumerated() {
            // Should have 17 COCO keypoints
            XCTAssertEqual(kp.keypoints.count, 17, "Should have 17 keypoints")

            // Count valid keypoints
            let validCount = kp.keypoints.count(where: { $0.confidence > 0.3 })
            print("Frame \(index): \(validCount)/17 valid keypoints")

            // Should detect at least some keypoints (shoulders, hips are usually visible)
            XCTAssertGreaterThan(validCount, 3, "Should detect at least 4 keypoints in frame \(index)")
        }
    }

    // MARK: - Club Detection Tests

    func testClubDetectionServiceCreation() {
        let service = YOLOClubDetectionService()
        XCTAssertEqual(service.confidenceThreshold, 0.30)
    }

    // Note: Club detection requires the CoreML model to be loaded,
    // which may fail in test environment without proper bundle setup

    // MARK: - Phase Detection Tests

    func testSwingPhaseServiceCreation() {
        let service = YOLOSwingPhaseService()
        XCTAssertEqual(service.confidenceThreshold, 0.50)
    }

    func testSwingPhaseEnum() {
        // Test that all phases are accessible
        let phases = SwingPhase.allCases
        XCTAssertEqual(phases.count, 9, "Should have 9 swing phases (including background)")

        // Test phase properties
        XCTAssertTrue(SwingPhase.address.isKeyPhase)
        XCTAssertTrue(SwingPhase.top.isKeyPhase)
        XCTAssertTrue(SwingPhase.impact.isKeyPhase)
        XCTAssertTrue(SwingPhase.finish.isKeyPhase)

        XCTAssertTrue(SwingPhase.address.isBackswing)
        XCTAssertTrue(SwingPhase.top.isBackswing)
        XCTAssertTrue(SwingPhase.impact.isDownswing)
        XCTAssertFalse(SwingPhase.finish.isDownswing)
    }

    // MARK: - Integration Test

    func testFullTrackingPipeline() async throws {
        guard let videoURL = TestVideoCatalog.url(for: .proTest) else {
            throw XCTSkip("Pro test video not available")
        }

        print("\n=== Full Tracking Pipeline Test ===")

        // 1. Get video info
        let videoInfo = try await captureService.getVideoInfo(from: videoURL)
        print(
            "Video: \(videoInfo.resolution) @ \(videoInfo.frameRate)fps, \(String(format: "%.2f", videoInfo.duration))s"
        )

        // 2. Extract frames
        let extractOptions = FrameExtractionOptions(targetFrameRate: 10.0, maxFrames: 10)
        let frames = try await captureService.extractFrames(from: videoURL, options: extractOptions)
        print("Extracted: \(frames.count) frames")

        XCTAssertGreaterThan(frames.count, 0)

        // 3. Run pose detection
        let poseService = VisionPose2DService()
        let keypoints = try await poseService.inferKeypoints(
            frames: frames,
            displayOrientation: VideoOrientation.portrait
        )
        print("Pose detection: \(keypoints.count) frames processed")

        XCTAssertEqual(keypoints.count, frames.count)

        // 4. Verify results
        var totalValidKeypoints = 0
        for kp in keypoints {
            let validCount = kp.keypoints.count(where: { $0.confidence > 0.3 })
            totalValidKeypoints += validCount
        }
        let avgValidKeypoints = Double(totalValidKeypoints) / Double(keypoints.count)
        print("Average valid keypoints: \(String(format: "%.1f", avgValidKeypoints))/17")

        XCTAssertGreaterThan(avgValidKeypoints, 5, "Should detect significant keypoints")

        print("=== Pipeline Test Complete ===\n")
    }
}
