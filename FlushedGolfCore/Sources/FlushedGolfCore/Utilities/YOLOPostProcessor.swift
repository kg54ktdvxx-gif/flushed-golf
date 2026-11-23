// MARK: - YOLOPostProcessor.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Post-processing for YOLO model outputs (YOLOv8, YOLOv11, YOLOv26)
// YOLOv26 support: NMS-free architecture with [x1,y1,x2,y2] pixel coordinates

import Accelerate
import CoreML
import Foundation
import OSLog
import Vision

// MARK: - YOLOPostProcessor

/// Post-processor for YOLO detection and segmentation outputs.
///
/// Supports YOLOv8, YOLOv11, and YOLOv26 model outputs.
///
/// YOLO outputs raw tensors that need to be processed:
/// - Detection tensor: [1, num_features, num_predictions]
/// - Segmentation masks: [1, 32, mask_h, mask_w]
///
/// YOLOv26 specifics:
/// - NMS-free architecture (300 predictions typical for end-to-end)
/// - Outputs [x1,y1,x2,y2] in pixel coordinates (0-640)
/// - 43% faster CPU inference vs YOLOv8
///
/// This processor handles:
/// 1. Parsing raw tensor data
/// 2. Confidence thresholding
/// 3. Non-Maximum Suppression (NMS) - skippable for NMS-free models
/// 4. Coordinate conversion from pixels to normalized [0,1]
public struct YOLOPostProcessor: Sendable {
    // MARK: - Configuration

    /// Number of bounding box coordinates (x, y, w, h)
    let bboxSize = 4

    /// IoU threshold for NMS
    public let iouThreshold: Float

    /// Confidence threshold for detections
    public let confidenceThreshold: Float

    /// Maximum number of detections to return
    public let maxDetections: Int

    /// Model input size for coordinate normalization
    /// YOLO outputs pixel coordinates relative to this size
    public let modelInputSize: Float

    // MARK: - Initialization

    public init(
        confidenceThreshold: Float = 0.25,
        iouThreshold: Float = 0.45,
        maxDetections: Int = 100,
        modelInputSize: Float = 640.0
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.iouThreshold = iouThreshold
        self.maxDetections = maxDetections
        self.modelInputSize = modelInputSize
    }

    // MARK: - Model Input Size Detection

    /// Infer model input size from prediction count
    /// YOLOv8/v11 prediction counts: 8400 (640), 5376 (512), 3549 (416), 2100 (320)
    /// YOLOv26 prediction counts: 300 (NMS-free end-to-end), 8400 (standard)
    static func inferModelInputSize(from predictionCount: Int) -> Float {
        switch predictionCount {
        case 8400, 525: return 640.0 // YOLOv8/v11/v26 at 640
        case 300: return 640.0 // YOLOv26 NMS-free end-to-end
        case 5376: return 512.0
        case 3549: return 416.0
        case 2100: return 320.0
        case 1575: return 280.0
        default:
            // Dynamic inference for non-standard counts
            if predictionCount > 8000 { return 640.0 }
            if predictionCount > 5000 { return 512.0 }
            if predictionCount > 3000 { return 416.0 }
            if predictionCount > 2000 { return 320.0 }
            return 640.0 // Default fallback
        }
    }

    // MARK: - Detection Processing

