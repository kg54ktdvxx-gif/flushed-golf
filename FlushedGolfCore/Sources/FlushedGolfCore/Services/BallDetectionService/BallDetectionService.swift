// MARK: - BallDetectionService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - YOLOv8 detection-based ball tracking
// V2: Add ball flight trajectory estimation
// V3: Add impact detection and ball speed estimation

import CoreImage
import CoreML
import CoreVideo
import Foundation
@preconcurrency import Vision

// MARK: - BallDetection

/// Detected golf ball in a single frame
public struct BallDetection: Sendable, Codable, Identifiable {
    public let id: UUID

    /// Frame index in the video
    public let frameIndex: Int

    /// Timestamp in the video
    public let timestamp: TimeInterval

    /// Bounding box in normalized coordinates (0-1)
    /// Origin is top-left (Storage coordinate system)
    public let boundingBox: CGRect

    /// Detection confidence (0-1)
    public let confidence: Float

    /// Center point of the ball
    public var center: CGPoint {
        CGPoint(x: boundingBox.midX, y: boundingBox.midY)
    }

    /// Estimated ball radius (average of width/height divided by 2)
    public var estimatedRadius: CGFloat {
        (boundingBox.width + boundingBox.height) / 4.0
    }

    // MARK: - Initialization

    public init(
        frameIndex: Int,
        timestamp: TimeInterval,
        boundingBox: CGRect,
        confidence: Float
    ) {
        self.id = UUID()
        self.frameIndex = frameIndex
        self.timestamp = timestamp
        self.boundingBox = boundingBox
        self.confidence = confidence
    }
}

// MARK: - BallTrackingResult

/// Ball tracking result across multiple frames
public struct BallTrackingResult: Sendable {
    /// All ball detections across frames
    public let detections: [BallDetection]

    /// Estimated impact frame (if detected)
    public let impactFrameIndex: Int?

    /// Ball position at address (if detected)
    public let addressPosition: CGPoint?

    /// Ball position at impact (if detected)
    public let impactPosition: CGPoint?

    /// Whether the ball was detected leaving the frame (indicates successful hit)
    public let ballLeftFrame: Bool

    public init(
        detections: [BallDetection],
        impactFrameIndex: Int? = nil,
        addressPosition: CGPoint? = nil,
        impactPosition: CGPoint? = nil,
        ballLeftFrame: Bool = false
    ) {
        self.detections = detections
        self.impactFrameIndex = impactFrameIndex
        self.addressPosition = addressPosition
        self.impactPosition = impactPosition
        self.ballLeftFrame = ballLeftFrame
    }

    /// Get detection for a specific frame
    public func detection(at frameIndex: Int) -> BallDetection? {
        detections.first { $0.frameIndex == frameIndex }
    }

    /// Get detections within a frame range
    public func detections(from startFrame: Int, to endFrame: Int) -> [BallDetection] {
        detections.filter { $0.frameIndex >= startFrame && $0.frameIndex <= endFrame }
    }
}

// MARK: - BallDetectionService

/// Service protocol for detecting golf balls in video frames.
///
/// Ball detection is used for:
/// 1. Tracking ball position during address/setup
/// 2. Detecting ball at impact
/// 3. Estimating ball flight trajectory
/// 4. Validating swing completion (ball left frame)
///
/// **Phase 3**: All detection coordinates are transformed to display orientation before return.
public protocol BallDetectionService: Sendable {
    /// Detect ball in a single frame.
    ///
    /// **Phase 3**: Coordinates are transformed to display orientation.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The video frame
    ///   - frameIndex: Index of the frame
    ///   - timestamp: Timestamp of the frame
    ///   - displayOrientation: Display orientation for coordinate transformation (.portrait, .landscapeLeft, etc.)
    /// - Returns: Ball detection if found (coordinates in display space), nil otherwise
    func detectBall(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> BallDetection?

    /// Pre-warm the detection model
    func prewarm() async throws

    /// Detect balls across multiple frames.
    ///
    /// **Phase 3**: Coordinates are transformed to display orientation.
    ///
    /// - Parameters:
    ///   - frames: Array of (sendablePixelBuffer, frameIndex, timestamp)
    ///   - displayOrientation: Display orientation for coordinate transformation
    /// - Returns: Array of detections in display space (may be fewer than input if ball not detected)
    func detectBalls(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation
    ) async throws -> [BallDetection]

    /// Track ball across a video sequence and analyze.
    ///
    /// This method performs additional analysis like impact detection.
    ///
    /// **Phase 3**: Coordinates are transformed to display orientation.
    ///
    /// - Parameters:
    ///   - frames: Array of (sendablePixelBuffer, frameIndex, timestamp)
    ///   - swingPhases: Optional swing phase info for context
    ///   - displayOrientation: Display orientation for coordinate transformation
    /// - Returns: Complete tracking result with analysis (coordinates in display space)
    func trackBall(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        swingPhases: SwingPhaseInfo?,
        displayOrientation: VideoOrientation
    ) async throws -> BallTrackingResult

    /// Minimum confidence threshold for detections
    var confidenceThreshold: Float { get }
}

// MARK: - SwingPhaseInfo

/// Optional swing phase information for ball tracking context
public struct SwingPhaseInfo: Sendable {
    public let addressFrameIndex: Int?
    public let impactFrameIndex: Int?

