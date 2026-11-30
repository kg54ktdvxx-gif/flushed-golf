// MARK: - ClubDetectionService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - YOLOv8 segmentation-based club detection
// V2: Add tracking across frames (Kalman filter)
// V3: Add club head speed estimation

import CoreImage
import CoreML
import CoreVideo
import Foundation
@preconcurrency import Vision

// MARK: - ClubComponent

/// Detected golf club component
public struct ClubComponent: Sendable, Codable {
    /// Component type
    public let type: ClubComponentType

    /// Bounding box in normalized coordinates (0-1).
    /// COORDINATE SPACE: Display space — after pipeline orientation transform.
    public let boundingBox: CGRect

    /// Segmentation mask (optional, for detailed outline)
    /// Note: Not encoded - CGImage is not Codable
    public let mask: CGImage?

    /// Detection confidence (0-1)
    public let confidence: Float

    /// Center point of the component
    public var center: CGPoint {
        CGPoint(x: boundingBox.midX, y: boundingBox.midY)
    }

    // MARK: - Initialization

    public init(
        type: ClubComponentType,
        boundingBox: CGRect,
        mask: CGImage?,
        confidence: Float
    ) {
        self.type = type
        self.boundingBox = boundingBox
        self.mask = mask
        self.confidence = confidence
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case type
        case boundingBox
        case confidence
        // mask is not included - CGImage is not Codable
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(ClubComponentType.self, forKey: .type)
        boundingBox = try container.decode(CGRect.self, forKey: .boundingBox)
        confidence = try container.decode(Float.self, forKey: .confidence)
        mask = nil // Mask not persisted
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encode(boundingBox, forKey: .boundingBox)
        try container.encode(confidence, forKey: .confidence)
        // mask is not encoded
    }
}

// MARK: - ClubComponentType

/// Types of club components detected
public enum ClubComponentType: String, CaseIterable, Sendable, Codable {
    case clubHead = "club-head"
    case shaft
    case grip
    /// The box the detector drew round the whole club, from the grip to the head. When the head
    /// is off the picture the detector still marks a "head", on the shaft a little inside the
    /// edge, and only this box, which runs to the edge, says the club is cut off (`ClubInFrame`).
    case whole = "club"

    public var displayName: String {
        switch self {
        case .clubHead: "Club Head"
        case .shaft: "Shaft"
        case .grip: "Grip"
        case .whole: "Whole Club"
        }
    }
}

// MARK: - ClubDetectionSource

/// Which detection tier produced this club detection.
public enum ClubDetectionSource: String, Sendable, Codable {
    case yolo // Tier 1: YOLO-Pose keypoint model
    case visionTracker // Tier 2: VNTrackObjectRequest
    case opticalFlow // Tier 3: VNGenerateOpticalFlowRequest (Pass 1 real-time)
    case vtOpticalFlow // Tier 3b: VTFrameProcessor bidirectional optical flow (Pass 2 gap fill)
    case interpolated // Tier 4: TemporalClubInterpolator (cubic Hermite spline gap fill)
    case kalmanPredicted // Tier 5: pure Kalman extrapolation (no measurement, model-only prediction)
    /// Seen in what changes between frames on a still camera (`MotionHeadFinder`): a measurement,
    /// like the detector's own head, where the detector missed the club or was on something else
    case motion

    /// The head was seen on this frame: found by the detector, followed by the tracker, or seen in
    /// what moved between frames. Filled-in and predicted heads were made up from the frames
    /// around them; the checks from behind count how many of each they read (25 Nov 2026).
    public var isSeen: Bool {
        switch self {
        case .yolo, .visionTracker, .motion: true
        case .opticalFlow, .vtOpticalFlow, .interpolated, .kalmanPredicted: false
        }
    }
}

// MARK: - ClubDetection

/// Complete club detection result for a single frame
public struct ClubDetection: Sendable, Codable {
    /// Frame index
    public let frameIndex: Int

    /// Timestamp in the video
    public let timestamp: TimeInterval

    /// Detected components
    public let components: [ClubComponent]

    /// Which detection tier produced this result.
    public let source: ClubDetectionSource

    /// Shaft angle in radians from the positive x-axis (counterclockwise).
    /// Derived from RANSAC on shaft mask (segmentation) or least-squares on keypoints (pose).
    /// More stable than centroid-based angle estimation.
    public let shaftAngle: CGFloat?

    /// Club type detected by the v4 multi-class model (driver, iron, wedge, putter).
    /// `nil` when using the v3 single-class model or non-YOLO detection tiers.
    public let detectedClubType: ClubType?

    /// Club head if detected
    public var clubHead: ClubComponent? {
        components.first { $0.type == .clubHead }
    }

    /// Shaft if detected
    public var shaft: ClubComponent? {
        components.first { $0.type == .shaft }
    }

    /// Grip if detected
    /// The box round the whole club, when the detector proposed this club
    public var wholeClub: ClubComponent? {
        components.first { $0.type == .whole }
    }

    public var grip: ClubComponent? {
        components.first { $0.type == .grip }
    }

    /// Whether a complete club was detected
    public var isCompleteClub: Bool {
        clubHead != nil && shaft != nil
    }

    // MARK: - Initialization

    public init(
        frameIndex: Int,
        timestamp: TimeInterval,
        components: [ClubComponent],
        shaftAngle: CGFloat? = nil,
        source: ClubDetectionSource = .yolo,
        detectedClubType: ClubType? = nil
    ) {
        self.frameIndex = frameIndex
        self.timestamp = timestamp
        self.components = components
        self.shaftAngle = shaftAngle
        self.source = source
        self.detectedClubType = detectedClubType
    }

    // MARK: - Codable (Backward Compatibility)

