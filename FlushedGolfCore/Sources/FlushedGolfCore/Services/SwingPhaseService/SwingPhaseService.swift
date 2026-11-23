// MARK: - SwingPhaseService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - YOLOv8 detection-based swing phase classification
// V2: Add temporal smoothing for phase transitions
// V3: Add confidence-weighted phase interpolation

import CoreML
import CoreVideo
import Foundation
@preconcurrency import Vision

// MARK: - SwingPhase Extensions (moved from main enum)

extension SwingPhase {
    /// Model class label (matches training data)
    var modelLabel: String? {
        // Implementation moved to central enum, but keeping local helper if needed for rawValue mapping
        String(self.rawValue)
    }

    // Legend and grouping helpers could go here if phase-specific
}

// MARK: - SwingPhaseDetection

/// Detection result for a single frame
public struct SwingPhaseDetection: Sendable, Codable {
    /// Frame index in the video
    public let frameIndex: Int

    /// Timestamp in the video
    public let timestamp: TimeInterval

    /// Detected phase
    public let phase: SwingPhase

    /// Detection confidence (0-1)
    public let confidence: Float

    /// Bounding box of the golfer (normalized coordinates)
    public let boundingBox: CGRect?

    /// All phase confidences for analysis
    public let allConfidences: [SwingPhase: Float]

    /// Whether this detection is high confidence
    public var isHighConfidence: Bool {
        confidence >= 0.7
    }

    /// Second most likely phase
    public var secondaryPhase: SwingPhase? {
        allConfidences
            .filter { $0.key != phase }
            .max { $0.value < $1.value }?
            .key
    }

    // MARK: - Initialization

    public init(
        frameIndex: Int,
        timestamp: TimeInterval,
        phase: SwingPhase,
        confidence: Float,
        boundingBox: CGRect?,
        allConfidences: [SwingPhase: Float]
    ) {
        self.frameIndex = frameIndex
        self.timestamp = timestamp
        self.phase = phase
        self.confidence = confidence
        self.boundingBox = boundingBox
        self.allConfidences = allConfidences
    }
}

// MARK: - SwingPhaseSequence

/// Complete sequence of detected phases for a swing
public struct SwingPhaseSequence: Sendable, Codable {
    /// All frame detections
    public let detections: [SwingPhaseDetection]

    /// Detected key phase frame indices (maps to SwingPhases struct)
    public let keyFrames: SwingPhases

    /// Average confidence across all detections
    public let averageConfidence: Float

    /// Whether the sequence appears valid (proper phase ordering)
    public let isValidSequence: Bool

    /// Total swing duration
    public var duration: TimeInterval {
        guard let first = detections.first,
              let last = detections.last else { return 0 }
        return last.timestamp - first.timestamp
    }

    /// Get detection for a specific frame
    public func detection(at frameIndex: Int) -> SwingPhaseDetection? {
        detections.first { $0.frameIndex == frameIndex }
    }

    /// Get all frames for a specific phase
    public func frames(for phase: SwingPhase) -> [SwingPhaseDetection] {
        detections.filter { $0.phase == phase }
    }

    // MARK: - Initialization

    public init(
        detections: [SwingPhaseDetection],
        keyFrames: SwingPhases,
        averageConfidence: Float,
        isValidSequence: Bool
    ) {
        self.detections = detections
        self.keyFrames = keyFrames
        self.averageConfidence = averageConfidence
        self.isValidSequence = isValidSequence
    }
}

// MARK: - SwingPhaseService

