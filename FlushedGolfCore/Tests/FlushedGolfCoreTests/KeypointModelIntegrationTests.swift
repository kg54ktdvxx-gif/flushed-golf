// MARK: - KeypointModelIntegrationTests.swift

// Phase 5: Test keypoint model integration on device
// Copyright (c) 2026 Flushed Golf. All rights reserved.

import AVFoundation
import CoreGraphics
import CoreML
@testable import FlushedGolfCore
import Foundation
import Testing
import Vision

// MARK: - KeypointModelIntegrationTests

/// Integration test for the YOLO-Pose keypoint model.
/// Tests model loading, inference, and detection rate on real swing video frames.
///
/// Run: swift test --filter KeypointModelIntegrationTests
@Suite("Keypoint Model Integration Tests")
struct KeypointModelIntegrationTests {
    // MARK: - Model Availability

    @Test("Keypoint model is available in bundle")
    func keypointModelAvailable() {
        let available = YOLOPoseClubDetectionService.isKeypointModelAvailable
        print("Keypoint model available: \(available)")
        #expect(available, "GolfClubKeypoints.mlpackage not found in Bundle.module")
    }

    // MARK: - Model Loading

    @Test("Keypoint model loads and prewarms successfully")
    func keypointModelLoads() async throws {
        let service = YOLOPoseClubDetectionService.keypointPose
        try await service.prewarm()
        print("✅ Keypoint model loaded and prewarmed successfully")
    }

    // MARK: - Single Frame Detection

    @Test(
        "Keypoint model produces detections on a single frame",
        .enabled(if: KeypointModelIntegrationTests.hasTestVideo, KeypointModelIntegrationTests.noVideoComment)
    )
    func singleFrameDetection() async throws {
        let url = try #require(findTestVideo(), "No test video found")

        let service = YOLOPoseClubDetectionService.keypointPose
        let extractor = try await TestFrameExtractor(url: url)

        // Test frame from mid-swing (likely to have visible club)
        let midFrame = extractor.totalFrames / 2
        let pixelBuffer = try await extractor.extractFrame(at: midFrame)

        let detection = try await service.detectClub(
            in: pixelBuffer,
            frameIndex: midFrame,
            timestamp: Double(midFrame) / extractor.frameRate,
            displayOrientation: .landscapeRight
        )

        print("Frame \(midFrame) detection:")
        print("  Components: \(detection.components.count)")
        if let head = detection.clubHead {
            print(
                "  Club head: (\(String(format: "%.3f", head.boundingBox.midX)), \(String(format: "%.3f", head.boundingBox.midY))) conf=\(String(format: "%.3f", head.confidence))"
            )
        } else {
            print("  Club head: NOT DETECTED")
        }
        if let grip = detection.grip {
            print(
                "  Grip: (\(String(format: "%.3f", grip.boundingBox.midX)), \(String(format: "%.3f", grip.boundingBox.midY))) conf=\(String(format: "%.3f", grip.confidence))"
            )
        }
        if let shaft = detection.shaft {
            print(
                "  Shaft: (\(String(format: "%.3f", shaft.boundingBox.midX)), \(String(format: "%.3f", shaft.boundingBox.midY))) conf=\(String(format: "%.3f", shaft.confidence))"
            )
        }
    }

    // MARK: - Detection Rate Test (Key Metric)