    /// Process YOLO detection output (YOLOv8/v11/v26)
    ///
    /// - Parameters:
    ///   - detectionOutput: Raw detection tensor [1, num_features, num_predictions]
    ///   - classLabels: Array of class label names
    /// - Returns: Array of detected objects
    ///
    /// YOLOv26 outputs [x1,y1,x2,y2] in pixel coordinates which are normalized
    /// to [0,1] range automatically.
    public func processDetections(
        detectionOutput: MLMultiArray,
        classLabels: [String]
    ) -> [YOLODetection] {
        let shape = detectionOutput.shape.map(\.intValue)

        // Expected shape: [1, num_features, num_predictions]
        // num_features = 4 (bbox) + num_classes + 32 (mask coefficients for seg models)
        guard shape.count == 3 else {
            return []
        }

        let numFeatures = shape[1]
        let numPredictions = shape[2]
        let numClasses = classLabels.count

        // For segmentation models: features = 4 + numClasses + 32
        // For detection models: features = 4 + numClasses
        let hasMaskCoeffs = numFeatures > bboxSize + numClasses
        let maskCoeffSize = hasMaskCoeffs ? 32 : 0

        // Extract raw data
        let pointer = detectionOutput.dataPointer.assumingMemoryBound(to: Float.self)

        var candidates: [YOLODetection] = []
        candidates.reserveCapacity(1000)

        // Infer model input size from prediction count
        let inputSize = Self.inferModelInputSize(from: numPredictions)

        // Process each prediction
        for predIdx in 0 ..< numPredictions {
            // Get class scores and find best class
            var bestClassIdx = 0
            var bestClassScore: Float = 0

            for classIdx in 0 ..< numClasses {
                let featureIdx = bboxSize + classIdx
                let score = pointer[featureIdx * numPredictions + predIdx]

                if score > bestClassScore {
                    bestClassScore = score
                    bestClassIdx = classIdx
                }
            }

            // Skip low confidence
            guard bestClassScore >= confidenceThreshold else { continue }

            // Extract bounding box values - YOLOv8 outputs [cx, cy, w, h] in pixels
            let cx = pointer[0 * numPredictions + predIdx]
            let cy = pointer[1 * numPredictions + predIdx]
            let bw = pointer[2 * numPredictions + predIdx]
            let bh = pointer[3 * numPredictions + predIdx]

            // Normalize to [0, 1] range
            let normFactor = inputSize

            // Convert center+size to corner format (x, y, w, h) where x,y is top-left
            let w = bw / normFactor
            let h = bh / normFactor
            let x = (cx / normFactor) - w / 2
            let y = (cy / normFactor) - h / 2

            // Clamp to valid range [0, 1]
            let bbox = CGRect(
                x: CGFloat(max(0, min(1, x))),
                y: CGFloat(max(0, min(1, y))),
                width: CGFloat(max(0, min(1 - max(0, x), w))),
                height: CGFloat(max(0, min(1 - max(0, y), h)))
            )

            // Extract mask coefficients if present
            var maskCoeffs: [Float]?
            if hasMaskCoeffs {
                maskCoeffs = []
                for i in 0 ..< maskCoeffSize {
                    let featureIdx = bboxSize + numClasses + i
                    maskCoeffs?.append(pointer[featureIdx * numPredictions + predIdx])
                }
            }

            let detection = YOLODetection(
                classIndex: bestClassIdx,
                className: classLabels[bestClassIdx],
                confidence: bestClassScore,
                boundingBox: bbox,
                maskCoefficients: maskCoeffs
            )

            candidates.append(detection)
        }

        // Apply NMS
        let filtered = nonMaximumSuppression(candidates)

        return Array(filtered.prefix(maxDetections))
    }

    // MARK: - Non-Maximum Suppression

    /// Apply Non-Maximum Suppression to remove overlapping detections
    func nonMaximumSuppression(_ detections: [YOLODetection]) -> [YOLODetection] {
        guard !detections.isEmpty else { return [] }

        // Sort by confidence (descending)
        var sorted = detections.sorted { $0.confidence > $1.confidence }
        var selected: [YOLODetection] = []

        while !sorted.isEmpty {
            let best = sorted.removeFirst()
            selected.append(best)

            // Remove overlapping detections of same class
            sorted.removeAll { candidate in
                guard candidate.classIndex == best.classIndex else { return false }
                return calculateIoU(best.boundingBox, candidate.boundingBox) > iouThreshold
            }
        }

        return selected
    }

    /// Calculate Intersection over Union
    func calculateIoU(_ box1: CGRect, _ box2: CGRect) -> Float {
        let intersection = box1.intersection(box2)

        guard !intersection.isNull else { return 0 }

        let intersectionArea = intersection.width * intersection.height
        let unionArea = box1.width * box1.height + box2.width * box2.height - intersectionArea

        guard unionArea > 0 else { return 0 }

        return Float(intersectionArea / unionArea)
    }
}

// MARK: - YOLODetection

/// A single YOLO detection result
public struct YOLODetection: Sendable {
    /// Class index
    public let classIndex: Int

    /// Class name/label
    public let className: String

    /// Detection confidence (0-1)
    public let confidence: Float

    /// Bounding box in normalized coordinates (0-1)
    /// Origin is top-left, y increases downward
    public let boundingBox: CGRect