/// Service protocol for detecting golf swing phases in video frames.
///
/// SwingPhaseService uses a trained YOLOv8 detection model to classify
/// each frame into one of 8 swing phases. This enables:
/// - Automatic identification of key positions (address, top, impact)
/// - Tempo and timing calculation
/// - Phase-specific metric extraction
///
/// # Integration with BiomechanicsService
/// The detected `SwingPhases` struct integrates directly with
/// `SwingMetrics` for tempo ratio and timing calculations.
public protocol SwingPhaseService: Sendable {
    /// Detect swing phase in a single frame.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The video frame
    ///   - frameIndex: Index of the frame
    ///   - timestamp: Timestamp of the frame
    /// - Returns: Phase detection result
    func detectPhase(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> SwingPhaseDetection

    /// Pre-warm the detection model
    func prewarm() async throws

    /// Detect phases across a sequence of frames.
    ///
    /// This method applies temporal smoothing to produce more
    /// consistent phase labels across the swing sequence.
    ///
    /// - Parameters:
    ///   - frames: Array of (sendablePixelBuffer, frameIndex, timestamp)
    ///   - options: Detection options
    /// - Returns: Complete phase sequence with key frames
    func detectSequence(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation,
        options: SwingPhaseDetectionOptions
    ) async throws -> SwingPhaseSequence

    /// Refine an existing sequence of detections using temporal smoothing.
    ///
    /// - Parameters:
    ///   - detections: Existing phase detections
    ///   - options: Detection options
    /// - Returns: Refined phase sequence
    func refineSequence(
        detections: [SwingPhaseDetection],
        options: SwingPhaseDetectionOptions
    ) -> SwingPhaseSequence

    /// Minimum confidence threshold for detections
    var confidenceThreshold: Float { get }
}

// MARK: - SwingPhaseDetectionOptions

/// Options for swing phase detection
public struct SwingPhaseDetectionOptions: Sendable {
    /// Minimum confidence for accepting a detection
    public let confidenceThreshold: Float

    /// Apply temporal smoothing to reduce frame-to-frame jitter
    public let applyTemporalSmoothing: Bool

    /// Window size for temporal smoothing (frames)
    public let smoothingWindowSize: Int

    /// Validate that phases occur in proper sequence
    public let validateSequence: Bool

    /// Default options
    public static let `default` = Self(
        confidenceThreshold: 0.50,
        applyTemporalSmoothing: true,
        smoothingWindowSize: 5,
        validateSequence: true
    )

    /// Options for real-time detection (less smoothing)
    public static let realtime = Self(
        confidenceThreshold: 0.40,
        applyTemporalSmoothing: false,
        smoothingWindowSize: 0,
        validateSequence: false
    )

    public init(
        confidenceThreshold: Float = 0.5,
        applyTemporalSmoothing: Bool = true,
        smoothingWindowSize: Int = 5,
        validateSequence: Bool = true
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.applyTemporalSmoothing = applyTemporalSmoothing
        self.smoothingWindowSize = smoothingWindowSize
        self.validateSequence = validateSequence
    }
}

// MARK: - SwingPhaseServiceError

public enum SwingPhaseServiceError: Error, LocalizedError {
    case modelNotFound
    case modelLoadFailed(any Error)
    case predictionFailed(any Error)
    case invalidInput
    case noDetection(Int)
    case invalidSequence(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotFound:
            "Swing phase detection model not found in bundle"

        case let .modelLoadFailed(error):
            "Failed to load swing phase model: \(error.localizedDescription)"

        case let .predictionFailed(error):
            "Phase prediction failed: \(error.localizedDescription)"

        case .invalidInput:
            "Invalid input frame for phase detection"

        case let .noDetection(frameIndex):
            "No phase detected in frame \(frameIndex)"

        case let .invalidSequence(reason):
            "Invalid swing sequence: \(reason)"
        }
    }
}

// MARK: - YOLOSwingPhaseService

/// Production implementation using YOLOv8 detection model.
///
/// This service uses the trained GolfSwingPhase.mlpackage model to detect
/// swing phases in video frames. The model outputs bounding box detections
/// with class labels corresponding to the 8 swing phases.
///
/// # Model Details
/// - Architecture: YOLOv8n (nano)
/// - Input: 640x640 RGB image
/// - Output: Bounding boxes with phase class labels (1-8)
/// - Training: ~6,800 annotated golf swing images
///
/// # Performance
/// - iPhone 12+: ~10-15ms per frame
/// - iPhone 15 Pro: ~6-10ms per frame
/// - Batch processing uses concurrent execution
///
/// # Temporal Smoothing
/// Raw frame-by-frame detection can produce noisy results.
/// The `detectSequence` method applies temporal smoothing using
/// a sliding window majority vote to produce cleaner phase labels.
@available(iOS 18, macOS 14, watchOS 11, *)
public final class YOLOSwingPhaseService: SwingPhaseService, Sendable {
    // MARK: - Properties