    public init(addressFrameIndex: Int?, impactFrameIndex: Int?) {
        self.addressFrameIndex = addressFrameIndex
        self.impactFrameIndex = impactFrameIndex
    }
}

// MARK: - BallDetectionError

public enum BallDetectionError: Error, LocalizedError {
    case modelNotFound
    case modelLoadFailed(any Error)
    case predictionFailed(any Error)
    case invalidInput

    public var errorDescription: String? {
        switch self {
        case .modelNotFound:
            "Golf ball detection model not found"

        case let .modelLoadFailed(error):
            "Failed to load ball detection model: \(error.localizedDescription)"

        case let .predictionFailed(error):
            "Ball detection prediction failed: \(error.localizedDescription)"

        case .invalidInput:
            "Invalid input frame for ball detection"
        }
    }
}

// MARK: - YOLOBallDetectionService

/// Production implementation using YOLOv8 detection model.
///
/// This service uses the trained GolfBallDetection.mlpackage model
/// to detect golf balls in video frames.
///
/// # iOS 26 / Swift 6.2 Compliance
/// - Uses actor-based model loading for thread safety
/// - All types are Sendable for safe concurrency
/// - Uses `.computeUnits = .all` for Neural Engine optimization
///
/// - Note: Ball detection is phone-only (not watchOS) due to:
///   - No camera on Apple Watch
///   - Limited Neural Engine capacity
///   - Battery constraints
@available(iOS 18, macOS 14, *)
public final class YOLOBallDetectionService: BallDetectionService, Sendable {
    /// Whether a ball detection model is in the app. None has shipped since the models were lost
    /// (Oct 2026), so every detection throws `modelNotFound`.
    public static var isModelBundled: Bool {
        BallModelLoader.isModelBundled
    }

    // MARK: - Properties

    public let confidenceThreshold: Float
    private let iouThreshold: Float
    private let maxConcurrency: Int

    /// Model loaded lazily using an actor for thread safety
    private let modelLoader = BallModelLoader()

    // MARK: - Initialization

    /// Create a new ball detection service.
    ///
    /// - Parameters:
    ///   - confidenceThreshold: Minimum confidence for detections (default: 0.25)
    ///   - iouThreshold: IoU threshold for non-max suppression (default: 0.45)
    ///   - maxConcurrency: Maximum number of concurrent frame processing tasks (default: 4)
    public init(
        confidenceThreshold: Float = 0.25,
        iouThreshold: Float = 0.45,
        maxConcurrency: Int = 4
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.iouThreshold = iouThreshold
        self.maxConcurrency = maxConcurrency
    }

    // MARK: - BallDetectionService Implementation

    public func prewarm() async throws {
        try await modelLoader.prewarm()
    }

