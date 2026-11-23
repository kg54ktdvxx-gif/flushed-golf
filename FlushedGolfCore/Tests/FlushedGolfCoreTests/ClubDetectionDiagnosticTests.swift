// MARK: - ClubDetectionDiagnosticTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Diagnostic tests for club detection model

import CoreML
@testable import FlushedGolfCore
import Vision
import XCTest

@available(macOS 14, *)
final class ClubDetectionDiagnosticTests: XCTestCase {
    func testDiagnoseClubDetectionModel() async throws {
        guard let videoURL = TestVideoCatalog.url(for: .proTest) else {
            throw XCTSkip("Pro test video not available")
        }

        print("\n" + String(repeating: "=", count: 60))
        print("CLUB DETECTION MODEL DIAGNOSTIC")
        print(String(repeating: "=", count: 60))

        // Extract a frame
        let captureService = AVFoundationCaptureService()
        let options = FrameExtractionOptions(targetFrameRate: 1.0, maxFrames: 1)
        let frames = try await captureService.extractFrames(from: videoURL, options: options)

        guard let frame = frames.first else {
            throw XCTSkip("No frames extracted")
        }

        print("Frame: \(frame.width)x\(frame.height)")

        // Load the model directly - use home directory path since Bundle.module doesn't work in tests
        let modelURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Projects/FlushedGolf/FlushedGolfCore/Sources/FlushedGolfCore/Resources/Models/GolfClubSegmentation.mlpackage"
            )

        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            print("❌ Model not found at: \(modelURL.path)")
            return
        }

        print("Model URL: \(modelURL.lastPathComponent)")

        // Compile model
        print("Compiling model...")
        let compiledURL = try await MLModel.compileModel(at: modelURL)
        print("Compiled to: \(compiledURL.lastPathComponent)")

        // Load model
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let mlModel = try MLModel(contentsOf: compiledURL, configuration: config)

        // Print model description
        print("\n--- MODEL DESCRIPTION ---")
        let description = mlModel.modelDescription

        print("Inputs:")
        for (name, inputDesc) in description.inputDescriptionsByName {
            print("  - \(name): \(inputDesc.type)")
            if inputDesc.type == .image {
                if let constraint = inputDesc.imageConstraint {
                    print("    Size: \(constraint.pixelsWide)x\(constraint.pixelsHigh)")
                    print("    Format: \(constraint.pixelFormatType)")
                }
            }
        }

        print("Outputs:")
        for (name, outputDesc) in description.outputDescriptionsByName {
            print("  - \(name): \(outputDesc.type)")
            if outputDesc.type == .multiArray {
                if let constraint = outputDesc.multiArrayConstraint {
                    print("    Shape: \(constraint.shape)")
                    print("    DataType: \(constraint.dataType)")
                }
            }
        }

        // Try creating VNCoreMLModel
        print("\n--- VISION INTEGRATION ---")
        do {
            let vnModel = try VNCoreMLModel(for: mlModel)
            print("✅ VNCoreMLModel created successfully")

            // Create request
            var allObservations: [VNObservation] = []
            let request = VNCoreMLRequest(model: vnModel) { request, error in
                if let error {
                    print("❌ Request error: \(error)")
                    return
                }
                allObservations = request.results ?? []
            }
            request.imageCropAndScaleOption = .scaleFill

            // Run inference
            guard let pixelBuffer = frame.pixelBuffer else { return }
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
            try handler.perform([request])

            print("\n--- RESULTS ---")
            print("Total observations: \(allObservations.count)")

            for (index, obs) in allObservations.enumerated() {
                print("\nObservation \(index):")
                print("  Type: \(type(of: obs))")
                print("  Confidence: \(obs.confidence)")

                if let recognized = obs as? VNRecognizedObjectObservation {
                    print("  BoundingBox: \(recognized.boundingBox)")
                    print("  Labels: \(recognized.labels.map { "\($0.identifier): \($0.confidence)" })")
                }

                if let classification = obs as? VNClassificationObservation {
                    print("  Identifier: \(classification.identifier)")
                }

                if let pixelBuffer = obs as? VNPixelBufferObservation {
                    print(
                        "  PixelBuffer: \(CVPixelBufferGetWidth(pixelBuffer.pixelBuffer))x\(CVPixelBufferGetHeight(pixelBuffer.pixelBuffer))"
                    )
                }

                if let coreML = obs as? VNCoreMLFeatureValueObservation {
                    let feature = coreML.featureValue
                    print("  FeatureName: \(coreML.featureName)")
                    print("  FeatureType: \(feature.type)")
                    if let multiArray = feature.multiArrayValue {
                        print("  MultiArray shape: \(multiArray.shape)")
                        print("  MultiArray count: \(multiArray.count)")

                        // Print first few values
                        // swiftformat:disable:next isEmpty
                        if multiArray.count > 0, multiArray.count < 100 {
                            var values: [Float] = []
                            for i in 0 ..< min(10, multiArray.count) {
                                values.append(multiArray[i].floatValue)
                            }
                            print("  First values: \(values)")
                        }
                    }
                }
            }

            // Try with our YOLO post-processor at different thresholds
            print("\n--- YOLO POST-PROCESSOR RESULTS ---")
            for threshold in [0.1, 0.15, 0.2, 0.25, 0.3, 0.5] as [Float] {
                let postProcessor = YOLOPostProcessor(
                    confidenceThreshold: threshold,
                    iouThreshold: 0.45
                )
                let components = postProcessor.processClubDetections(from: allObservations)
                print("Threshold \(threshold): \(components.count) detections")
                for comp in components {
                    print(
                        "  - \(comp.type.displayName): \(String(format: "%.1f%%", comp.confidence * 100)) at \(comp.boundingBox)"
                    )
                }
            }
        } catch {
            print("❌ VNCoreMLModel error: \(error)")
        }

        print("\n" + String(repeating: "=", count: 60))
    }

    func testCheckModelOutputFormat() {
        print("\n--- YOLO OUTPUT FORMAT CHECK ---")

        // YOLO models typically output:
        // - Detection: [batch, num_detections, 4+1+num_classes] or [batch, 4+1+num_classes, num_anchors]
        // - Segmentation: Detection + mask output

        // The issue is likely that our model outputs raw YOLO format
        // which needs to be post-processed, not VNRecognizedObjectObservation

        // Let's check the training info
        let projectRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Projects/FlushedGolf")
        let notebooksPath = projectRoot.appendingPathComponent("MLTraining/Notebooks").path
        if FileManager.default.fileExists(atPath: notebooksPath) {
            print("Training notebooks exist at: \(notebooksPath)")
        }

        let datasetsPath = projectRoot.appendingPathComponent("MLTraining/Datasets/golf-club-segmentation").path
        if FileManager.default.fileExists(atPath: datasetsPath) {
            print("Dataset exists at: \(datasetsPath)")
            if let contents = try? FileManager.default.contentsOfDirectory(atPath: datasetsPath) {
                print("Contents: \(contents.prefix(10))")
            }
        }
    }
}