    public let confidenceThreshold: Float
    private let iouThreshold: Float

    /// Thread-safe model loader using actor isolation
    private let modelLoader = SwingPhaseModelLoader()

    // MARK: - Initialization

    /// Create a new swing phase detection service.
    ///
    /// - Parameters:
    ///   - confidenceThreshold: Minimum confidence for detections (default: 0.50)
    ///   - iouThreshold: IoU threshold for NMS (default: 0.45)
    public init(
        confidenceThreshold: Float = 0.50,
        iouThreshold: Float = 0.45
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.iouThreshold = iouThreshold
    }

    // MARK: - SwingPhaseService Implementation

    public func prewarm() async throws {
        _ = try await modelLoader.getModel()
    }

    public func detectPhase(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> SwingPhaseDetection {
        let model = try await modelLoader.getModel()

        // Create Vision request and capture observations
        var observations: [VNObservation] = []
        let request = VNCoreMLRequest(model: model) { request, _ in
            if let results = request.results {
                observations = results
            }
        }
        request.imageCropAndScaleOption = .scaleFill

        // Perform detection
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        try handler.perform([request])

        // Process results using YOLO post-processor
        let postProcessor = YOLOPostProcessor(
            confidenceThreshold: confidenceThreshold,
            iouThreshold: iouThreshold
        )

        guard let result = postProcessor.processSwingPhaseDetections(from: observations) else {
            throw SwingPhaseServiceError.noDetection(frameIndex)
        }

        let detection = SwingPhaseDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            phase: result.phase,
            confidence: result.confidence,
            boundingBox: result.boundingBox,
            allConfidences: result.allConfidences
        )

        // ✅ Phase 3: Transform to display orientation before return
        return transformPhaseDetection(detection, orientation: displayOrientation)
    }

    public func detectSequence(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation,
        options: SwingPhaseDetectionOptions
    ) async throws -> SwingPhaseSequence {
        guard !frames.isEmpty else {
            throw SwingPhaseServiceError.invalidInput
        }

        // Detect phases in all frames concurrently
        let rawDetections = try await withThrowingTaskGroup(
            of: SwingPhaseDetection?.self
        ) { group in
            var results: [SwingPhaseDetection?] = Array(repeating: nil, count: frames.count)

            for frameData in frames {
                // SendablePixelBuffer is explicitly Sendable for safe concurrent processing
                let (sendableBuffer, idx, ts) = frameData

                group.addTask {
                    // Extract underlying CVPixelBuffer for Vision processing
                    let buffer = sendableBuffer.pixelBuffer
                    do {
                        return try await self.detectPhase(
                            in: buffer,
                            frameIndex: idx,
                            timestamp: ts,
                            displayOrientation: displayOrientation
                        )
                    } catch {
                        // Return nil for failed detections (will interpolate)
                        return nil
                    }
                }
            }

            var index = 0
            for try await result in group {
                results[index] = result
                index += 1
            }

            return results
        }

        // Filter and sort
        let sortedDetections = rawDetections
            .compactMap(\.self)
            .sorted { $0.frameIndex < $1.frameIndex }

        return refineSequence(detections: sortedDetections, options: options)
    }