    /// **Phase 3**: Coordinates are transformed to display orientation before return
    ///
    /// Uses MLModel directly with custom feature provider to pass iouThreshold and
    /// confidenceThreshold parameters that the built-in NMS layer requires.
    public func detectBall(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> BallDetection? {
        // Validate pixel buffer format and dimensions before inference
        let validatedBuffer = try PixelBufferValidation.validate(pixelBuffer)

        // Resize pixel buffer to 640x640 for model input
        guard let resizedBuffer = resizePixelBuffer(validatedBuffer, to: CGSize(width: 640, height: 640)) else {
            FGLog.ball.error("⚾ Failed to resize pixel buffer to 640x640")
            throw BallDetectionError.invalidInput
        }

        // Convert to CGImage for MLFeatureValue
        guard let cgImage = resizedBuffer.cgImage else {
            FGLog.ball.error("⚾ Failed to convert pixel buffer to CGImage")
            throw BallDetectionError.invalidInput
        }

        // Run inference through actor (returns parsed Sendable detections)
        let rawDetections = try await modelLoader.predict(
            cgImage: cgImage,
            iouThreshold: Double(iouThreshold),
            confidenceThreshold: Double(confidenceThreshold)
        )

        if frameIndex == 0 {
            FGLog.ball.debug("⚾ Raw detections from model: \(rawDetections.count)")
        }

        if rawDetections.isEmpty {
            if frameIndex == 0 {
                FGLog.ball.debug("⚾ No detections from model (NMS returned 0)")
            }
            return nil
        }

        // Find best ball detection with size/aspect validation
        var bestDetection: BallDetection?
        var bestConfidence: Float = 0

        for raw in rawDetections {
            let x = CGFloat(raw.x)
            let y = CGFloat(raw.y)
            let w = CGFloat(raw.width)
            let h = CGFloat(raw.height)

            // Validate bounds
            guard x >= 0, x <= 1, y >= 0, y <= 1, w > 0, h > 0 else { continue }

            // Size validation for golf balls (small, roughly circular)
            let avgSize = (w + h) / 2
            guard avgSize >= 0.005, avgSize <= 0.15 else { continue }

            // Aspect ratio check (balls should be roughly circular)
            let aspectRatio = w / max(h, 0.001)
            guard aspectRatio >= 0.3, aspectRatio <= 3.0 else { continue }

            if raw.confidence > bestConfidence {
                bestConfidence = raw.confidence
                // Vision coordinate system: origin is bottom-left, y increases upward
                // YOLO coordinates: origin is top-left, y increases downward
                // Convert from YOLO to Vision coordinates
                let visionY = 1.0 - y - h
                bestDetection = BallDetection(
                    frameIndex: frameIndex,
                    timestamp: timestamp,
                    boundingBox: CGRect(x: x, y: visionY, width: w, height: h),
                    confidence: raw.confidence
                )
            }
        }

        if frameIndex == 0 {
            if let det = bestDetection {
                let bboxStr = String(
                    format: "(%.3f, %.3f, %.3f, %.3f)",
                    det.boundingBox.origin.x,
                    det.boundingBox.origin.y,
                    det.boundingBox.width,
                    det.boundingBox.height
                )
                FGLog.ball.debug("⚾ Best detection: conf=\(String(format: "%.3f", det.confidence)), bbox=\(bboxStr)")
            } else {
                FGLog.ball.debug("⚾ No valid ball detections after filtering")
            }
        }

        // ✅ Phase 3: Transform to display orientation before return
        return bestDetection.map { transformBallDetection($0, orientation: displayOrientation) }
    }

    /// Resize a pixel buffer to the target size using Core Image
    private func resizePixelBuffer(_ pixelBuffer: CVPixelBuffer, to size: CGSize) -> CVPixelBuffer? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let scaleX = size.width / ciImage.extent.width
        let scaleY = size.height / ciImage.extent.height
        let scaledImage = ciImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        var outputBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(size.width),
            Int(size.height),
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &outputBuffer
        )

        guard let output = outputBuffer else { return nil }

        let context = CIContext(options: [.useSoftwareRenderer: false])
        context.render(scaledImage, to: output)
        return output
    }

    /// **Phase 3**: Coordinates are transformed to display orientation before return
    public func detectBalls(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation
    ) async throws -> [BallDetection] {
        // Process frames concurrently with limited parallelism to prevent memory pressure
        try await withThrowingTaskGroup(of: (Int, BallDetection?).self) { group in
            var indexedResults: [(Int, BallDetection?)] = []
            indexedResults.reserveCapacity(frames.count)
            var activeCount = 0

            for (index, frameData) in frames.enumerated() {
                // Throttle concurrent tasks
                if activeCount >= maxConcurrency {
                    if let result = try await group.next() {
                        indexedResults.append(result)
                        activeCount -= 1
                    }
                }

                // SendablePixelBuffer is explicitly Sendable and safe to send across tasks
                let (sendableBuffer, idx, ts) = frameData

                group.addTask {
                    let buffer = sendableBuffer.pixelBuffer
                    let detection = try await self.detectBall(
                        in: buffer,
                        frameIndex: idx,
                        timestamp: ts,
                        displayOrientation: displayOrientation
                    )
                    return (index, detection)
                }
                activeCount += 1
            }

            // Collect all remaining results
            while let result = try await group.next() {
                indexedResults.append(result)
            }

            // Sort by original index, extract valid detections, and maintain frame order
            return indexedResults
                .sorted { $0.0 < $1.0 }
                .compactMap(\.1)
        }
    }