    private enum CodingKeys: String, CodingKey {
        case frameIndex
        case timestamp
        case components
        case shaftAngle
        case source
        case detectedClubType
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        frameIndex = try container.decode(Int.self, forKey: .frameIndex)
        timestamp = try container.decode(TimeInterval.self, forKey: .timestamp)
        components = try container.decode([ClubComponent].self, forKey: .components)
        shaftAngle = try container.decodeIfPresent(CGFloat.self, forKey: .shaftAngle)
        source = try container.decodeIfPresent(ClubDetectionSource.self, forKey: .source) ?? .yolo
        detectedClubType = try container.decodeIfPresent(ClubType.self, forKey: .detectedClubType)
    }
}

// MARK: - ClubDetectionService

/// Service protocol for detecting golf clubs in video frames.
///
/// **Phase 3**: All detection coordinates are transformed to display orientation before return.
public protocol ClubDetectionService: Sendable {
    /// Detect club components in a single frame.
    ///
    /// **Phase 3**: Coordinates are transformed to display orientation.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The video frame
    ///   - frameIndex: Index of the frame
    ///   - timestamp: Timestamp of the frame
    ///   - displayOrientation: Display orientation for coordinate transformation (.portrait, .landscapeLeft, etc.)
    /// - Returns: Detection result with all found components (coordinates in display space)
    func detectClub(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> ClubDetection

    /// Pre-warm the detection model
    func prewarm() async throws

    /// Detect club components across multiple frames.
    ///
    /// **Phase 3**: Coordinates are transformed to display orientation.
    ///
    /// - Parameters:
    ///   - frames: Array of (sendablePixelBuffer, frameIndex, timestamp)
    ///   - displayOrientation: Display orientation for coordinate transformation
    /// - Returns: Array of detection results (coordinates in display space)
    func detectClubs(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation
    ) async throws -> [ClubDetection]

    /// Minimum confidence threshold for detections
    var confidenceThreshold: Float { get }

    /// Detect club with optional wrist position hint for improved resolution.
    ///
    /// When a wrist position is provided, the service may crop the input image
    /// around that region before running inference, increasing the effective
    /// resolution of the club head from ~5-8px to ~20-25px in model input space.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The video frame
    ///   - frameIndex: Index of the frame
    ///   - timestamp: Timestamp of the frame
    ///   - displayOrientation: Display orientation for coordinate transformation
    ///   - wristPosition: Wrist midpoint in display-space normalized coordinates (top-left origin).
    ///     Typically the midpoint of left+right wrist from the previous frame's pose.
    /// - Returns: Detection result with all found components (coordinates in display space)
    func detectClub(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation,
        wristPosition: CGPoint?
    ) async throws -> ClubDetection

    /// Every club the detector proposes on the frame, the most confident first.
    ///
    /// The first is what `detectClub` returns (it may have no components: nothing was found).
    /// The rest are other clubs it proposed, each with a head, for the motion stage to decide
    /// between (`MotionHeadStage`). A service that keeps one proposal returns just that one.
    func detectClubProposals(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation,
        wristPosition: CGPoint?
    ) async throws -> [ClubDetection]
}

public extension ClubDetectionService {
    /// One proposal: the detection itself
    func detectClubProposals(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation,
        wristPosition: CGPoint?
    ) async throws -> [ClubDetection] {
        try await [detectClub(
            in: pixelBuffer, frameIndex: frameIndex, timestamp: timestamp,
            displayOrientation: displayOrientation, wristPosition: wristPosition
        )]
    }
}

// MARK: - Default wrist-guided crop implementation

extension ClubDetectionService {
    /// Default: ignore wrist position, delegate to standard detection
    public func detectClub(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation,
        wristPosition: CGPoint?
    ) async throws -> ClubDetection {
        try await detectClub(
            in: pixelBuffer,
            frameIndex: frameIndex,
            timestamp: timestamp,
            displayOrientation: displayOrientation
        )
    }
}

// MARK: - ClubDetectionError

public enum ClubDetectionError: Error, LocalizedError {
    case modelNotFound
    case modelLoadFailed(any Error)
    case predictionFailed(any Error)
    case invalidInput

    public var errorDescription: String? {
        switch self {
        case .modelNotFound:
            "Golf club detection model not found"

        case let .modelLoadFailed(error):
            "Failed to load model: \(error.localizedDescription)"

        case let .predictionFailed(error):
            "Prediction failed: \(error.localizedDescription)"

        case .invalidInput:
            "Invalid input frame"
        }
    }
}

// MARK: - YOLOClubDetectionService

/// Production implementation using YOLOv8 segmentation model.
///
/// This service uses the trained GolfClubSegmentation.mlpackage model
/// to detect club head, shaft, and grip in video frames.
///
/// - Note: This service loads the model lazily on first use.
@available(iOS 18, macOS 14, watchOS 11, *)
public final class YOLOClubDetectionService: ClubDetectionService, Sendable {
    /// Whether a club segmentation model is in the app. None has shipped since the models were lost
    /// (Oct 2026); the keypoint model (`YOLOPoseClubDetectionService`) is what the app uses.
    public static var isModelBundled: Bool {
        ModelLoader.isModelBundled
    }

    // MARK: - Properties

    public let confidenceThreshold: Float
    private let iouThreshold: Float

    /// Model loaded lazily using an actor for thread safety
    private let modelLoader = ModelLoader()

    // MARK: - Initialization

    /// Create a new club detection service.
    ///
    /// - Parameters:
    ///   - confidenceThreshold: Minimum confidence for detections (default: 0.30)
    ///     Raised from 0.25 to reduce false positives (hands/body detected as club)
    ///   - iouThreshold: IoU threshold for non-max suppression (default: 0.45)
    public init(
        confidenceThreshold: Float = 0.30,
        iouThreshold: Float = 0.45
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.iouThreshold = iouThreshold
    }