    public func refineSequence(
        detections: [SwingPhaseDetection],
        options: SwingPhaseDetectionOptions
    ) -> SwingPhaseSequence {
        guard !detections.isEmpty else {
            return SwingPhaseSequence(
                detections: [],
                keyFrames: SwingPhases(address: 0, top: 0, impact: 0),
                averageConfidence: 0,
                isValidSequence: false
            )
        }

        // Sort by frame index just in case
        let sortedDetections = detections.sorted { $0.frameIndex < $1.frameIndex }

        // Apply temporal smoothing if requested
        let smoothedDetections: [SwingPhaseDetection] = if options.applyTemporalSmoothing {
            applyTemporalSmoothing(
                to: sortedDetections,
                windowSize: options.smoothingWindowSize
            )
        } else {
            sortedDetections
        }

        // Extract key frames
        let keyFrames = extractKeyFrames(from: smoothedDetections)

        // Validate sequence and attempt correction if invalid
        let isValid: Bool
        let finalDetections: [SwingPhaseDetection]
        if options.validateSequence {
            let validation = SwingPhaseStateMachine.validate(smoothedDetections, correctIfPossible: true)
            isValid = validation.isValid
            // Use corrected sequence if available and original was invalid
            if !validation.isValid, let corrected = validation.correctedSequence {
                finalDetections = corrected
            } else {
                finalDetections = smoothedDetections
            }
        } else {
            isValid = true
            finalDetections = smoothedDetections
        }

        // Re-extract key frames from potentially corrected detections
        let wasCorrected = !isValid && options.validateSequence
        let finalKeyFrames = wasCorrected ? extractKeyFrames(from: finalDetections) : keyFrames

        // Calculate average confidence
        let avgConfidence = finalDetections.reduce(0) { $0 + $1.confidence }
            / Float(finalDetections.count)

        return SwingPhaseSequence(
            detections: finalDetections,
            keyFrames: finalKeyFrames,
            averageConfidence: avgConfidence,
            isValidSequence: isValid
        )
    }

    // MARK: - Private Helpers