    @Test(
        "Keypoint model club head detection rate vs 64% baseline",
        .enabled(if: KeypointModelIntegrationTests.hasTestVideo, KeypointModelIntegrationTests.noVideoComment)
    )
    func detectionRateVsBaseline() async throws {
        let videos = findAllTestVideos()
        try #require(!videos.isEmpty, "No test videos found")

        let keypointService = YOLOPoseClubDetectionService.keypointPose
        let segmentationService = YOLOClubDetectionService.yolo

        var grandTotalFrames = 0
        var grandKpHead = 0
        var grandSegHead = 0
        var allConfidences: [Float] = []

        print("\n" + String(repeating: "=", count: 70))
        print("KEYPOINT vs SEGMENTATION DETECTION RATE COMPARISON")
        print("Videos: \(videos.count)")
        print(String(repeating: "=", count: 70))

        for url in videos {
            let extractor = try await TestFrameExtractor(url: url)

            // Sample every 4th frame for speed (still representative)
            let sampleStep = 4
            let frameIndices = stride(from: 0, to: extractor.totalFrames, by: sampleStep).map(\.self)

            var keypointHeadCount = 0
            var keypointGripCount = 0
            var keypointShaftCount = 0
            var segmentationHeadCount = 0
            var totalFrames = 0
            var keypointConfidences: [Float] = []

            for frameIdx in frameIndices {
                do {
                    let pixelBuffer = try await extractor.extractFrame(at: frameIdx)
                    let timestamp = Double(frameIdx) / extractor.frameRate
                    totalFrames += 1

                    // Keypoint model
                    let kpDetection = try await keypointService.detectClub(
                        in: pixelBuffer,
                        frameIndex: frameIdx,
                        timestamp: timestamp,
                        displayOrientation: .landscapeRight
                    )

                    if let head = kpDetection.clubHead {
                        keypointHeadCount += 1
                        keypointConfidences.append(head.confidence)
                    }
                    if kpDetection.grip != nil { keypointGripCount += 1 }
                    if kpDetection.shaft != nil { keypointShaftCount += 1 }

                    // Segmentation model (baseline)
                    let segDetection = try await segmentationService.detectClub(
                        in: pixelBuffer,
                        frameIndex: frameIdx,
                        timestamp: timestamp,
                        displayOrientation: .landscapeRight
                    )

                    if segDetection.clubHead != nil { segmentationHeadCount += 1 }
                } catch {
                    print("  ⚠️ Frame \(frameIdx) error: \(error.localizedDescription)")
                }
            }

            grandTotalFrames += totalFrames
            grandKpHead += keypointHeadCount
            grandSegHead += segmentationHeadCount
            allConfidences.append(contentsOf: keypointConfidences)

            let kpRate = totalFrames > 0 ? Double(keypointHeadCount) / Double(totalFrames) * 100 : 0
            let segRate = totalFrames > 0 ? Double(segmentationHeadCount) / Double(totalFrames) * 100 : 0
            let avgConf = keypointConfidences.isEmpty ? 0 : keypointConfidences
                .reduce(0, +) / Float(keypointConfidences.count)

            print("\n\(url.lastPathComponent) (\(totalFrames) frames):")
            print(
                "  Keypoint Head: \(keypointHeadCount)/\(totalFrames) (\(String(format: "%.1f", kpRate))%) avg_conf=\(String(format: "%.3f", avgConf))"
            )
            print("  Segment  Head: \(segmentationHeadCount)/\(totalFrames) (\(String(format: "%.1f", segRate))%)")
            print("  Keypoint Grip: \(keypointGripCount)/\(totalFrames) Shaft: \(keypointShaftCount)/\(totalFrames)")
        }

        // Grand totals
        let kpHeadRate = grandTotalFrames > 0 ? Double(grandKpHead) / Double(grandTotalFrames) * 100 : 0
        let segHeadRate = grandTotalFrames > 0 ? Double(grandSegHead) / Double(grandTotalFrames) * 100 : 0
        let avgConf = allConfidences.isEmpty ? 0 : allConfidences.reduce(0, +) / Float(allConfidences.count)
        let minConf = allConfidences.min() ?? 0
        let maxConf = allConfidences.max() ?? 0

        print("\n" + String(repeating: "-", count: 70))
        print("AGGREGATE RESULTS (\(videos.count) videos, \(grandTotalFrames) frames)")
        print(String(repeating: "-", count: 70))
        print("KEYPOINT:      \(grandKpHead)/\(grandTotalFrames) (\(String(format: "%.1f", kpHeadRate))%)")
        print("SEGMENTATION:  \(grandSegHead)/\(grandTotalFrames) (\(String(format: "%.1f", segHeadRate))%)")
        print(
            "Confidence:    avg=\(String(format: "%.3f", avgConf)) min=\(String(format: "%.3f", minConf)) max=\(String(format: "%.3f", maxConf))"
        )
        print("")
        let improvement = kpHeadRate - segHeadRate
        let improvementSign = improvement >= 0 ? "+" : ""
        print("Delta:         \(improvementSign)\(String(format: "%.1f", improvement)) percentage points")
        print("vs 64% Baseline: \(kpHeadRate >= 64 ? "✅ ABOVE" : "❌ BELOW") baseline")
        print("vs 85% Target:   \(kpHeadRate >= 85 ? "✅ TARGET MET" : "⚠️ Below target")")
        print(String(repeating: "=", count: 70) + "\n")

        #expect(kpHeadRate > 0, "Keypoint model produced zero detections — check tensor format")
    }