    // MARK: - ClubDetectionService Implementation

    public func prewarm() async throws {
        _ = try await modelLoader.getModel()
    }

    /// **Phase 3**: Coordinates are transformed to display orientation before return
    public func detectClub(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> ClubDetection {
        let model = try await modelLoader.getModel()

        // Create Vision request
        // NOTE: This legacy segmentation service still uses .scaleFill because the segmentation
        // model was trained with scaleFill preprocessing. The primary YOLOPoseClubDetectionService
        // uses .scaleFit with LetterboxParams correction (matches YOLO-Pose training pipeline).
        // This service is only used as a fallback when keypoint detection is unavailable.
        var observations: [VNObservation] = []
        let request = VNCoreMLRequest(model: model) { request, _ in
            if let results = request.results {
                observations = results
            }
        }
        request.imageCropAndScaleOption = .scaleFill

        // Apply orientation to pixel buffer before inference (same pattern as primary service).
        let imageOrientation = displayOrientation.toCGImagePropertyOrientation
        let handler: VNImageRequestHandler
        if imageOrientation != .up {
            let ciImage = CIImage(cvPixelBuffer: pixelBuffer).oriented(imageOrientation)
            handler = VNImageRequestHandler(ciImage: ciImage, orientation: .up, options: [:])
        } else {
            handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        }
        try handler.perform([request])

        // Process results using YOLO post-processor
        let postProcessor = YOLOPostProcessor(
            confidenceThreshold: confidenceThreshold,
            iouThreshold: iouThreshold
        )
        let components = postProcessor.processClubDetections(from: observations)

        // Compute shaft angle via RANSAC on shaft mask if available
        let shaftAngle: CGFloat? = if let shaftMask = components.first(where: { $0.type == .shaft })?.mask {
            postProcessor.ransacShaftAngle(from: shaftMask)
        } else {
            nil
        }

        let detection = ClubDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            components: components,
            shaftAngle: shaftAngle
        )

        // When pre-rotated, coordinates are already in display space
        if imageOrientation != .up {
            return detection
        }
        return transformClubDetection(detection, orientation: displayOrientation)
    }

    /// **Phase 3**: Coordinates are transformed to display orientation before return
    public func detectClubs(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation
    ) async throws -> [ClubDetection] {
        // Process frames concurrently with limited parallelism
        try await withThrowingTaskGroup(of: ClubDetection.self) { group in
            var results: [ClubDetection] = []
            results.reserveCapacity(frames.count)

            for frameData in frames {
                // SendablePixelBuffer is explicitly Sendable and safe to send across tasks
                let (sendableBuffer, idx, ts) = frameData

                group.addTask {
                    // Extract underlying CVPixelBuffer for Vision processing
                    let buffer = sendableBuffer.pixelBuffer
                    return try await self.detectClub(
                        in: buffer,
                        frameIndex: idx,
                        timestamp: ts,
                        displayOrientation: displayOrientation
                    )
                }
            }

            for try await detection in group {
                results.append(detection)
            }

            // Sort by frame index
            return results.sorted { $0.frameIndex < $1.frameIndex }
        }
    }

    // MARK: - Private Helpers

    /// **Phase 3**: Transform club detection coordinates to display orientation
    ///
    /// Transforms all component bounding boxes and recalculates positions.
    /// This ensures coordinates match the actual video display orientation.
    private func transformClubDetection(
        _ detection: ClubDetection,
        orientation: VideoOrientation
    ) -> ClubDetection {
        // Transform all components
        let transformedComponents = detection.components.map { component in
            transformClubComponent(component, orientation: orientation)
        }

        return ClubDetection(
            frameIndex: detection.frameIndex,
            timestamp: detection.timestamp,
            components: transformedComponents,
            shaftAngle: detection.shaftAngle,
            source: detection.source,
            detectedClubType: detection.detectedClubType
        )
    }

    /// Transform a single club component's bounding box
    private func transformClubComponent(
        _ component: ClubComponent,
        orientation: VideoOrientation
    ) -> ClubComponent {
        let bbox = component.boundingBox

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

        return ClubComponent(
            type: component.type,
            boundingBox: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY),
            mask: transformMask(component.mask, orientation: orientation),
            confidence: component.confidence
        )
    }

    /// Transform a segmentation mask to match display orientation
    private func transformMask(_ mask: CGImage?, orientation: VideoOrientation) -> CGImage? {
        guard let mask else { return nil }
        if !orientation.requiresTransform { return mask }

        let width = mask.width
        let height = mask.height

        var transform = CGAffineTransform.identity
        var newSize = CGSize(width: width, height: height)

        switch orientation {
        case .portrait:
            return mask
        case .portraitUpsideDown:
            transform = transform.translatedBy(x: CGFloat(width), y: CGFloat(height))
            transform = transform.rotated(by: .pi)
        case .landscapeLeft:
            newSize = CGSize(width: height, height: width)
            transform = transform.translatedBy(x: 0, y: CGFloat(width))
            transform = transform.rotated(by: -.pi / 2)
        case .landscapeRight:
            newSize = CGSize(width: height, height: width)
            transform = transform.translatedBy(x: CGFloat(height), y: 0)
            transform = transform.rotated(by: .pi / 2)
        }

        guard let colorSpace = mask.colorSpace,
              let context = CGContext(
                  data: nil,
                  width: Int(newSize.width),
                  height: Int(newSize.height),
                  bitsPerComponent: mask.bitsPerComponent,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: mask.bitmapInfo.rawValue
              ) else {
            return mask
        }

        context.concatenate(transform)
        context.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))

        return context.makeImage()
    }
}

// MARK: - ModelLoader