    /// Mask coefficients for segmentation (optional)
    public let maskCoefficients: [Float]?

    /// Convert to Vision-style bounding box (origin bottom-left)
    public var visionBoundingBox: CGRect {
        CGRect(
            x: boundingBox.origin.x,
            y: 1.0 - boundingBox.origin.y - boundingBox.height,
            width: boundingBox.width,
            height: boundingBox.height
        )
    }
}

// MARK: - Tensor Helpers

extension YOLOPostProcessor {
    /// Find a detection tensor in the observations, handling both standard and transposed formats
    func findDetectionTensor(in observations: [VNCoreMLFeatureValueObservation]) -> (MLMultiArray, Bool)? {
        for obs in observations {
            guard let arr = obs.featureValue.multiArrayValue else { continue }
            let shape = arr.shape.map(\.intValue)

            // Skip tensors that aren't 3D
            guard shape.count == 3 else { continue }

            // Standard format: [1, num_features, 8400]
            if shape[2] == 8400, shape[1] >= 5 {
                return (arr, false)
            }

            // Transposed format: [1, 8400, num_features]
            if shape[1] == 8400, shape[2] >= 5 {
                return (arr, true)
            }

            // Also check for smaller prediction counts (different input sizes)
            // 640x640 = 8400, 512x512 = 5376, 416x416 = 3549
            let validPredCounts = [8400, 5376, 3549, 2100, 1575, 300] // Added 300
            for predCount in validPredCounts {
                if shape[2] == predCount, shape[1] >= 5 {
                    return (arr, false)
                }
                // Check transposed
                if shape[1] == predCount, shape[2] >= 5 {
                    return (arr, true)
                }
            }
        }
        return nil
    }