    // MARK: - Tensor Format Diagnostic

    @Test(
        "Keypoint model output tensor shape diagnostic",
        .enabled(if: KeypointModelIntegrationTests.hasTestVideo, KeypointModelIntegrationTests.noVideoComment)
    )
    func tensorShapeDiagnostic() async throws {
        let url = try #require(findTestVideo(), "No test video found")

        // Access FlushedGolfCore's resource bundle (not the test bundle)
        // The models live in the main target's bundle, accessible via a type from that module
        let coreBundle = Bundle(for: YOLOPoseClubDetectionService.self)

        // Also try the SPM resource bundle which has a known name pattern
        let spmBundleName = "FlushedGolf_FlushedGolfCore"
        let spmBundle: Bundle? = {
            // Look for SPM resource bundle adjacent to the test bundle
            if let testBundlePath = Bundle.module.resourcePath {
                let parentDir = (testBundlePath as NSString).deletingLastPathComponent
                let spmPath = parentDir + "/\(spmBundleName).bundle"
                return Bundle(path: spmPath)
            }
            return nil
        }()

        let bundlesToSearch = [spmBundle, coreBundle, Bundle.module].compactMap(\.self)

        var sourceURL: URL?
        for bundle in bundlesToSearch {
            sourceURL = bundle.url(forResource: "GolfClubKeypoints", withExtension: "mlmodelc", subdirectory: "Models")
                ?? bundle.url(forResource: "Models/GolfClubKeypoints", withExtension: "mlmodelc")
                ?? bundle.url(forResource: "GolfClubKeypoints", withExtension: "mlpackage", subdirectory: "Models")
                ?? bundle.url(forResource: "Models/GolfClubKeypoints", withExtension: "mlpackage")
            if sourceURL != nil {
                print("Found model in bundle: \(bundle.bundlePath)")
                break
            }
        }

        guard let sourceURL else {
            // Debug: list bundle contents
            for bundle in bundlesToSearch {
                if let rp = bundle.resourcePath {
                    let contents = try? FileManager.default.contentsOfDirectory(atPath: rp)
                    print("Bundle \(bundle.bundlePath): \(contents?.prefix(10).joined(separator: ", ") ?? "empty")")
                    let modelsPath = rp + "/Models"
                    let mc = try? FileManager.default.contentsOfDirectory(atPath: modelsPath)
                    print("  Models/: \(mc ?? [])")
                }
            }
            #expect(Bool(false), "Model not found in any bundle")
            return
        }

        print("Model source: \(sourceURL.path)")

        let compiledURL: URL = if sourceURL.pathExtension == "mlmodelc" {
            sourceURL
        } else {
            try await MLModel.compileModel(at: sourceURL)
        }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let mlModel = try MLModel(contentsOf: compiledURL, configuration: config)

        // Print model description
        let desc = mlModel.modelDescription
        print("\nModel inputs:")
        for (name, feature) in desc.inputDescriptionsByName {
            print("  \(name): \(feature.type) - \(feature.name)")
            if let constraint = feature.imageConstraint {
                print("    Image: \(constraint.pixelsWide)x\(constraint.pixelsHigh)")
            }
        }

        print("\nModel outputs:")
        for (name, feature) in desc.outputDescriptionsByName {
            print("  \(name): type=\(feature.type.rawValue) - \(feature.name)")
            if let arrayConstraint = feature.multiArrayConstraint {
                print("    Shape: \(arrayConstraint.shape)")
                print("    DataType: \(arrayConstraint.dataType.rawValue)")
            }
        }

        // Run inference on one frame
        let extractor = try await TestFrameExtractor(url: url)
        let pixelBuffer = try await extractor.extractFrame(at: extractor.totalFrames / 2)

        let vnModel = try VNCoreMLModel(for: mlModel)
        var observations: [VNObservation] = []

        let request = VNCoreMLRequest(model: vnModel) { req, _ in
            if let results = req.results { observations = results }
        }
        request.imageCropAndScaleOption = .scaleFill

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        try handler.perform([request])

        print("\nInference results:")
        print("  Total observations: \(observations.count)")

        for (i, obs) in observations.enumerated() {
            if let featureObs = obs as? VNCoreMLFeatureValueObservation {
                if let multiArray = featureObs.featureValue.multiArrayValue {
                    print(
                        "  Observation[\(i)] '\(featureObs.featureName)': shape=\(multiArray.shape) dataType=\(multiArray.dataType.rawValue)"
                    )

                    // Print first detection's raw values for diagnostic
                    let shape = multiArray.shape.map(\.intValue)
                    let ptr = multiArray.dataPointer.assumingMemoryBound(to: Float.self)

                    if shape.count >= 3 {
                        let dim1 = shape[1]
                        let dim2 = shape[2]
                        print("  Tensor dims: [1, \(dim1), \(dim2)]")
                        print("  First row (up to 20 values):")
                        let numValues = min(20, dim2)
                        var values: [String] = []
                        for j in 0 ..< numValues {
                            values.append(String(format: "%.4f", ptr[j]))
                        }
                        print("    [\(values.joined(separator: ", "))]")
                    }
                }
            } else if let recObs = obs as? VNRecognizedPointsObservation {
                print("  Observation[\(i)]: VNRecognizedPointsObservation (keys: \(recObs.availableKeys))")
            } else {
                print("  Observation[\(i)]: \(type(of: obs))")
            }
        }
    }