/// Thread-safe model loader
@available(iOS 18, macOS 14, watchOS 11, *)
private actor ModelLoader {
    /// The segmentation models, in order of preference: YOLO26 v2 (300 epochs, Feb 2026), then YOLOv8
    static let modelNames = ["yolo26_club_v2", "GolfClubSegmentation"]

    /// Whether any of them is in the app
    static var isModelBundled: Bool {
        modelNames.contains { CoreMLModelCache.isBundled($0, bundle: resourceBundle) }
    }

    /// Note: VNCoreMLModel is not Sendable in current SDK, but is immutable and thread-safe
    /// Actor isolation provides safe concurrent access without nonisolated(unsafe)
    private var cachedModel: VNCoreMLModel?

    /// Get the resource bundle for FlushedGolfCore
    private static var resourceBundle: Bundle {
        #if SWIFT_PACKAGE
            return Bundle.module
        #else
            return Bundle(for: YOLOClubDetectionService.self)
        #endif
    }

    func getModel() throws -> VNCoreMLModel {
        if let model = cachedModel {
            return model
        }

        // Models are in FlushedGolfCore package Resources/Models/ directory
        // YOLO26 class mapping verified via track_swing.swift testing:
        // Class 0 = grip, Class 1 = shaft, Class 2 = club-head
        // 43% faster CPU inference vs YOLOv8 (critical for watchOS)
        let modelNames = Self.modelNames

        // iOS 26 CoreML configuration following best practices
        let config = MLModelConfiguration()
        config.computeUnits = .all // Use Neural Engine + GPU when available

        // iOS 26: Enable optimizations
        config.allowLowPrecisionAccumulationOnGPU = true

        do {
            // Bundled .mlmodelc first, else the .mlpackage compiled once into the shared cache
            let mlModel = try CoreMLModelCache.loadModel(
                tryingNames: modelNames,
                bundle: Self.resourceBundle,
                configuration: config,
                logger: FGLog.club
            )
            let vnModel = try VNCoreMLModel(for: mlModel)

            cachedModel = vnModel
            return vnModel
        } catch CoreMLModelCacheError.modelNotFound {
            throw ClubDetectionError.modelNotFound
        } catch {
            FGLog.club.error("Failed to load model: \(error.localizedDescription)")
            throw ClubDetectionError.modelLoadFailed(error)
        }
    }
}

//
// This service uses SendablePixelBuffer (defined in Utilities/SendablePixelBuffer.swift)
// for safe concurrent frame processing. See that file for detailed safety documentation.

// MARK: - LetterboxParams

/// Describes the letterbox padding applied when fitting an image into a square model input.
/// Used to convert model-space coordinates back to original image coordinates when
/// using `.scaleFit` (which preserves aspect ratio via padding).
public struct LetterboxParams {
    /// Normalized padding on the x-axis (0-1, each side)
    public let padXNorm: CGFloat
    /// Normalized padding on the y-axis (0-1, each side)
    public let padYNorm: CGFloat
    /// Fraction of model input occupied by image on the x-axis
    public let scaleXNorm: CGFloat
    /// Fraction of model input occupied by image on the y-axis
    public let scaleYNorm: CGFloat

    public init(imageWidth: Int, imageHeight: Int, modelInputSize: CGFloat = 640) {
        let scaleX = modelInputSize / CGFloat(imageWidth)
        let scaleY = modelInputSize / CGFloat(imageHeight)
        let scale = min(scaleX, scaleY)

        let scaledW = CGFloat(imageWidth) * scale
        let scaledH = CGFloat(imageHeight) * scale

        self.padXNorm = (modelInputSize - scaledW) / (2 * modelInputSize)
        self.padYNorm = (modelInputSize - scaledH) / (2 * modelInputSize)
        self.scaleXNorm = scaledW / modelInputSize
        self.scaleYNorm = scaledH / modelInputSize
    }

    /// Whether any padding was applied (false for square inputs)
    var hasPadding: Bool {
        padXNorm > 0.001 || padYNorm > 0.001
    }

    /// Convert a normalized model-space rect to original image normalized coordinates.
    /// Clamps output to [0, 1] to handle detections in the padding zone.
    func toOriginal(_ rect: CGRect) -> CGRect {
        let x = max(0, (rect.origin.x - padXNorm) / scaleXNorm)
        let y = max(0, (rect.origin.y - padYNorm) / scaleYNorm)
        let maxX = min(1, (rect.origin.x + rect.width - padXNorm) / scaleXNorm)
        let maxY = min(1, (rect.origin.y + rect.height - padYNorm) / scaleYNorm)
        return CGRect(x: x, y: y, width: max(0, maxX - x), height: max(0, maxY - y))
    }

    /// Convert a normalized model-space point to original image normalized coordinates.
    /// Clamps output to [0, 1] to handle detections in the padding zone.
    func toOriginal(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(1, max(0, (point.x - padXNorm) / scaleXNorm)),
            y: min(1, max(0, (point.y - padYNorm) / scaleYNorm))
        )
    }
}

// MARK: - YOLOPoseClubDetectionService

/// How a frame is made ready for the club detector, which looks at a picture 640 px on its long side.
///
/// Measured on 16 Nov 2026 on an iPhone 17 Pro Max, a 5.9 s clip at 240 frames a second: with the
/// whole frame handed to Vision as a Core Image picture the detector took 7.6 ms a call on its own
/// and the analysis about 12 s; shrunk here first, 9.1 s (plain) and 10.2 s (sharp). Handing Vision
/// the frame as it is and letting it turn it was as quick as the plain shrink, and was not kept: it
/// skips Core Image's colour handling, and on the 242 two-camera cut-outs it lost one face-on swing
/// and 3.5% of the detector's face-on heads, with a third more of them contradicted by the motion
/// stage.
public enum ClubFramePreparation: Sendable, Equatable {
    /// The whole frame, turned upright, handed to Vision to shrink (the way until 16 Nov 2026)
    case fullSize
    /// Turned upright and shrunk by Core Image in one step. `sharp` shrinks with a Lanczos filter,
    /// which keeps a thin shaft from breaking up; plain gives the detector what `fullSize` did.
    case shrunk(sharp: Bool)

