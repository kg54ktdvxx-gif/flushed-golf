// MARK: - LiveClubFinderTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The club on a live camera frame, for the plane line a TV shows at address (`LiveClubFinder`).
// The camera's frames lie on their side; until 22 Nov 2026 the club was looked for on them as
// they lay, and the plane line was never set.

import AVFoundation
import CoreVideo
import os
import XCTest

@testable import FlushedGolfCore

final class LiveClubFinderTests: XCTestCase {
    // MARK: A detector that answers as told

    /// Says what it was asked, and answers with the detection it was given
    private final class ToldDetector: ClubDetectionService, @unchecked Sendable {
        let confidenceThreshold: Float = 0.2
        let answer: ClubDetection?
        let asked = OSAllocatedUnfairLock(initialState: [VideoOrientation]())

        init(answer: ClubDetection?) {
            self.answer = answer
        }

        func detectClub(
            in pixelBuffer: CVPixelBuffer, frameIndex: Int, timestamp: TimeInterval, displayOrientation: VideoOrientation
        ) async throws -> ClubDetection {
            asked.withLock { $0.append(displayOrientation) }
            guard let answer else { throw ClubDetectionError.invalidInput }
            return answer
        }

        func prewarm() async throws {}

        func detectClubs(in frames: [(SendablePixelBuffer, Int, TimeInterval)], displayOrientation: VideoOrientation) async throws -> [ClubDetection] {
            []
        }
    }

    private func club(headAt head: CGPoint?, sure confidence: Float) -> ClubDetection {
        var components = [ClubComponent(type: .grip, boundingBox: CGRect(x: 0.42, y: 0.48, width: 0.04, height: 0.02), mask: nil, confidence: 0.9)]
        if let head {
            components.append(ClubComponent(
                type: .clubHead, boundingBox: CGRect(x: head.x - 0.02, y: head.y - 0.01, width: 0.04, height: 0.02), mask: nil, confidence: confidence
            ))
        }
        return ClubDetection(frameIndex: 7, timestamp: 1.5, components: components)
    }

    private func anyFrame() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 36, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &buffer)
        return try XCTUnwrap(buffer)
    }

    // MARK: The rules

    /// The camera's frame lies on its side: a quarter turn stands it up, for the pose check
    /// (Vision's `.right`) and the club finder alike
    func testACameraFrameIsStoodUpright() {
        XCTAssertEqual(LiveClubFinder.cameraFrameOrientation, .landscapeRight)
        XCTAssertEqual(LiveClubFinder.cameraFrameOrientation.toCGImagePropertyOrientation, .right)
    }

    func testTheDetectorIsAskedToStandTheFrameUp() async throws {
        let detector = ToldDetector(answer: club(headAt: CGPoint(x: 0.86, y: 0.70), sure: 0.88))
        let reading = await LiveClubFinder.reading(of: try anyFrame(), frameIndex: 3, timestamp: 2.25, using: detector)
        XCTAssertEqual(detector.asked.withLock { $0 }, [.landscapeRight], "Asked as upright, the detector answers in the picture lying on its side")
        XCTAssertEqual(reading.frameIndex, 3)
        XCTAssertEqual(reading.timestamp, 2.25)
        let head = try XCTUnwrap(reading.head)
        XCTAssertEqual(head.x, 0.86, accuracy: 0.0001)
        XCTAssertEqual(head.y, 0.70, accuracy: 0.0001)
        XCTAssertEqual(reading.confidence, 0.88)
        // The stand-in frame is 64 by 36 as it lies: stood up, 36 wide and 64 high
        XCTAssertEqual(reading.aspect, 9.0 / 16.0, accuracy: 0.0001)
    }

    /// A head the detector half-believes in is not a head to hold a line by
    func testAHeadTheDetectorIsUnsureOfIsNotUsed() async throws {
        let unsure = await LiveClubFinder.reading(
            of: try anyFrame(), frameIndex: 1, timestamp: 0, using: ToldDetector(answer: club(headAt: CGPoint(x: 0.9, y: 0.45), sure: 0.45))
        )
        XCTAssertNil(unsure.head)
        XCTAssertEqual(unsure.confidence, 0)
        let sure = await LiveClubFinder.reading(
            of: try anyFrame(), frameIndex: 1, timestamp: 0, using: ToldDetector(answer: club(headAt: CGPoint(x: 0.9, y: 0.45), sure: 0.5))
        )
        XCTAssertNotNil(sure.head)
    }

    func testNoHeadAndAFailedLookBothReadAsNoHead() async throws {
        let none = await LiveClubFinder.reading(of: try anyFrame(), frameIndex: 4, timestamp: 0.5, using: ToldDetector(answer: club(headAt: nil, sure: 0)))
        XCTAssertEqual(none, LiveClubFinder.Reading(frameIndex: 4, timestamp: 0.5, head: nil, confidence: 0))
        let failed = await LiveClubFinder.reading(of: try anyFrame(), frameIndex: 5, timestamp: 0.6, using: ToldDetector(answer: nil))
        XCTAssertEqual(failed, LiveClubFinder.Reading(frameIndex: 5, timestamp: 0.6, head: nil, confidence: 0))
    }

    // MARK: On frames the phone filmed

    /// Frames of a clip the app filmed, read as they are stored: lying on their side, as the
    /// camera delivers them live. The golfer stands at address for the clip's first second, the
    /// club head on the floor at the picture's lower right (22 Nov 2026, at home; the clip is the
    /// owner's and stays outside git, so this runs only where it is).
    func testTheRestingHeadIsFoundWhereItLiesOnFramesFromThePhone() async throws {
        let clip = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TestResults/phone-2026-11-22-tv-session/Documents/auto_swing_1795330774.966401.mov")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: clip.path), "The clip of 22 Nov 2026 is not on this Mac")
        try XCTSkipUnless(YOLOPoseClubDetectionService.isKeypointModelAvailable, "The club model is not built")

        let asset = AVURLAsset(url: clip)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(videoTracks.first)
        let reader = try AVAssetReader(asset: asset)
        // No transform is applied: the frames come out as they were stored, in the pixel format
        // the app's camera delivers
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())

        let detector = YOLOPoseClubDetectionService()
        var index = 0
        var looked = 0
        while let sample = output.copyNextSampleBuffer(), index <= 200 {
            defer { index += 1 }
            guard index % 20 == 5, let frame = CMSampleBufferGetImageBuffer(sample) else { continue }
            XCTAssertGreaterThan(CVPixelBufferGetWidth(frame), CVPixelBufferGetHeight(frame), "The stored frame lies on its side")
            looked += 1

            let reading = await LiveClubFinder.reading(of: frame, frameIndex: index, timestamp: 0, using: detector)
            let head = try XCTUnwrap(reading.head, "No head on frame \(index)")
            // The analysis of the same clip has the resting head at (0.82 to 0.86, 0.70 to 0.73)
            XCTAssertEqual(head.x, 0.84, accuracy: 0.05, "frame \(index)")
            XCTAssertEqual(head.y, 0.715, accuracy: 0.04, "frame \(index)")

            // The fault: asked as upright, the detector puts the head near the picture's top,
            // above the hands, where no line can be taken from it
            let asLies = try await detector.detectClub(in: frame, frameIndex: index, timestamp: 0, displayOrientation: .portrait)
            if let wrong = asLies.clubHead {
                XCTAssertLessThan(wrong.boundingBox.midY, 0.3, "frame \(index)")
            }
        }
        XCTAssertGreaterThanOrEqual(looked, 8)
    }
}