    /// Transform phase detection bounding box to display orientation
    private func transformPhaseDetection(
        _ detection: SwingPhaseDetection,
        orientation: VideoOrientation
    ) -> SwingPhaseDetection {
        guard let bbox = detection.boundingBox else { return detection }

        // Transform all 4 corners of the bounding box
        let topLeft = orientation.transformPoint(CGPoint(x: bbox.minX, y: bbox.maxY))
        let topRight = orientation.transformPoint(CGPoint(x: bbox.maxX, y: bbox.maxY))
        let bottomLeft = orientation.transformPoint(CGPoint(x: bbox.minX, y: bbox.minY))
        let bottomRight = orientation.transformPoint(CGPoint(x: bbox.maxX, y: bbox.minY))

        // Find bounding rect of transformed corners
        let minX = min(topLeft.x, topRight.x, bottomLeft.x, bottomRight.x)
        let maxX = max(topLeft.x, topRight.x, bottomLeft.x, bottomRight.x)
        let minY = min(topLeft.y, topRight.y, bottomLeft.y, bottomRight.y)
        let maxY = max(topLeft.y, topRight.y, bottomLeft.y, bottomRight.y)

        return SwingPhaseDetection(
            frameIndex: detection.frameIndex,
            timestamp: detection.timestamp,
            phase: detection.phase,
            confidence: detection.confidence,
            boundingBox: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY),
            allConfidences: detection.allConfidences
        )
    }

    /// Process Vision observations into phase detection
    private func processObservations(
        _ observations: [VNRecognizedObjectObservation],
        threshold: Float
    ) -> (SwingPhase?, Float, CGRect?, [SwingPhase: Float]) {
        var allConfidences: [SwingPhase: Float] = [:]
        var bestPhase: SwingPhase?
        var bestConfidence: Float = 0
        var bestBoundingBox: CGRect?

        for observation in observations {
            guard observation.confidence >= threshold,
                  let label = observation.labels.first else { continue }

            // Parse phase from label
            guard let phase = SwingPhase(modelLabel: label.identifier) else { continue }

            let confidence = observation.confidence

            // Track all confidences
            allConfidences[phase] = max(allConfidences[phase] ?? 0, confidence)

            // Track best
            if confidence > bestConfidence {
                bestConfidence = confidence
                bestPhase = phase
                bestBoundingBox = observation.boundingBox
            }
        }

        return (bestPhase, bestConfidence, bestBoundingBox, allConfidences)
    }

    /// Apply temporal smoothing using sliding window majority vote
    private func applyTemporalSmoothing(
        to detections: [SwingPhaseDetection],
        windowSize: Int
    ) -> [SwingPhaseDetection] {
        guard windowSize > 1 else { return detections }

        let halfWindow = windowSize / 2

        return detections.enumerated().map { index, detection in
            let startIdx = max(0, index - halfWindow)
            let endIdx = min(detections.count - 1, index + halfWindow)

            // Collect phases in window with confidence weighting
            var phaseVotes: [SwingPhase: Float] = [:]
            for i in startIdx ... endIdx {
                let d = detections[i]
                phaseVotes[d.phase] = (phaseVotes[d.phase] ?? 0) + d.confidence
            }

            // Find majority phase
            guard let majorityPhase = phaseVotes.max(by: { $0.value < $1.value })?.key else {
                return detection
            }

            // If majority differs from original, update with reduced confidence
            if majorityPhase != detection.phase {
                return SwingPhaseDetection(
                    frameIndex: detection.frameIndex,
                    timestamp: detection.timestamp,
                    phase: majorityPhase,
                    confidence: detection.confidence * 0.9, // Slight penalty for smoothing
                    boundingBox: detection.boundingBox,
                    allConfidences: detection.allConfidences
                )
            }

            return detection
        }
    }

    /// Extract key phase frame indices for SwingPhases struct
    private func extractKeyFrames(from detections: [SwingPhaseDetection]) -> SwingPhases {
        /// Find the highest confidence detection for each key phase
        func findBestFrame(for phase: SwingPhase) -> Int? {
            detections
                .filter { $0.phase == phase }
                .max { $0.confidence < $1.confidence }?
                .frameIndex
        }

        /// Find first/last occurrence for boundary phases
        func findFirstFrame(for phase: SwingPhase) -> Int? {
            detections.first { $0.phase == phase }?.frameIndex
        }

        func findLastFrame(for phase: SwingPhase) -> Int? {
            detections.last { $0.phase == phase }?.frameIndex
        }

        // Extract key frames with fallbacks
        let address = findFirstFrame(for: .address) ?? detections.first?.frameIndex ?? 0
        let top = findBestFrame(for: .top) ?? findLastFrame(for: .midBackswing) ?? address + 1
        let impact = findBestFrame(for: .impact) ?? findFirstFrame(for: .followThrough) ?? top + 1

        return SwingPhases(
            address: address,
            toeUp: findBestFrame(for: .toeUp),
            midBackswing: findBestFrame(for: .midBackswing),
            top: top,
            midDownswing: findBestFrame(for: .midDownswing),
            impact: impact,
            followThrough: findBestFrame(for: .followThrough),
            finish: findLastFrame(for: .finish)
        )
    }

    /// Validate that phases occur in proper temporal order using state machine.
    ///
    /// Uses `SwingPhaseStateMachine` to validate all transitions, not just key phases.
    /// This provides better data quality by catching invalid phase sequences early.
    private func validatePhaseSequence(_ detections: [SwingPhaseDetection]) -> Bool {
        let result = SwingPhaseStateMachine.validate(detections)
        return result.isValid
    }

    /// Get detailed validation result for a phase sequence.
    ///
    /// Use this when you need more information about what went wrong
    /// or want to apply corrections.
    public func validatePhaseSequenceDetailed(
        _ detections: [SwingPhaseDetection],
        correctIfPossible: Bool = false
    ) -> SwingPhaseStateMachine.ValidationResult {
        SwingPhaseStateMachine.validate(detections, correctIfPossible: correctIfPossible)
    }

    /// Legacy validation (simplified check for key phases only)
    @available(*, deprecated, renamed: "validatePhaseSequence")
    private func validatePhaseSequenceLegacy(_ detections: [SwingPhaseDetection]) -> Bool {
        // Check that we have the key phases
        let phases = detections.map(\.phase)

        let hasAddress = phases.contains(.address)
        let hasTop = phases.contains(.top)
        let hasImpact = phases.contains(.impact)

        guard hasAddress, hasTop, hasImpact else {
            return false
        }

        // Check temporal ordering of key phases
        guard let addressIdx = detections.firstIndex(where: { $0.phase == .address }),
              let topIdx = detections.firstIndex(where: { $0.phase == .top }),
              let impactIdx = detections.firstIndex(where: { $0.phase == .impact }) else {
            return false
        }

        // Address should come before top, top before impact
        return addressIdx < topIdx && topIdx < impactIdx
    }
}

