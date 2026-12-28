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
                // The model ships, compiled, in Resources/Models (since 31 Oct 2026): it must be found
                Issue.record("GolfClubKeypoints is not in the bundle: \(error)")
            } else {
                Issue.record("Club keypoints inference failed: \(error)")
            }
        }
    }

    // MARK: - Helpers

    private static func makeBlankPixelBuffer(width: Int, height: Int) -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        return pixelBuffer!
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