    /// **Phase 3**: Coordinates are transformed to display orientation before return
    public func trackBall(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        swingPhases: SwingPhaseInfo?,
        displayOrientation: VideoOrientation
    ) async throws -> BallTrackingResult {
        // Get all detections (already transformed to display orientation)
        let detections = try await detectBalls(in: frames, displayOrientation: displayOrientation)

        guard !detections.isEmpty else {
            return BallTrackingResult(detections: [])
        }

        // Analyze detections for address and impact
        var addressPosition: CGPoint?
        var impactPosition: CGPoint?
        var impactFrameIndex: Int?
        var ballLeftFrame = false

        // 1. Find address position (stable ball before swing starts)
        if let addressFrame = swingPhases?.addressFrameIndex {
            // Precise search near address frame
            if let detection = detections.first(where: { abs($0.frameIndex - addressFrame) <= 3 }) {
                addressPosition = detection.center
            }
        }

        // Fallback: Use the most stable detection in the first 20% of the clip
        if addressPosition == nil {
            let earlyDetections = detections.filter { $0.frameIndex < frames.count / 5 }
            if let first = earlyDetections.sorted(by: { $0.confidence > $1.confidence }).first {
                addressPosition = first.center
            }
        }

        // 2. Detect Impact & Flight
        // If we have an estimated impact frame from biomechanics, we use it as an anchor
        let anchorImpactFrame = swingPhases?.impactFrameIndex

        // Look for ball movement (trajectory) after address
        if let startPos = addressPosition {
            // Filter detections that moving away from address after impact
            let searchStart = anchorImpactFrame ?? 0
            let flightDetections = detections.filter { $0.frameIndex >= searchStart }

            // Find the frame where the ball deviates significantly from address
            // This is likely the impact or immediate post-impact frame
            for detection in flightDetections {
                let dist = hypot(detection.center.x - startPos.x, detection.center.y - startPos.y)
                if dist > 0.05 { // Movement threshold (5% of frame)
                    impactPosition = detection.center
                    impactFrameIndex = detection.frameIndex
                    break
                }
            }
        }

        // 3. Validate "Ball Left Frame"
        // If we have an impact but no detections in the last 10 frames of the sequence,
        // it's a strong signal the ball successfully exited the frame.
        if let impactIdx = impactFrameIndex {
            let lastFramesCount = 5
            let endRange = (frames.count - lastFramesCount) ..< frames.count
            let detectionsNearEnd = detections.filter { endRange.contains($0.frameIndex) }

            if detectionsNearEnd.isEmpty, impactIdx < frames.count - 10 {
                ballLeftFrame = true
            }
        }

        return BallTrackingResult(
            detections: detections,
            impactFrameIndex: impactFrameIndex,
            addressPosition: addressPosition,
            impactPosition: impactPosition,
            ballLeftFrame: ballLeftFrame
        )
    }

    // MARK: - Private Helpers

    /// **Phase 3**: Transform ball detection bounding box to display orientation
    ///
    /// Transforms all 4 corners of the bounding box and recalculates the bounding rect.
    /// This ensures coordinates match the actual video display orientation.
    private func transformBallDetection(
        _ detection: BallDetection,
        orientation: VideoOrientation
    ) -> BallDetection {
        let bbox = detection.boundingBox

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

        return BallDetection(
            frameIndex: detection.frameIndex,
            timestamp: detection.timestamp,
            boundingBox: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY),
            confidence: detection.confidence
        )
    }
}

// MARK: - BallModelLoader

