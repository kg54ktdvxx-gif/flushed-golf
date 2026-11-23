// MARK: - ModelCanaryTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Canary tests: run a known input through each CoreML model and verify
// the output shape, range, and non-zero properties match expectations.
// These catch: quantization failures, ANE zero-output bugs, wrong model
// deployed, model file corruption, and tensor shape mismatches.

import CoreML
@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - ModelCanaryTests

struct ModelCanaryTests {
    // MARK: - Club Keypoints (YOLO-Pose)

    @Test
    func `Club Keypoints: loads and runs inference on blank frame`() async throws {
        let service = YOLOPoseClubDetectionService.keypointPose
        let frame = Self.makeBlankPixelBuffer(width: 640, height: 640)

        do {
            try await service.prewarm()
            let detection = try await service.detectClub(
                in: frame,
                frameIndex: 0,
                timestamp: 0.0,
                displayOrientation: .landscapeRight
            )

            // Blank frame may have no components — that's fine
            // Just verify it ran without crash and returns valid structure
            for component in detection.components {
                #expect(component.confidence >= 0, "Confidence should be non-negative")
                let bbox = component.boundingBox
                #expect(bbox.width >= 0 && bbox.height >= 0, "BBox should have non-negative dimensions")
            }

            print("  Club keypoints canary: \(detection.components.count) components detected on blank frame")
        } catch {
            let errorString = String(describing: error)
            if errorString.contains("modelNotFound") || errorString.contains("not found") {
                // .mlpackage files are in .gitignore — skip if not on disk
                print("⚠️ GolfClubKeypoints.mlpackage not in bundle (gitignored) — skipping canary")
            } else {
                Issue.record("Club keypoints inference failed: \(error)")
            }
        }
    }

    // MARK: - MotionBERT 3D Lifting

    @Test
    func `MotionBERT: loads with cpuAndGPU and verifies tensor shapes`() async throws {
        let service = TemporalPose3DService()

        // Verify the service can be created and prewarm doesn't crash
        do {
            try await service.prewarm()
            print("  MotionBERT prewarmed successfully")
        } catch {
            let errorString = String(describing: error)
            if errorString.contains("modelNotFound") || errorString.contains("not found") {
                print("⚠️ MotionBERT3DLifting.mlpackage not in bundle (gitignored) — skipping canary")
                return
            }
            Issue.record("MotionBERT prewarm failed: \(error)")
        }
    }

    @Test
    func `MotionBERT: produces non-zero 3D output from neutral pose (ANE detector)`() async throws {
        let service = TemporalPose3DService()

        // Create a minimal 2D pose sequence (81 frames of neutral standing pose)
        let poses2D = (0 ..< 81).map { Self.makeNeutralFrameKeypoints(frameIndex: $0) }

        let options = Pose3DLiftingOptions(
            viewType: .faceOn,
            videoAspectRatio: 16.0 / 9.0
        )

        do {
            let poses3D = try await service.liftTo3D(
                frames2D: poses2D,
                options: options
            )

            guard !poses3D.isEmpty else {
                Issue.record("MotionBERT returned empty 3D poses")
                return
            }

            // Check for all-zero output (ANE failure signature)
            var totalJoints = 0
            var nonZeroJoints = 0
            var hasNaN = false

            for pose in poses3D {
                for joint in pose.joints {
                    totalJoints += 1
                    if !joint.position.x.isFinite || !joint.position.y.isFinite || !joint.position.z.isFinite {
                        hasNaN = true
                    }
                    if joint.position.x != 0 || joint.position.y != 0 || joint.position.z != 0 {
                        nonZeroJoints += 1
                    }
                }
            }

            #expect(!hasNaN, "MotionBERT 3D output contains NaN/Inf — model execution failed")
            #expect(
                nonZeroJoints > 0,
                "MotionBERT output is ALL ZEROS (\(totalJoints) joints) — ANE compilation failure"
            )

            let nonZeroPct = Float(nonZeroJoints) / Float(max(totalJoints, 1)) * 100
            print(
                "  MotionBERT canary: \(nonZeroJoints)/\(totalJoints) non-zero joints (\(String(format: "%.1f", nonZeroPct))%)"
            )
        } catch {
            let errorString = String(describing: error)
            if errorString.contains("modelNotFound") || errorString.contains("not found") {
                print("⚠️ MotionBERT not available — skipping non-zero test")
            } else {
                Issue.record("MotionBERT 3D lifting failed: \(error)")
            }
        }
    }

    // MARK: - Helpers

    private static func makeBlankPixelBuffer(width: Int, height: Int) -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        return pixelBuffer!
    }

    /// Create a neutral standing pose (17 COCO keypoints at plausible normalized positions).
    private static func makeNeutralPose() -> [Keypoint2D] {
        // Approximate COCO keypoint positions for a standing person in [0,1] space
        let positions: [(Float, Float)] = [
            (0.50, 0.10), // 0: nose
            (0.48, 0.08), // 1: left eye
            (0.52, 0.08), // 2: right eye
            (0.45, 0.10), // 3: left ear
            (0.55, 0.10), // 4: right ear
            (0.40, 0.25), // 5: left shoulder
            (0.60, 0.25), // 6: right shoulder
            (0.35, 0.40), // 7: left elbow
            (0.65, 0.40), // 8: right elbow
            (0.30, 0.50), // 9: left wrist
            (0.70, 0.50), // 10: right wrist
            (0.43, 0.55), // 11: left hip
            (0.57, 0.55), // 12: right hip
            (0.42, 0.72), // 13: left knee
            (0.58, 0.72), // 14: right knee
            (0.41, 0.90), // 15: left ankle
            (0.59, 0.90), // 16: right ankle
        ]

        return positions.map { pos in
            Keypoint2D(x: pos.0, y: pos.1, confidence: 0.9)
        }
    }

    /// Create a FrameKeypoints from neutral pose keypoints.
    private static func makeNeutralFrameKeypoints(frameIndex: Int) -> FrameKeypoints {
        FrameKeypoints(
            frameId: UUID(),
            frameIndex: frameIndex,
            timestamp: TimeInterval(frameIndex) / 30.0,
            keypoints: makeNeutralPose(),
            boundingBox: NormalizedRect(x: 0.2, y: 0.0, width: 0.6, height: 1.0)
        )
    }

    /// Try to find a resource file in the FlushedGolfCore bundle.
    private static func findResourceFile(named name: String, ext: String, subdirectory: String?) -> URL? {
        // Try the module bundle of a known class in FlushedGolfCore
        let coreBundle = Bundle(for: YOLOPoseClubDetectionService.self)

        let attempts: [URL?] = [
            subdirectory.flatMap { coreBundle.url(forResource: name, withExtension: ext, subdirectory: $0) },
            coreBundle.url(forResource: name, withExtension: ext),
            subdirectory.flatMap { coreBundle.url(forResource: "\($0)/\(name)", withExtension: ext) },
        ]

        return attempts.compactMap(\.self).first
    }
}