// MARK: - SwingPhaseModelLoader

/// Thread-safe model loader for swing phase detection
@available(iOS 18, macOS 14, watchOS 11, *)
private actor SwingPhaseModelLoader {
    /// Note: VNCoreMLModel is not Sendable in current SDK, but is immutable and thread-safe
    /// Actor isolation provides safe concurrent access without nonisolated(unsafe)
    private var cachedModel: VNCoreMLModel?

    /// Get the resource bundle for FlushedGolfCore
    private static var resourceBundle: Bundle {
        #if SWIFT_PACKAGE
            return Bundle.module
        #else
            return Bundle(for: YOLOSwingPhaseService.self)
        #endif
    }

    func getModel() throws -> VNCoreMLModel {
        if let model = cachedModel {
            return model
        }

        // Access Swift Package resources via Bundle.module
        // Models are in FlushedGolfCore package Resources/Models/ directory
        let modelNames = [
            "yolo26_swing_phase_v1",
            "yolo26_phase_v1", // Fallback
            "SwingPhaseClassifier", // Classifier
            "SwingPhaseDetection", // Legacy
        ]

        // Use Bundle.module for Swift Package resources
        let bundle = Self.resourceBundle

        // iOS 26 CoreML configuration following best practices
        let config = MLModelConfiguration()
        config.computeUnits = .all // Use Neural Engine + GPU when available

        // iOS 26: Enable optimizations
        config.allowLowPrecisionAccumulationOnGPU = true

        do {
            // Bundled .mlmodelc first, else the .mlpackage compiled once into the shared cache
            let mlModel = try CoreMLModelCache.loadModel(
                tryingNames: modelNames,
                bundle: bundle,
                configuration: config,
                logger: FGLog.phase
            )
            let vnModel = try VNCoreMLModel(for: mlModel)

            cachedModel = vnModel
            return vnModel
        } catch CoreMLModelCacheError.modelNotFound {
            // Debug: List what's in the bundle
            FGLog.phase.warning("Model not found. Bundle path: \(bundle.bundlePath)")
            if let resourcePath = bundle.resourcePath {
                let contents = try? FileManager.default.contentsOfDirectory(atPath: resourcePath)
                FGLog.phase.debug("Bundle contents: \(contents ?? [])")
            }
            throw SwingPhaseServiceError.modelNotFound
        } catch {
            FGLog.phase.error("Failed to load model: \(error.localizedDescription)")
            throw SwingPhaseServiceError.modelLoadFailed(error)
        }
    }

    /// Clear cached model (for memory pressure)
    func clearCache() {
        cachedModel = nil
    }
}

// MARK: - Factory Extension

@available(iOS 18, macOS 14, watchOS 11, *)
extension SwingPhaseService where Self == YOLOSwingPhaseService {
    /// Create default YOLO-based swing phase service
    public static var yolo: YOLOSwingPhaseService {
        YOLOSwingPhaseService()
    }

    /// Create swing phase service with custom thresholds
    public static func yolo(
        confidenceThreshold: Float,
        iouThreshold: Float = 0.45
    ) -> YOLOSwingPhaseService {
        YOLOSwingPhaseService(
            confidenceThreshold: confidenceThreshold,
            iouThreshold: iouThreshold
        )
    }
}

// MARK: - CVPixelBuffer Sendable Conformance

// Note: CVPixelBuffer Sendable conformance is declared in ClubDetectionService.swift
// to avoid duplicate conformance errors