    /// Process YOLO detection output in transposed format [1, num_predictions, num_features]
    /// Supports YOLOv8, YOLOv11, and YOLOv26 outputs.
    ///
    /// **YOLO26 NMS-free format (confirmed via model inspection):**
    /// - Shape: [1, 300, 38] for segmentation
    /// - Layout: [x1, y1, x2, y2, confidence, class0, class1, class2, mask_coeffs...]
    /// - Coordinates: **Pixels (0-640)**, corner format
    /// - NMS already applied internally - no additional NMS needed
    public func processDetectionsTransposed(
        detectionOutput: MLMultiArray,
        classLabels: [String]
    ) -> [YOLODetection] {
        let shape = detectionOutput.shape.map(\.intValue)

        // Expected shape: [1, num_predictions, num_features]
        guard shape.count == 3 else {
            return []
        }

        let numPredictions = shape[1]
        let numFeatures = shape[2]
        let numClasses = classLabels.count

        // Detect YOLO26 NMS-free format: 300 predictions with specific feature count
        // YOLO26 seg: 38 features = 4 (bbox) + 1 (conf) + 3 (classes) + 30 (mask)
        let isYOLO26NMSFree = numPredictions == 300

        // Infer model input size from prediction count
        let inputSize = Self.inferModelInputSize(from: numPredictions)

        // Extract raw data
        let pointer = detectionOutput.dataPointer.assumingMemoryBound(to: Float.self)

        var candidates: [YOLODetection] = []
        candidates.reserveCapacity(min(numPredictions, 100))

        // Process each prediction
        for predIdx in 0 ..< numPredictions {
            let baseIdx = predIdx * numFeatures

            // **YOLO26 NMS-free format:**
            // [0]: x1 (pixels)
            // [1]: y1 (pixels)
            // [2]: x2 (pixels)
            // [3]: y2 (pixels)
            // [4]: object confidence (0-1)
            // [5+]: class scores (logits, need softmax for probabilities)
            // [5+numClasses:]: mask coefficients

            if isYOLO26NMSFree {
                // YOLO26 has separate confidence at index 4
                let objectConf = pointer[baseIdx + 4]

                // Skip low confidence detections (already NMS'd by model)
                guard objectConf >= confidenceThreshold else { continue }

                // Find best class from logits (indices 5, 6, 7 for 3 classes)
                var bestClassIdx = 0
                var bestClassLogit: Float = -Float.greatestFiniteMagnitude

                for classIdx in 0 ..< numClasses {
                    let logit = pointer[baseIdx + 5 + classIdx]
                    if logit > bestClassLogit {
                        bestClassLogit = logit
                        bestClassIdx = classIdx
                    }
                }

                // Extract bounding box [x1, y1, x2, y2] in PIXELS
                let x1 = pointer[baseIdx + 0]
                let y1 = pointer[baseIdx + 1]
                let x2 = pointer[baseIdx + 2]
                let y2 = pointer[baseIdx + 3]

                // Normalize to [0, 1] range
                let normX1 = x1 / inputSize
                let normY1 = y1 / inputSize
                let normX2 = x2 / inputSize
                let normY2 = y2 / inputSize

                // Calculate normalized width/height
                let w = normX2 - normX1
                let h = normY2 - normY1

                // Clamp to valid range
                let bbox = CGRect(
                    x: CGFloat(max(0, min(1, normX1))),
                    y: CGFloat(max(0, min(1, normY1))),
                    width: CGFloat(max(0, min(1 - max(0, normX1), w))),
                    height: CGFloat(max(0, min(1 - max(0, normY1), h)))
                )

                // Extract mask coefficients (30 values starting at index 5+numClasses)
                var maskCoeffs: [Float]?
                let maskStartIdx = 5 + numClasses
                let maskCount = numFeatures - maskStartIdx
                if maskCount > 0 {
                    maskCoeffs = []
                    for i in 0 ..< maskCount {
                        maskCoeffs?.append(pointer[baseIdx + maskStartIdx + i])
                    }
                }

                let detection = YOLODetection(
                    classIndex: bestClassIdx,
                    className: classLabels[bestClassIdx],
                    confidence: objectConf, // Use object confidence, not class logit
                    boundingBox: bbox,
                    maskCoefficients: maskCoeffs
                )

                candidates.append(detection)
            } else {
                // Legacy YOLOv8/v11 format (class scores are confidence)
                // For segmentation models: features = 4 + numClasses + 32
                // For detection models: features = 4 + numClasses
                let hasMaskCoeffs = numFeatures > bboxSize + numClasses
                let maskCoeffSize = hasMaskCoeffs ? 32 : 0

                // Get class scores and find best class
                var bestClassIdx = 0
                var bestClassScore: Float = -Float.greatestFiniteMagnitude

                for classIdx in 0 ..< numClasses {
                    let score = pointer[baseIdx + bboxSize + classIdx]
                    if score > bestClassScore {
                        bestClassScore = score
                        bestClassIdx = classIdx
                    }
                }

                // Skip low confidence
                guard bestClassScore >= confidenceThreshold else { continue }

                // Extract bounding box [cx, cy, w, h] in pixels
                let cx = pointer[baseIdx + 0]
                let cy = pointer[baseIdx + 1]
                let bw = pointer[baseIdx + 2]
                let bh = pointer[baseIdx + 3]

                // Normalize to [0, 1] and convert from center to corner
                let w = bw / inputSize
                let h = bh / inputSize
                let x = (cx / inputSize) - w / 2
                let y = (cy / inputSize) - h / 2

                // Clamp to valid range
                let bbox = CGRect(
                    x: CGFloat(max(0, min(1, x))),
                    y: CGFloat(max(0, min(1, y))),
                    width: CGFloat(max(0, min(1 - max(0, x), w))),
                    height: CGFloat(max(0, min(1 - max(0, y), h)))
                )

                // Extract mask coefficients if present
                var maskCoeffs: [Float]?
                if hasMaskCoeffs {
                    maskCoeffs = []
                    for i in 0 ..< maskCoeffSize {
                        let offset = bboxSize + numClasses + i
                        maskCoeffs?.append(pointer[baseIdx + offset])
                    }
                }

                let detection = YOLODetection(
                    classIndex: bestClassIdx,
                    className: classLabels[bestClassIdx],
                    confidence: bestClassScore,
                    boundingBox: bbox,
                    maskCoefficients: maskCoeffs
                )

                candidates.append(detection)
            }
        }

        // Apply NMS only for non-YOLO26 models (YOLO26 NMS-free doesn't need it)
        let filtered: [YOLODetection] = if isYOLO26NMSFree {
            // Already NMS'd by model, just sort by confidence
            candidates.sorted { $0.confidence > $1.confidence }
        } else {
            nonMaximumSuppression(candidates)
        }

        return Array(filtered.prefix(maxDetections))
    }
}