/// Thread-safe model loader and predictor for ball detection
///
/// This loader uses `MLModel` directly because the ball detection models have built-in NMS
/// that requires `iouThreshold` and `confidenceThreshold` inputs. Vision's `VNCoreMLRequest`
/// doesn't pass these parameters, causing empty results.
///
/// Predictions run inside the actor to avoid Sendable issues with MLModel.
@available(iOS 18, macOS 14, *)
private actor BallModelLoader {
    private var cachedModel: MLModel?

    /// Get the resource bundle for FlushedGolfCore
    private static var resourceBundle: Bundle {
        #if SWIFT_PACKAGE
            return Bundle.module
        #else
            return Bundle(for: YOLOBallDetectionService.self)
        #endif
    }

    /// Prewarm the model by loading it
    func prewarm() throws {
        _ = try loadModel()
    }

    /// Raw detection result from model (Sendable)
    struct RawDetection: Sendable {
        let confidence: Float
        let x: Float
        let y: Float
        let width: Float
        let height: Float
    }

    /// Run prediction with the given image and thresholds
    /// Returns array of raw detections (Sendable) parsed from model output
    func predict(
        cgImage: CGImage,
        iouThreshold: Double,
        confidenceThreshold: Double
    ) throws -> [RawDetection] {
        let model = try loadModel()

        // Create feature provider with image and threshold parameters
        let imageFeature = try MLFeatureValue(
            cgImage: cgImage,
            pixelsWide: 640,
            pixelsHigh: 640,
            pixelFormatType: kCVPixelFormatType_32BGRA,
            options: nil
        )
        let features: [String: MLFeatureValue] = [
            "image": imageFeature,
            "iouThreshold": MLFeatureValue(double: iouThreshold),
            "confidenceThreshold": MLFeatureValue(double: confidenceThreshold)
        ]
        let featureProvider = try MLDictionaryFeatureProvider(dictionary: features)

        // Run inference synchronously within actor context
        let output = try model.prediction(from: featureProvider)

        // Extract confidence and coordinates arrays
        guard let confidenceArray = output.featureValue(for: "confidence")?.multiArrayValue,
              let coordinatesArray = output.featureValue(for: "coordinates")?.multiArrayValue else {
            return []
        }

        let confShape = confidenceArray.shape.map(\.intValue)
        let numDetections = confShape[0]

        if numDetections == 0 {
            return []
        }

        // Parse detections from output arrays
        var detections: [RawDetection] = []
        detections.reserveCapacity(numDetections)

        let confPointer = confidenceArray.dataPointer.assumingMemoryBound(to: Float.self)
        let coordPointer = coordinatesArray.dataPointer.assumingMemoryBound(to: Float.self)

        for i in 0 ..< numDetections {
            // Find max confidence across all 80 COCO classes for this detection
            var maxClassConf: Float = 0
            for c in 0 ..< 80 {
                let conf = confPointer[i * 80 + c]
                if conf > maxClassConf {
                    maxClassConf = conf
                }
            }

            // Skip low confidence
            guard maxClassConf >= Float(confidenceThreshold) else { continue }

            // Extract coordinates [x, y, width, height] in normalized format
            let x = coordPointer[i * 4 + 0]
            let y = coordPointer[i * 4 + 1]
            let w = coordPointer[i * 4 + 2]
            let h = coordPointer[i * 4 + 3]

            detections.append(RawDetection(confidence: maxClassConf, x: x, y: y, width: w, height: h))
        }

        return detections
    }

    /// The ball models this service can load, in order of preference
    static let modelNames = ["yolo26_ball_detection_v1", "yolo26_ball_v1", "GolfBallDetection"]

    /// Whether any of them is in the app, compiled or as a package
    static var isModelBundled: Bool {
        modelNames.contains { CoreMLModelCache.isBundled($0, bundle: resourceBundle) }
    }

    private func loadModel() throws -> MLModel {
        if let model = cachedModel {
            return model
        }

        do {
            let mlModel = try CoreMLModelCache.loadModel(
                tryingNames: Self.modelNames,
                bundle: Self.resourceBundle,
                logger: FGLog.ball
            )
            cachedModel = mlModel
            return mlModel
        } catch {
            FGLog.ball.error("Ball detection model failed to load: \(error.localizedDescription)")
            throw BallDetectionError.modelNotFound
        }
    }
}

// MARK: - CVPixelBuffer extension for CGImage conversion

extension CVPixelBuffer {
    /// Convert CVPixelBuffer to CGImage for MLFeatureValue
    fileprivate var cgImage: CGImage? {
        let ciImage = CIImage(cvPixelBuffer: self)
        let context = CIContext(options: nil)
        return context.createCGImage(ciImage, from: ciImage.extent)
    }
}

// MARK: - Factory Extension

extension BallDetectionService where Self == YOLOBallDetectionService {
    /// Create default YOLO-based ball detection service
    public static var yolo: YOLOBallDetectionService {
        YOLOBallDetectionService()
    }

    /// Create ball detection service with custom thresholds
    public static func yolo(
        confidenceThreshold: Float,
        iouThreshold: Float = 0.5
    ) -> YOLOBallDetectionService {
        YOLOBallDetectionService(
            confidenceThreshold: confidenceThreshold,
            iouThreshold: iouThreshold
        )
    }
}