    public static let standard = ClubFramePreparation.shrunk(sharp: true)
}

/// Draws a frame upright at the club detector's size
final class ClubFrameShrinker: @unchecked Sendable {
    /// The long side of the picture the detector looks at
    static let longSide: CGFloat = 640
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var pool: CVPixelBufferPool?
    private var poolSize = (width: 0, height: 0)

    /// The frame turned upright with its long side at `longSide`, and the upright frame's own size
    func shrunk(_ buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, sharp: Bool) -> (buffer: CVPixelBuffer, fullWidth: Int, fullHeight: Int)? {
        let upright = CIImage(cvPixelBuffer: buffer).oriented(orientation)
        let extent = upright.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = Self.longSide / max(extent.width, extent.height)
        let width = Int((extent.width * scale).rounded()), height = Int((extent.height * scale).rounded())
        let small = sharp
            ? upright.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1.0])
            : upright.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let target = target(width: width, height: height) else { return nil }
        context.render(small, to: target, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (target, Int(extent.width), Int(extent.height))
    }

    /// A buffer of that size from a pool kept for it
    private func target(width: Int, height: Int) -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        if pool == nil || poolSize != (width, height) {
            var made: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ] as CFDictionary, &made)
            pool = made
            poolSize = (width, height)
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        return buffer
    }
}

/// Club detection using YOLO-Pose keypoint model.
///
/// Instead of detecting bounding boxes + segmentation masks, this service
/// uses a YOLO-Pose model that predicts 3 keypoint positions directly:
/// grip, shaft_mid, club_head. This is more robust for tiny/blurred targets
/// because heatmap regression localizes sub-pixel positions and the model
/// learns geometric relationships between club parts.
///
/// The output is backward-compatible: keypoints are wrapped in synthetic
/// bounding boxes so existing overlay and tracking code works unchanged.
@available(iOS 18, macOS 14, watchOS 11, *)
public final class YOLOPoseClubDetectionService: ClubDetectionService, Sendable {
    // MARK: - Properties

    public let confidenceThreshold: Float
    private let iouThreshold: Float

    /// Model loaded lazily using an actor for thread safety
    private let modelLoader = KeypointModelLoader()

    /// How a frame is made ready for the detector
    public let framePreparation: ClubFramePreparation
    private let shrinker = ClubFrameShrinker()

    // MARK: - Initialization

    /// - Parameters:
    ///   - confidenceThreshold: Minimum confidence for detections (default: 0.20).
    ///     Production value set via `AppConfiguration.ML.clubConfidenceThreshold`.
    ///     The pipeline applies additional adaptive thresholding during downswing phases.
    ///   - iouThreshold: IoU threshold for non-max suppression (default: 0.45)
    ///   - framePreparation: How a frame is made ready for the detector
    public init(
        confidenceThreshold: Float = 0.20,
        iouThreshold: Float = 0.45,
        framePreparation: ClubFramePreparation = .standard
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.iouThreshold = iouThreshold
        self.framePreparation = framePreparation
    }

    // MARK: - ClubDetectionService Implementation

    public func prewarm() async throws {
        _ = try await modelLoader.getModel()
    }

    public func detectClub(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation
    ) async throws -> ClubDetection {
        try await detectClubInternal(
            in: pixelBuffer,
            frameIndex: frameIndex,
            timestamp: timestamp,
            displayOrientation: displayOrientation,
            cropRegion: nil
        )
    }

    /// Wrist-guided crop: uses previous frame's wrist position to zoom into the
    /// hand/club region, increasing effective resolution ~3-4× for the YOLO model.
    public func detectClub(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation,
        wristPosition: CGPoint?
    ) async throws -> ClubDetection {
        try await detectClubInternal(
            in: pixelBuffer,
            frameIndex: frameIndex,
            timestamp: timestamp,
            displayOrientation: displayOrientation,
            cropRegion: cropRegion(around: wristPosition, in: pixelBuffer, displayOrientation: displayOrientation)
        )
    }

    /// Every club proposed on the frame, the most confident first
    public func detectClubProposals(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation,
        wristPosition: CGPoint?
    ) async throws -> [ClubDetection] {
        try await detectProposalsInternal(
            in: pixelBuffer,
            frameIndex: frameIndex,
            timestamp: timestamp,
            displayOrientation: displayOrientation,
            cropRegion: cropRegion(around: wristPosition, in: pixelBuffer, displayOrientation: displayOrientation)
        )
    }

    /// The region around the wrists the detector is shown instead of the whole picture; nil
    /// without a wrist position
    private func cropRegion(around wristPosition: CGPoint?, in pixelBuffer: CVPixelBuffer, displayOrientation: VideoOrientation) -> CGRect? {
        guard let wrist = wristPosition else { return nil }
        // Use effective (post-rotation) dimensions for crop region computation.
        // Wrist position is in DISPLAY space (post-orientation, [0,1]), matching the
        // oriented CIImage passed to VNImageRequestHandler.
        let imageOrientation = displayOrientation.toCGImagePropertyOrientation
        let effectiveCropWidth: Int
        let effectiveCropHeight: Int
        if imageOrientation != .up {
            let ciImage = CIImage(cvPixelBuffer: pixelBuffer).oriented(imageOrientation)
            effectiveCropWidth = Int(ciImage.extent.width)
            effectiveCropHeight = Int(ciImage.extent.height)
        } else {
            effectiveCropWidth = CVPixelBufferGetWidth(pixelBuffer)
            effectiveCropHeight = CVPixelBufferGetHeight(pixelBuffer)
        }
        return Self.computeCropRegion(
            wristPosition: wrist,
            bufferWidth: effectiveCropWidth,
            bufferHeight: effectiveCropHeight
        )
    }