    // MARK: - Helpers

    /// Known videos this suite runs against, in preference order
    /// (pro_test, sam3_test, DTL_test, test).
    private static let candidateVideos: [TestVideoCatalog.KnownVideo] = [.proTest, .samTest, .dtlTest, .test]

    /// True when any candidate video is on disk. Test videos are gitignored, so the
    /// video-backed tests use this in `.enabled(if:)` to report as skipped without them.
    static var hasTestVideo: Bool {
        TestFootage.hasAny(of: candidateVideos)
    }

    static let noVideoComment: Comment = "No test video available. \(TestFootage.enableHint)"

    private func findTestVideo() -> URL? {
        findAllTestVideos().first
    }

    private func findAllTestVideos() -> [URL] {
        // Resolved via TestVideoCatalog (TestVideos/ or $FLUSHEDGOLF_TEST_VIDEOS)
        Self.candidateVideos.compactMap { TestVideoCatalog.url(for: $0) }
    }
}

// MARK: - TestFrameExtractor

private actor TestFrameExtractor {
    private let generator: AVAssetImageGenerator
    let frameRate: Double
    let totalFrames: Int

    init(url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = tracks.first else {
            throw NSError(domain: "KeypointTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video track"])
        }

        self.frameRate = try await Double(videoTrack.load(.nominalFrameRate))
        let duration = try await asset.load(.duration)
        self.totalFrames = Int(duration.seconds * self.frameRate)

        self.generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
    }

    func extractFrame(at frameIndex: Int) throws -> CVPixelBuffer {
        let timestamp = Double(frameIndex) / frameRate
        let time = CMTime(seconds: timestamp, preferredTimescale: 600)
        let cgImage = try generator.copyCGImage(at: time, actualTime: nil)

        let width = cgImage.width
        let height = cgImage.height
        var pixelBuffer: CVPixelBuffer?

        CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32ARGB,
            [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true
            ] as CFDictionary,
            &pixelBuffer
        )

        guard let buffer = pixelBuffer else {
            throw NSError(
                domain: "KeypointTest",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to create pixel buffer"]
            )
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width, height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        )
        context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        return buffer
    }
}
