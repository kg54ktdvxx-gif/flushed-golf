// MARK: - CameraViewDetectorTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for CameraViewDetector — validates camera view classification
// using synthetic keypoints representing clear face-on and DTL configurations.

@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - CameraViewDetectorTests

struct CameraViewDetectorTests {
    let detector = CameraViewDetector()

    // MARK: - Face-On Detection

    @Test
    func `Clear face-on pose: wide shoulders, ears visible, knees spread → .faceOn`() {
        let frames = (0 ..< 10).map { Self.makeFaceOnFrame(index: $0) }
        let result = detector.detectView(from: frames)

        #expect(
            result.view == .faceOn,
            "Expected .faceOn, got \(result.view.rawValue) (dtl=\(result.dtlScore), fo=\(result.faceOnScore))"
        )
        #expect(result.confidence > 0.6, "Confidence should be >0.6, got \(result.confidence)")
        #expect(result.faceOnScore > result.dtlScore, "faceOnScore should exceed dtlScore")
    }

    @Test
    func `Face-on with distant golfer (small body in frame) → still .faceOn`() {
        // Golfer occupies ~30% of frame width — absolute thresholds would fail
        let frames = (0 ..< 10).map { Self.makeDistantFaceOnFrame(index: $0) }
        let result = detector.detectView(from: frames)

        #expect(
            result.view == .faceOn,
            "Distant face-on should still classify correctly, got \(result.view.rawValue) (dtl=\(result.dtlScore), fo=\(result.faceOnScore))"
        )
    }

    // MARK: - DTL Detection

    @Test
    func `Clear DTL pose: narrow shoulders, one ear, knees overlapping → .downTheLine`() {
        let frames = (0 ..< 10).map { Self.makeDTLFrame(index: $0) }
        let result = detector.detectView(from: frames)

        #expect(
            result.view == .downTheLine,
            "Expected .downTheLine, got \(result.view.rawValue) (dtl=\(result.dtlScore), fo=\(result.faceOnScore))"
        )
        #expect(result.confidence > 0.6, "Confidence should be >0.6, got \(result.confidence)")
        #expect(result.dtlScore > result.faceOnScore, "dtlScore should exceed faceOnScore")
    }

    // MARK: - Edge Cases

    @Test
    func `Too few frames (<5) → .unknown`() {
        let frames = (0 ..< 3).map { Self.makeFaceOnFrame(index: $0) }
        let result = detector.detectView(from: frames)

        #expect(result.view == .unknown)
        #expect(result.confidence == 0)
    }

    @Test
    func `Low confidence keypoints → .unknown (all frames skipped)`() {
        let frames = (0 ..< 10).map { Self.makeLowConfidenceFrame(index: $0) }
        let result = detector.detectView(from: frames)

        #expect(result.view == .unknown)
    }

    @Test
    func `Ambiguous pose → defaults to .faceOn (safer default)`() {
        let frames = (0 ..< 10).map { Self.makeAmbiguousFrame(index: $0) }
        let result = detector.detectView(from: frames)

        // Ambiguous should default to face-on (fewer aggressive overrides than DTL)
        #expect(
            result.view == .faceOn,
            "Ambiguous should default to .faceOn, got \(result.view.rawValue)"
        )
    }

    // MARK: - Helpers

    /// Face-on: wide shoulders, both ears visible and separated, knees spread
    private static func makeFaceOnFrame(index: Int) -> FrameKeypoints {
        let keypoints: [Keypoint2D] = [
            Keypoint2D(x: 0.50, y: 0.10, confidence: 0.9), // 0: nose
            Keypoint2D(x: 0.47, y: 0.08, confidence: 0.9), // 1: left eye
            Keypoint2D(x: 0.53, y: 0.08, confidence: 0.9), // 2: right eye
            Keypoint2D(x: 0.43, y: 0.10, confidence: 0.9), // 3: left ear
            Keypoint2D(x: 0.57, y: 0.10, confidence: 0.9), // 4: right ear (separated)
            Keypoint2D(x: 0.38, y: 0.25, confidence: 0.9), // 5: left shoulder
            Keypoint2D(x: 0.62, y: 0.25, confidence: 0.9), // 6: right shoulder (wide)
            Keypoint2D(x: 0.33, y: 0.40, confidence: 0.9), // 7: left elbow
            Keypoint2D(x: 0.67, y: 0.40, confidence: 0.9), // 8: right elbow
            Keypoint2D(x: 0.30, y: 0.50, confidence: 0.9), // 9: left wrist
            Keypoint2D(x: 0.70, y: 0.50, confidence: 0.9), // 10: right wrist
            Keypoint2D(x: 0.42, y: 0.55, confidence: 0.9), // 11: left hip
            Keypoint2D(x: 0.58, y: 0.55, confidence: 0.9), // 12: right hip
            Keypoint2D(x: 0.40, y: 0.72, confidence: 0.9), // 13: left knee
            Keypoint2D(x: 0.60, y: 0.72, confidence: 0.9), // 14: right knee (spread)
            Keypoint2D(x: 0.39, y: 0.90, confidence: 0.9), // 15: left ankle
            Keypoint2D(x: 0.61, y: 0.90, confidence: 0.9), // 16: right ankle
        ]
        return makeFrame(keypoints: keypoints, index: index)
    }

    /// Face-on but golfer is far from camera (body takes up ~30% of frame)
    /// Absolute shoulder width ~0.12 — would fool the old detector
    private static func makeDistantFaceOnFrame(index: Int) -> FrameKeypoints {
        let cx: Float = 0.50
        let scale: Float = 0.5 // Half the size of a normal close-up

        let keypoints: [Keypoint2D] = [
            Keypoint2D(x: cx, y: 0.30, confidence: 0.8), // 0: nose
            Keypoint2D(x: cx - 0.015 * scale, y: 0.29, confidence: 0.7), // 1: left eye
            Keypoint2D(x: cx + 0.015 * scale, y: 0.29, confidence: 0.7), // 2: right eye
            Keypoint2D(x: cx - 0.07 * scale, y: 0.30, confidence: 0.7), // 3: left ear
            Keypoint2D(x: cx + 0.07 * scale, y: 0.30, confidence: 0.7), // 4: right ear
            Keypoint2D(x: cx - 0.12 * scale, y: 0.38, confidence: 0.9), // 5: left shoulder
            Keypoint2D(x: cx + 0.12 * scale, y: 0.38, confidence: 0.9), // 6: right shoulder
            Keypoint2D(x: cx - 0.15 * scale, y: 0.48, confidence: 0.8), // 7: left elbow
            Keypoint2D(x: cx + 0.15 * scale, y: 0.48, confidence: 0.8), // 8: right elbow
            Keypoint2D(x: cx - 0.18 * scale, y: 0.55, confidence: 0.8), // 9: left wrist
            Keypoint2D(x: cx + 0.18 * scale, y: 0.55, confidence: 0.8), // 10: right wrist
            Keypoint2D(x: cx - 0.08 * scale, y: 0.58, confidence: 0.9), // 11: left hip
            Keypoint2D(x: cx + 0.08 * scale, y: 0.58, confidence: 0.9), // 12: right hip
            Keypoint2D(x: cx - 0.10 * scale, y: 0.72, confidence: 0.8), // 13: left knee
            Keypoint2D(x: cx + 0.10 * scale, y: 0.72, confidence: 0.8), // 14: right knee
            Keypoint2D(x: cx - 0.10 * scale, y: 0.85, confidence: 0.8), // 15: left ankle
            Keypoint2D(x: cx + 0.10 * scale, y: 0.85, confidence: 0.8), // 16: right ankle
        ]
        return makeFrame(keypoints: keypoints, index: index)
    }

    /// DTL: narrow shoulders (edge-on), one ear occluded, knees overlapping
    private static func makeDTLFrame(index: Int) -> FrameKeypoints {
        let keypoints: [Keypoint2D] = [
            Keypoint2D(x: 0.50, y: 0.10, confidence: 0.9), // 0: nose
            Keypoint2D(x: 0.49, y: 0.08, confidence: 0.8), // 1: left eye
            Keypoint2D(x: 0.51, y: 0.08, confidence: 0.8), // 2: right eye
            Keypoint2D(x: 0.48, y: 0.10, confidence: 0.8), // 3: left ear (visible)
            Keypoint2D(x: 0.50, y: 0.10, confidence: 0.15), // 4: right ear (occluded — low conf)
            Keypoint2D(x: 0.47, y: 0.25, confidence: 0.9), // 5: left shoulder (narrow)
            Keypoint2D(x: 0.53, y: 0.25, confidence: 0.9), // 6: right shoulder
            Keypoint2D(x: 0.45, y: 0.40, confidence: 0.8), // 7: left elbow
            Keypoint2D(x: 0.55, y: 0.40, confidence: 0.8), // 8: right elbow
            Keypoint2D(x: 0.44, y: 0.50, confidence: 0.8), // 9: left wrist
            Keypoint2D(x: 0.56, y: 0.50, confidence: 0.8), // 10: right wrist
            Keypoint2D(x: 0.48, y: 0.55, confidence: 0.9), // 11: left hip (narrow)
            Keypoint2D(x: 0.52, y: 0.55, confidence: 0.9), // 12: right hip
            Keypoint2D(x: 0.49, y: 0.72, confidence: 0.8), // 13: left knee (overlapping)
            Keypoint2D(x: 0.51, y: 0.72, confidence: 0.8), // 14: right knee
            Keypoint2D(x: 0.49, y: 0.90, confidence: 0.8), // 15: left ankle
            Keypoint2D(x: 0.51, y: 0.90, confidence: 0.8), // 16: right ankle
        ]
        return makeFrame(keypoints: keypoints, index: index)
    }

    /// Low confidence on all keypoints — should be skipped
    private static func makeLowConfidenceFrame(index: Int) -> FrameKeypoints {
        let keypoints = (0 ..< 17).map { _ in
            Keypoint2D(x: 0.5, y: 0.5, confidence: 0.1)
        }
        return makeFrame(keypoints: keypoints, index: index)
    }

    /// Ambiguous: conflicting signals — narrow-ish shoulders (DTL-like) but ears visible (face-on-like)
    /// The conflicting features should result in close scores → ambiguous default to face-on
    private static func makeAmbiguousFrame(index: Int) -> FrameKeypoints {
        let keypoints: [Keypoint2D] = [
            Keypoint2D(x: 0.50, y: 0.10, confidence: 0.9), // 0: nose
            Keypoint2D(x: 0.49, y: 0.08, confidence: 0.8), // 1: left eye
            Keypoint2D(x: 0.51, y: 0.08, confidence: 0.8), // 2: right eye
            Keypoint2D(x: 0.44, y: 0.10, confidence: 0.7), // 3: left ear (visible)
            Keypoint2D(x: 0.56, y: 0.10, confidence: 0.7), // 4: right ear (visible — face-on signal)
            Keypoint2D(x: 0.46, y: 0.25, confidence: 0.9), // 5: left shoulder (narrow — DTL signal)
            Keypoint2D(x: 0.54, y: 0.25, confidence: 0.9), // 6: right shoulder
            Keypoint2D(x: 0.44, y: 0.40, confidence: 0.8), // 7: left elbow
            Keypoint2D(x: 0.56, y: 0.40, confidence: 0.8), // 8: right elbow
            Keypoint2D(x: 0.42, y: 0.50, confidence: 0.8), // 9: left wrist
            Keypoint2D(x: 0.58, y: 0.50, confidence: 0.8), // 10: right wrist
            Keypoint2D(x: 0.47, y: 0.55, confidence: 0.9), // 11: left hip (narrow)
            Keypoint2D(x: 0.53, y: 0.55, confidence: 0.9), // 12: right hip
            Keypoint2D(x: 0.44, y: 0.72, confidence: 0.8), // 13: left knee (moderate spread)
            Keypoint2D(x: 0.56, y: 0.72, confidence: 0.8), // 14: right knee
            Keypoint2D(x: 0.44, y: 0.90, confidence: 0.8), // 15: left ankle
            Keypoint2D(x: 0.56, y: 0.90, confidence: 0.8), // 16: right ankle
        ]
        return makeFrame(keypoints: keypoints, index: index)
    }

    private static func makeFrame(keypoints: [Keypoint2D], index: Int) -> FrameKeypoints {
        FrameKeypoints(
            frameId: UUID(),
            frameIndex: index,
            timestamp: TimeInterval(index) / 30.0,
            keypoints: keypoints,
            boundingBox: NormalizedRect(x: 0.2, y: 0.0, width: 0.6, height: 1.0)
        )
    }
}