    // MARK: - Internal Detection

    /// Core detection logic shared between full-frame and cropped modes.
    ///
    /// - Parameter cropRegion: Optional crop rect in display-space normalized coordinates
    ///   (top-left origin, [0,1]). When provided, sets `regionOfInterest` on the Vision
    ///   request and transforms output coordinates from crop-relative to full-frame.
    private func detectClubInternal(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation,
        cropRegion: CGRect?
    ) async throws -> ClubDetection {
        let proposals = try await detectProposalsInternal(
            in: pixelBuffer, frameIndex: frameIndex, timestamp: timestamp,
            displayOrientation: displayOrientation, cropRegion: cropRegion
        )
        // The first is the detection itself, always there (with no components when nothing was found)
        return proposals[0]
    }

    /// The detection and the other clubs proposed on the frame, the most confident first
    private func detectProposalsInternal(
        in pixelBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: TimeInterval,
        displayOrientation: VideoOrientation,
        cropRegion: CGRect?
    ) async throws -> [ClubDetection] {
        // Validate pixel buffer format and dimensions before inference
        let validatedBuffer = try PixelBufferValidation.validate(pixelBuffer)

        let model = try await modelLoader.getModel()

        // Create Vision request — use scaleFit to preserve aspect ratio (matches YOLO training).
        // scaleFill stretches non-square buffers (e.g. 1920x1080 portrait), distorting the image
        // and degrading keypoint accuracy. scaleFit adds letterbox padding instead.
        var observations: [VNObservation] = []
        let request = VNCoreMLRequest(model: model) { request, _ in
            if let results = request.results {
                observations = results
            }
        }
        request.imageCropAndScaleOption = .scaleFit

        // Wrist-guided crop: set regionOfInterest to zoom into the hand/club area.
        // This increases the club head from ~5-8px to ~20-25px in model input space.
        // Vision's regionOfInterest uses bottom-left origin coordinate system.
        if let crop = cropRegion {
            // Convert display-space (top-left origin) to Vision space (bottom-left origin):
            // visionY = 1 - displayY - height
            let visionCrop = CGRect(
                x: crop.origin.x,
                y: 1.0 - crop.origin.y - crop.height,
                width: crop.width,
                height: crop.height
            )
            request.regionOfInterest = visionCrop
            FGLog.club.debug(
                "Wrist crop: display=(\(String(format: "%.3f", crop.origin.x)),\(String(format: "%.3f", crop.origin.y)),\(String(format: "%.3f", crop.width)),\(String(format: "%.3f", crop.height))) vision=(\(String(format: "%.3f", visionCrop.origin.x)),\(String(format: "%.3f", visionCrop.origin.y)),\(String(format: "%.3f", visionCrop.width)),\(String(format: "%.3f", visionCrop.height)))"
            )
        }

        // Apply orientation to pixel buffer before inference.
        // Without this, portrait-captured video feeds YOLO a rotated image and club
        // detections fail (0% detection rate on portrait video).
        // Pattern: CIImage.oriented() before VNImageRequestHandler.
        let imageOrientation = displayOrientation.toCGImagePropertyOrientation
        let handler: VNImageRequestHandler
        let orientedBufferWidth: Int
        let orientedBufferHeight: Int

        // The whole picture is shrunk to the detector's size here, in one step (`ClubFrameShrinker`);
        // the wrist crop, when it is on, keeps the full-size way so its region stays sharp
        if cropRegion == nil, case let .shrunk(sharp) = framePreparation,
           let small = shrinker.shrunk(validatedBuffer, orientation: imageOrientation, sharp: sharp) {
            handler = VNImageRequestHandler(cvPixelBuffer: small.buffer, orientation: .up, options: [:])
            orientedBufferWidth = small.fullWidth
            orientedBufferHeight = small.fullHeight
        } else if imageOrientation != .up {
            let ciImage = CIImage(cvPixelBuffer: validatedBuffer).oriented(imageOrientation)
            handler = VNImageRequestHandler(ciImage: ciImage, orientation: .up, options: [:])
            orientedBufferWidth = Int(ciImage.extent.width)
            orientedBufferHeight = Int(ciImage.extent.height)
        } else {
            handler = VNImageRequestHandler(cvPixelBuffer: validatedBuffer, orientation: .up, options: [:])
            orientedBufferWidth = CVPixelBufferGetWidth(validatedBuffer)
            orientedBufferHeight = CVPixelBufferGetHeight(validatedBuffer)
        }

        try handler.perform([request])

        // Process results using keypoint-specific post-processor
        let postProcessor = YOLOPostProcessor(
            confidenceThreshold: confidenceThreshold,
            iouThreshold: iouThreshold
        )
        let keypointResult = postProcessor.processClubKeypointDetections(from: observations)

        // Correct coordinates from model letterbox space to original image space.
        // When cropped, LetterboxParams must reflect the CROP dimensions (not full buffer).
        // Use oriented dimensions (post-rotation) so letterbox correction matches the
        // image that Vision actually saw.
        let bufferWidth = orientedBufferWidth
        let bufferHeight = orientedBufferHeight

        let effectiveWidth: Int
        let effectiveHeight: Int
        if let crop = cropRegion {
            effectiveWidth = Int(crop.width * CGFloat(bufferWidth))
            effectiveHeight = Int(crop.height * CGFloat(bufferHeight))
        } else {
            effectiveWidth = bufferWidth
            effectiveHeight = bufferHeight
        }
        let letterbox = LetterboxParams(imageWidth: effectiveWidth, imageHeight: effectiveHeight)

        /// One proposal's keypoints as a detection in the frame's own coordinates
        func detection(from keypointResult: YOLOPostProcessor.KeypointDetectionResult, isFirst: Bool) -> ClubDetection {
            var correctedComponents: [ClubComponent]
            var correctedShaftAngle = keypointResult.shaftAngle

            if letterbox.hasPadding {
                correctedComponents = keypointResult.components.map { component in
                    ClubComponent(
                        type: component.type,
                        boundingBox: letterbox.toOriginal(component.boundingBox),
                        mask: component.mask,
                        confidence: component.confidence
                    )
                }
            } else {
                correctedComponents = keypointResult.components
            }

            // If cropped, transform coordinates from crop-relative [0,1] to full-frame [0,1].
            // After letterbox correction, coordinates are in [0,1] of the crop region.
            // Full-frame coordinate = crop.origin + crop-relative * crop.size
            if let crop = cropRegion {
                correctedComponents = correctedComponents.map { component in
                    let bbox = component.boundingBox
                    let fullFrameBox = CGRect(
                        x: crop.origin.x + bbox.origin.x * crop.width,
                        y: crop.origin.y + bbox.origin.y * crop.height,
                        width: bbox.width * crop.width,
                        height: bbox.height * crop.height
                    )
                    return ClubComponent(
                        type: component.type,
                        boundingBox: fullFrameBox,
                        mask: component.mask,
                        confidence: component.confidence
                    )
                }
            }

            // Recompute shaft angle from corrected keypoint positions
            let grip = correctedComponents.first { $0.type == .grip }
            let head = correctedComponents.first { $0.type == .clubHead }
            if let g = grip, let h = head {
                let dx = Float(h.boundingBox.midX - g.boundingBox.midX)
                let dy = Float(h.boundingBox.midY - g.boundingBox.midY)
                if dx * dx + dy * dy > 1e-8 {
                    correctedShaftAngle = CGFloat(atan2f(dy, dx))
                }
            }

            // Diagnostic: verify crop-to-full transform is applied correctly.
            // Log every 20th frame to compare raw keypoint vs final stored position.
            if isFirst, frameIndex % 20 == 0, let h = head {
                let rawKp = keypointResult.components.first { $0.type == .clubHead }
                let rawX = rawKp.map { String(format: "%.3f", $0.boundingBox.midX) } ?? "nil"
                let rawY = rawKp.map { String(format: "%.3f", $0.boundingBox.midY) } ?? "nil"
                FGLog.club.debug(
                    "🔬 Frame[\(frameIndex)] coords: raw=(\(rawX),\(rawY)) final=(\(String(format: "%.3f", h.boundingBox.midX)),\(String(format: "%.3f", h.boundingBox.midY))) crop=\(cropRegion.map { "(\(String(format: "%.3f", $0.origin.x)),\(String(format: "%.3f", $0.origin.y)),\(String(format: "%.3f", $0.width))x\(String(format: "%.3f", $0.height)))" } ?? "none") letterbox=\(letterbox.hasPadding ? "padX=\(String(format: "%.3f", letterbox.padXNorm))" : "none")"
                )
            }

            let detection = ClubDetection(
                frameIndex: frameIndex,
                timestamp: timestamp,
                components: correctedComponents,
                shaftAngle: correctedShaftAngle,
                detectedClubType: keypointResult.detectedClubType
            )

            // When CIImage pre-rotation was applied, output coordinates are already in display
            // space — skip the post-inference orientation transform to avoid double-rotation.
            // This matches the pattern in VisionPose2DService (skip transform when pre-rotated).
            if imageOrientation != .up {
                return detection
            }
            return transformClubDetection(detection, orientation: displayOrientation)
        }

        return [detection(from: keypointResult, isFirst: true)]
            + keypointResult.alternates.map { detection(from: $0, isFirst: false) }
    }

    // MARK: - Crop Region Computation

    /// Crop size in normalized coordinates (fraction of each dimension).
    /// 0.55 → extends ±0.275 from wrist in both directions.
    /// ~2× resolution improvement over full-frame.
    ///
    /// Previous approach used a pixel-space square (0.5 × min(W,H)), which produced
    /// asymmetric normalized crops — e.g., 0.50×0.28 for portrait. The 0.28 vertical
    /// extent couldn't reach the club head during downswing (0.25-0.35 from wrist),
    /// causing 0% detection rate during fast phases on portrait video.
    private static let cropFraction: CGFloat = 0.55

    /// Compute a crop region centered on the wrist position.
    ///
    /// Returns a square crop (0.55×0.55) in normalized coordinates centered on the wrist.
    ///
    /// - Parameters:
    ///   - wristPosition: Wrist midpoint in display-space normalized coordinates (top-left origin)
    ///   - bufferWidth: Oriented pixel buffer width (display space)
    ///   - bufferHeight: Oriented pixel buffer height (display space)
    /// - Returns: Normalized crop rect in display-space coordinates (top-left origin, clamped to [0,1])
    static func computeCropRegion(
        wristPosition: CGPoint,
        bufferWidth: Int,
        bufferHeight: Int
    ) -> CGRect {
        let normW = cropFraction
        let normH = cropFraction
        let x = max(0, min(1 - normW, wristPosition.x - normW / 2))
        let y = max(0, min(1 - normH, wristPosition.y - normH / 2))
        return CGRect(x: x, y: y, width: normW, height: normH)
    }

    public func detectClubs(
        in frames: [(SendablePixelBuffer, Int, TimeInterval)],
        displayOrientation: VideoOrientation
    ) async throws -> [ClubDetection] {
        try await withThrowingTaskGroup(of: ClubDetection.self) { group in
            var results: [ClubDetection] = []
            results.reserveCapacity(frames.count)

            for frameData in frames {
                let (sendableBuffer, idx, ts) = frameData

                group.addTask {
                    let buffer = sendableBuffer.pixelBuffer
                    return try await self.detectClub(
                        in: buffer,
                        frameIndex: idx,
                        timestamp: ts,
                        displayOrientation: displayOrientation
                    )
                }
            }

            for try await detection in group {
                results.append(detection)
            }

            return results.sorted { $0.frameIndex < $1.frameIndex }
        }
    }

    // MARK: - Private Helpers

    private func transformClubDetection(
        _ detection: ClubDetection,
        orientation: VideoOrientation
    ) -> ClubDetection {
        let transformedComponents = detection.components.map { component in
            transformClubComponent(component, orientation: orientation)
        }

        return ClubDetection(
            frameIndex: detection.frameIndex,
            timestamp: detection.timestamp,
            components: transformedComponents,
            shaftAngle: detection.shaftAngle,
            source: detection.source,
            detectedClubType: detection.detectedClubType
        )
    }

    private func transformClubComponent(
        _ component: ClubComponent,
        orientation: VideoOrientation
    ) -> ClubComponent {
        let bbox = component.boundingBox

        let topLeft = orientation.transformPoint(CGPoint(x: bbox.minX, y: bbox.maxY))
        let topRight = orientation.transformPoint(CGPoint(x: bbox.maxX, y: bbox.maxY))
        let bottomLeft = orientation.transformPoint(CGPoint(x: bbox.minX, y: bbox.minY))
        let bottomRight = orientation.transformPoint(CGPoint(x: bbox.maxX, y: bbox.minY))

        let minX = min(topLeft.x, topRight.x, bottomLeft.x, bottomRight.x)
        let maxX = max(topLeft.x, topRight.x, bottomLeft.x, bottomRight.x)
        let minY = min(topLeft.y, topRight.y, bottomLeft.y, bottomRight.y)
        let maxY = max(topLeft.y, topRight.y, bottomLeft.y, bottomRight.y)

        return ClubComponent(
            type: component.type,
            boundingBox: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY),
            mask: nil, // No mask from pose model
            confidence: component.confidence
        )
    }
}

// MARK: - KeypointModelLoader

/// Thread-safe model loader for YOLO-Pose keypoint model
@available(iOS 18, macOS 14, watchOS 11, *)
private actor KeypointModelLoader {
    private var cachedModel: VNCoreMLModel?

    private static var resourceBundle: Bundle {
        #if SWIFT_PACKAGE
            return Bundle.module
        #else
            return Bundle(for: YOLOPoseClubDetectionService.self)
        #endif
    }

    func getModel() throws -> VNCoreMLModel {
        if let model = cachedModel {
            return model
        }

        let modelName = "GolfClubKeypoints"

        let config = MLModelConfiguration()
        config.computeUnits = .all
        config.allowLowPrecisionAccumulationOnGPU = true

        do {
            // Bundled .mlmodelc first, else the .mlpackage compiled once into the shared cache.
            // Single name, so `named:` — it surfaces the real compile/load error instead of not-found.
            let mlModel = try CoreMLModelCache.loadModel(
                named: modelName,
                bundle: Self.resourceBundle,
                configuration: config,
                logger: FGLog.club
            )
            let vnModel = try VNCoreMLModel(for: mlModel)

            cachedModel = vnModel
            return vnModel
        } catch CoreMLModelCacheError.modelNotFound {
            FGLog.club.warning("Keypoint model not found: \(modelName)")
            throw ClubDetectionError.modelNotFound
        } catch {
            FGLog.club.error("Failed to load keypoint model: \(error.localizedDescription)")
            throw ClubDetectionError.modelLoadFailed(error)
        }
    }

    /// Check if the keypoint model is available in the bundle without loading it
    static var isModelAvailable: Bool {
        let bundle = resourceBundle
        let modelName = "GolfClubKeypoints"
        return bundle.url(forResource: modelName, withExtension: "mlmodelc", subdirectory: "Models") != nil
            || bundle.url(forResource: "Models/\(modelName)", withExtension: "mlmodelc") != nil
            || bundle.url(forResource: modelName, withExtension: "mlpackage", subdirectory: "Models") != nil
            || bundle.url(forResource: "Models/\(modelName)", withExtension: "mlpackage") != nil
    }
}

// MARK: - Factory Extensions

extension ClubDetectionService where Self == YOLOClubDetectionService {
    /// Create default YOLO segmentation-based club detection service
    public static var yolo: YOLOClubDetectionService {
        YOLOClubDetectionService()
    }

    /// Create club detection service with custom thresholds
    public static func yolo(
        confidenceThreshold: Float,
        iouThreshold: Float = 0.45
    ) -> YOLOClubDetectionService {
        YOLOClubDetectionService(
            confidenceThreshold: confidenceThreshold,
            iouThreshold: iouThreshold
        )
    }
}

extension ClubDetectionService where Self == YOLOPoseClubDetectionService {
    /// Create YOLO-Pose keypoint-based club detection service
    public static var keypointPose: YOLOPoseClubDetectionService {
        YOLOPoseClubDetectionService()
    }

    /// Create keypoint detection service with custom thresholds
    public static func keypointPose(
        confidenceThreshold: Float,
        iouThreshold: Float = 0.45
    ) -> YOLOPoseClubDetectionService {
        YOLOPoseClubDetectionService(
            confidenceThreshold: confidenceThreshold,
            iouThreshold: iouThreshold
        )
    }

    /// Whether the keypoint model is available in the app bundle
    public static var isKeypointModelAvailable: Bool {
        KeypointModelLoader.isModelAvailable
    }
}

