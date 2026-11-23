// MARK: - VisionPose2DService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Apple Vision Framework pose estimation
// V2: Add hybrid mode with custom club detection model
// V3: Add body segmentation for occlusion handling
// V4: iOS 26 - Concurrent processing, modern Vision API, Kalman filter
// V4.1: iOS 26 - Fixed thread pool exhaustion by routing to modern API
//       or wrapping legacy API in DispatchQueue (avoids Swift concurrency deadlocks)
// V4.2: iOS 26/Swift 6.2 - Replaced @unchecked Sendable with Mutex for thread safety
//       Added @concurrent for explicit background execution in Swift 6.2

import CoreImage
import Foundation
import ImageIO
import simd
import Synchronization
import Vision

// MARK: - VisionPose2DService

/// Production implementation of Pose2DService using Apple Vision Framework.
///
/// This service uses VNDetectHumanBodyPoseRequest for 2D pose estimation.
/// Vision Framework is optimized for Apple Silicon and provides good
/// accuracy with minimal setup - no custom model files required.
///
/// # Performance
/// - iPhone 12+: ~8-12ms per frame
/// - iPhone 15 Pro: ~5-8ms per frame
/// - iPhone 16 Pro: ~4-6ms per frame
/// - Optimized for Neural Engine execution
/// - Batch processing uses concurrent execution for 3-4x speedup
///
/// # Accuracy Notes
/// Vision Framework's pose detection is trained on general human poses.
/// For golf-specific positions (especially backswing with arm occlusion),
/// accuracy may be lower than specialized golf pose models.
///
/// # Coordinate System
/// Vision outputs coordinates with origin at bottom-left (0,0).
/// This service converts to top-left origin to match FrameKeypoints format:
/// - Vision: y=0 at bottom, y=1 at top
/// - Output: y=0 at top, y=1 at bottom
///
/// # Smoothing Options
/// Supports multiple temporal smoothing filters:
/// - One Euro: Best for real-time with adaptive cutoff (default)
/// - Kalman: Prediction-based, handles occlusion well
/// - Moving Average: Simple, suitable for post-processing
///
/// All smoothing preserves rapid motion for golf downswing analysis.
///
/// # Swift 6.2 / iOS 26 Compatibility
/// - Uses Synchronization.Mutex for thread-safe filter state (replaces @unchecked Sendable)
/// - Async methods marked @concurrent where background execution is required
/// - Modern Vision API (DetectHumanBodyPoseRequest) used on iOS 18+
@available(iOS 18, macOS 14, *)
public final class VisionPose2DService: Pose2DService, Sendable {
    // MARK: - Properties

    public let modelType: PoseModelType = .appleVision

    /// Thread-safe storage for One Euro filter state (protected by Mutex)
    private let smoothingFiltersStorage = Mutex<[[PoseOneEuroFilter]]>([])

    /// Thread-safe storage for Kalman filter state (protected by Mutex)
    private let kalmanFiltersStorage = Mutex<[PoseKeypointKalmanFilter]>([])

    /// Minimum confidence to consider keypoint valid
    private let minConfidence: Float

    /// Maximum concurrent frame processing tasks
    private let maxConcurrency: Int

    /// Whether to use iOS 18+ modern Vision API when available
    private let useModernAPI: Bool

    // MARK: - Initialization

    /// Create a new Vision-based pose service
    ///
    /// - Parameters:
    ///   - minConfidence: Minimum confidence threshold (default: 0.3)
    ///   - maxConcurrency: Maximum concurrent frame processing (default: 4)
    ///   - useModernAPI: Use iOS 18+ async Vision API when available (default: false, disabled until API is stable)
    public init(
        minConfidence: Float = 0.3,
        maxConcurrency: Int = 4,
        useModernAPI: Bool = false
    ) {
        self.minConfidence = minConfidence
        self.maxConcurrency = maxConcurrency
        self.useModernAPI = useModernAPI
    }

    // MARK: - Pose2DService Implementation

    /// **Phase 3**: Keypoints are transformed to display orientation before return
    public func inferKeypoints(
        frames: [FrameData],
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation? = nil,
        displayOrientation: VideoOrientation
    ) async throws -> [FrameKeypoints] {
        guard !frames.isEmpty else { return [] }

        // For small batches, process sequentially to avoid overhead
        if frames.count <= 2 {
            var results: [FrameKeypoints] = []
            results.reserveCapacity(frames.count)
            for frame in frames {
                let keypoints = try await inferKeypoints(
                    frame: frame,
                    options: options,
                    imageOrientation: imageOrientation,
                    displayOrientation: displayOrientation
                )
                results.append(keypoints)
            }
            return results
        }

        // Process frames concurrently for better performance
        // Limit concurrency to prevent memory pressure
        return try await withThrowingTaskGroup(of: (Int, FrameKeypoints).self) { group in
            var indexedResults: [(Int, FrameKeypoints)] = []
            indexedResults.reserveCapacity(frames.count)
            var activeCount = 0

            for (index, frame) in frames.enumerated() {
                // Throttle concurrent tasks
                if activeCount >= maxConcurrency {
                    // Wait for one task to complete and collect its result
                    if let result = try await group.next() {
                        indexedResults.append(result)
                        activeCount -= 1
                    }
                }

                group.addTask {
                    let keypoints = try await self.inferKeypoints(
                        frame: frame,
                        options: options,
                        imageOrientation: imageOrientation,
                        displayOrientation: displayOrientation
                    )
                    return (index, keypoints)
                }
                activeCount += 1
            }

            // Collect all remaining results
            while let result = try await group.next() {
                indexedResults.append(result)
            }

            // Sort by original index and extract keypoints
            return indexedResults
                .sorted { $0.0 < $1.0 }
                .map(\.1)
        }
    }

    public func prewarm() async throws {
        // Pre-warm Vision by creating a dummy request
        // This ensures the Vision engine is initialized and ready
        _ = VNDetectHumanBodyPoseRequest()
    }

    /// **Phase 3**: Keypoints are transformed to display orientation before return
    public func inferKeypoints(
        frame: FrameData,
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation? = nil,
        displayOrientation: VideoOrientation
    ) async throws -> FrameKeypoints {
        // Use modern Swift-native Vision API on iOS 18+ (avoids thread pool issues)
        if useModernAPI {
            return try await inferKeypointsModern(
                frame: frame,
                options: options,
                imageOrientation: imageOrientation,
                displayOrientation: displayOrientation
            )
        }

        // Legacy API path for iOS 17 and below, or when modern API disabled
        // Wrap synchronous Vision call to avoid blocking cooperative thread pool
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                // Autoreleasepool: GCD background queues don't have automatic pools.
                // Vision framework creates autoreleased objects that accumulate without this.
                autoreleasepool {
                    do {
                        let result = try self.inferKeypointsLegacy(
                            frame: frame,
                            options: options,
                            imageOrientation: imageOrientation,
                            displayOrientation: displayOrientation
                        )
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    /// Legacy synchronous Vision API (iOS 17 and below)
    /// Must be called from non-cooperative thread to avoid deadlocks
    private func inferKeypointsLegacy(
        frame: FrameData,
        options: PoseEstimationOptions,
        imageOrientation: CGImagePropertyOrientation?,
        displayOrientation: VideoOrientation
    ) throws -> FrameKeypoints {
        // Create Vision request
        let request = VNDetectHumanBodyPoseRequest()

        // Create request handler
        guard let pixelBuffer = frame.pixelBuffer else {
            throw Pose2DServiceError.invalidFrameFormat("Missing pixel buffer for frame \(frame.frameIndex)")
        }

        let handler = VNImageRequestHandler(
            cvPixelBuffer: pixelBuffer,
            orientation: imageOrientation ?? .up,
            options: [:]
        )

        // Perform request (synchronous - safe on DispatchQueue)
        try handler.perform([request])

        // Process results
        guard let observations = request.results, !observations.isEmpty else {
            throw Pose2DServiceError.noPersonDetected(frame.frameIndex)
        }

        // Get the most confident detection
        guard let bestObservation = observations.max(by: { $0.confidence < $1.confidence }) else {
            throw Pose2DServiceError.noPersonDetected(frame.frameIndex)
        }

        // Check for multiple persons
        if observations.count > 1, options.maxPersons == 1 {
            // Log warning but continue with best detection
            // V2: Add multi-person handling
        }

        // Convert Vision keypoints to our format
        var keypoints = try convertVisionKeypoints(
            observation: bestObservation,
            threshold: options.confidenceThreshold
        )

        // ✅ Phase 3: Transform keypoints to display orientation
        // When imageOrientation is provided (non-.up), Vision already adjusts coordinates
        // to the oriented image space — transformKeypoints would double-rotate.
        // Only apply transform for legacy calls (nil) or landscape (.up) where no rotation occurred.
        if imageOrientation == nil || imageOrientation == .up {
            keypoints = transformKeypoints(keypoints, orientation: displayOrientation)
        }

        // Calculate bounding box (after transformation)
        let boundingBox = calculateBoundingBox(from: keypoints)

        return FrameKeypoints(
            frameId: frame.id,
            frameIndex: frame.frameIndex,
            timestamp: frame.timestamp,
            keypoints: keypoints,
            boundingBox: boundingBox,
            clubKeypoints: nil, // V2: Add club detection
            isSmoothed: false
        )
    }

    public func applyTemporalSmoothing(
        keypoints: [FrameKeypoints],
        options: SmoothingOptions
    ) -> [FrameKeypoints] {
        guard keypoints.count > 1 else { return keypoints }

        let keypointCount = keypoints[0].keypoints.count

        // Initialize appropriate filters
        switch options.filterType {
        case .kalman:
            initializeKalmanFilters(keypointCount: keypointCount)

        default:
            initializeFilters(keypointCount: keypointCount)
        }

        var smoothedResults: [FrameKeypoints] = []
        smoothedResults.reserveCapacity(keypoints.count)

        for (frameIdx, frame) in keypoints.enumerated() {
            var smoothedKeypoints: [Keypoint2D] = []
            smoothedKeypoints.reserveCapacity(keypointCount)

            for (kpIdx, kp) in frame.keypoints.enumerated() {
                // Apply smoothing based on filter type
                let smoothedPosition: SIMD2<Float>

                // Calculate velocity for rapid motion detection
                let velocity = calculateVelocity(
                    keypoints: keypoints,
                    frameIdx: frameIdx,
                    kpIdx: kpIdx
                )

                // Reduce smoothing for rapid motion (important for downswing)
                let isRapidMotion = options.preserveRapidMotion &&
                    velocity > options.rapidMotionThreshold

                switch options.filterType {
                case .oneEuro:
                    smoothedPosition = applyPoseOneEuroFilter(
                        kpIdx: kpIdx,
                        position: kp.position,
                        timestamp: frame.timestamp,
                        options: options,
                        reduceSmoothing: isRapidMotion
                    )

                case .kalman:
                    smoothedPosition = applyKalmanFilter(
                        kpIdx: kpIdx,
                        position: kp.position,
                        confidence: kp.confidence,
                        timestamp: frame.timestamp,
                        reduceSmoothing: isRapidMotion
                    )

                case .movingAverage:
                    smoothedPosition = applyMovingAverage(
                        keypoints: keypoints,
                        frameIdx: frameIdx,
                        kpIdx: kpIdx,
                        windowSize: isRapidMotion ? max(3, options.windowSize / 2) : options.windowSize
                    )

                case .movingMedian:
                    smoothedPosition = applyMovingMedian(
                        keypoints: keypoints,
                        frameIdx: frameIdx,
                        kpIdx: kpIdx,
                        windowSize: isRapidMotion ? max(3, options.windowSize / 2) : options.windowSize
                    )

                default:
                    // Default to One Euro for unimplemented types
                    smoothedPosition = applyPoseOneEuroFilter(
                        kpIdx: kpIdx,
                        position: kp.position,
                        timestamp: frame.timestamp,
                        options: options,
                        reduceSmoothing: isRapidMotion
                    )
                }

                smoothedKeypoints.append(Keypoint2D(
                    position: smoothedPosition,
                    confidence: kp.confidence
                ))
            }

            // Create new FrameKeypoints with smoothed data
            let smoothedFrame = FrameKeypoints(
                frameId: frame.frameId,
                frameIndex: frame.frameIndex,
                timestamp: frame.timestamp,
                keypoints: smoothedKeypoints,
                boundingBox: frame.boundingBox,
                clubKeypoints: frame.clubKeypoints,
                isSmoothed: true
            )

            smoothedResults.append(smoothedFrame)
        }

        return smoothedResults
    }

    /// Calculate velocity of a keypoint for rapid motion detection
    private func calculateVelocity(
        keypoints: [FrameKeypoints],
        frameIdx: Int,
        kpIdx: Int
    ) -> Float {
        guard frameIdx > 0 else { return 0 }

        let currentKp = keypoints[frameIdx].keypoints[kpIdx]
        let prevKp = keypoints[frameIdx - 1].keypoints[kpIdx]

        // Only calculate if both keypoints are valid
        guard currentKp.confidence > 0.1, prevKp.confidence > 0.1 else { return 0 }

        let dt = Float(keypoints[frameIdx].timestamp - keypoints[frameIdx - 1].timestamp)
        guard dt > 0 else { return 0 }

        let dx = currentKp.x - prevKp.x
        let dy = currentKp.y - prevKp.y
        let distance = sqrt(dx * dx + dy * dy)

        return distance / dt // Normalized units per second
    }

    // MARK: - Private Helpers

    /// Convert Vision observation to our keypoint format
    private func convertVisionKeypoints(
        observation: VNHumanBodyPoseObservation,
        threshold: Float
    ) throws -> [Keypoint2D] {
        var keypoints: [Keypoint2D] = []

        // Map Vision joint names to our KeypointIndex order
        let jointMapping: [(VNHumanBodyPoseObservation.JointName, KeypointIndex)] = [
            (.nose, .nose),
            (.leftEye, .leftEye),
            (.rightEye, .rightEye),
            (.leftEar, .leftEar),
            (.rightEar, .rightEar),
            (.leftShoulder, .leftShoulder),
            (.rightShoulder, .rightShoulder),
            (.leftElbow, .leftElbow),
            (.rightElbow, .rightElbow),
            (.leftWrist, .leftWrist),
            (.rightWrist, .rightWrist),
            (.leftHip, .leftHip),
            (.rightHip, .rightHip),
            (.leftKnee, .leftKnee),
            (.rightKnee, .rightKnee),
            (.leftAnkle, .leftAnkle),
            (.rightAnkle, .rightAnkle)
        ]

        // Initialize array with placeholder keypoints
        keypoints = Array(repeating: Keypoint2D(x: 0, y: 0, confidence: 0), count: 17)

        // 1. Extract raw Vision points first
        var rawPoints: [KeypointIndex: (x: Double, y: Double, conf: Float)] = [:]

        for (visionJoint, ourIndex) in jointMapping {
            do {
                let point = try observation.recognizedPoint(visionJoint)
                if point.confidence > 0.0 {
                    rawPoints[ourIndex] = (Double(point.location.x), Double(point.location.y), Float(point.confidence))
                }
            } catch {
                // Joint not detected - this is expected for some poses (e.g., occluded limbs)
                // Mark as low-confidence by not adding to rawPoints
                FGLog.ml
                    .debug(
                        "VisionPose2DService: Missing joint \(String(describing: visionJoint)) - \(error.localizedDescription)"
                    )
            }
        }

        // 2. Detect Orientation (Biometric Check)
        // Vision Coordinates: (0,0) is Bottom-Left. Y increases Upwards.
        // Normal Pose: Head (Top) should have High Y (~0.9). Feet (Bottom) Low Y (~0.1).
        // Inverted Pose: Head (Bottom) has Low Y (~0.1). Feet (Top) High Y (~0.9).
        // Portrait safety: When imageOrientation=.right, Vision outputs in the ORIENTED
        // (portrait) space where the person is upright — this check works correctly.

        var isInverted = false
        if let lSho = rawPoints[.leftShoulder], let rSho = rawPoints[.rightShoulder],
           let lHip = rawPoints[.leftHip], let rHip = rawPoints[.rightHip] {
            let avgShoulderY = (lSho.y + rSho.y) / 2.0
            let avgHipY = (lHip.y + rHip.y) / 2.0

            // If Shoulders are LOWER than Hips (Lower Y value), then it's Inverted (Head at Bottom)
            if avgShoulderY < avgHipY {
                isInverted = true
            }
        }

        // 3. Convert and Transform
        for (_, ourIndex) in jointMapping { // visionJoint not used in transform
            if let raw = rawPoints[ourIndex] {
                let finalX: Float
                let finalY: Float

                if isInverted {
                    // Inverted Pixel Buffer (Head at Bottom)
                    // We need to rotate 180 degrees to match "Upright" display
                    // Rotation 180 of Normalized (0..1): x' = 1-x, y' = 1-y
                    // BUT, we also convert Bottom-Left to Top-Left (y = 1-y)
                    // So:
                    // Normal: y_out = 1.0 - y_in
                    // Inverted: y_out = 1.0 - (1.0 - y_in) = y_in?
                    // Let's trace:
                    //   Head (Bottom) y_in = 0.1.
                    //   We want Top y_out = 0.1.
                    //   So y_out = y_in. Correct.
                    // X:
                    //   Target X needs flip?
                    //   If pixels are rotated 180, X is also flipped.
                    //   So x_out = 1.0 - x_in.

                    finalX = Float(1.0 - raw.x)
                    finalY = Float(raw.y) // Effectively 1.0 - (1.0 - y)
                } else {
                    // Normal Pose
                    // Vision (Bottom-Left) -> Top-Left
                    finalX = Float(raw.x)
                    finalY = Float(1.0 - raw.y)
                }

                keypoints[ourIndex.rawValue] = Keypoint2D(
                    x: finalX,
                    y: finalY,
                    confidence: raw.conf
                )
            }
        }

        // Verify minimum keypoints detected

        // Verify minimum keypoints detected
        let validCount = keypoints.count(where: { $0.confidence >= threshold })
        let minimumRequired = 10 // Need at least 10 valid keypoints

        if validCount < minimumRequired {
            // Don't throw - return what we have with low confidence
            // The downstream services can decide how to handle
        }

        return keypoints
    }

    /// Calculate bounding box from keypoints
    func calculateBoundingBox(from keypoints: [Keypoint2D]) -> NormalizedRect {
        let validKeypoints = keypoints.filter { $0.confidence > 0.1 }

        guard !validKeypoints.isEmpty else {
            return NormalizedRect(x: 0, y: 0, width: 1, height: 1)
        }

        let xs = validKeypoints.map(\.x)
        let ys = validKeypoints.map(\.y)

        let minX = xs.min() ?? 0
        let maxX = xs.max() ?? 1
        let minY = ys.min() ?? 0
        let maxY = ys.max() ?? 1

        // Add padding
        let padding: Float = 0.1
        let paddedMinX = max(0, minX - padding)
        let paddedMinY = max(0, minY - padding)
        let paddedMaxX = min(1, maxX + padding)
        let paddedMaxY = min(1, maxY + padding)

        return NormalizedRect(
            x: paddedMinX,
            y: paddedMinY,
            width: paddedMaxX - paddedMinX,
            height: paddedMaxY - paddedMinY
        )
    }

    /// **Phase 3**: Transform keypoints to display orientation
    ///
    /// Applies display orientation transformation to each keypoint position.
    /// This ensures coordinates match the actual video display orientation.
    func transformKeypoints(
        _ keypoints: [Keypoint2D],
        orientation: VideoOrientation
    ) -> [Keypoint2D] {
        keypoints.map { kp in
            // Transform the position using VideoOrientation's transform function
            let transformedPoint = orientation.transformPoint(CGPoint(x: Double(kp.x), y: Double(kp.y)))

            return Keypoint2D(
                position: SIMD2<Float>(Float(transformedPoint.x), Float(transformedPoint.y)),
                confidence: kp.confidence
            )
        }
    }

    /// Initialize smoothing filters for each keypoint (thread-safe with Mutex)
    private func initializeFilters(keypointCount: Int) {
        smoothingFiltersStorage.withLock { filters in
            if filters.isEmpty {
                filters = (0 ..< keypointCount).map { _ in
                    [PoseOneEuroFilter(), PoseOneEuroFilter()] // One for X, one for Y
                }
            }
        }
    }

    /// Apply One Euro filter to a keypoint position (thread-safe with Mutex)
    private func applyPoseOneEuroFilter(
        kpIdx: Int,
        position: SIMD2<Float>,
        timestamp: TimeInterval,
        options: SmoothingOptions,
        reduceSmoothing: Bool = false
    ) -> SIMD2<Float> {
        smoothingFiltersStorage.withLock { filters in
            guard kpIdx < filters.count else { return position }

            // Reduce smoothing for rapid motion by increasing cutoff frequency
            let cutoffMultiplier = reduceSmoothing ? 3.0 : 1.0

            let filteredX = filters[kpIdx][0].filter(
                value: Double(position.x),
                timestamp: timestamp,
                cutoffMultiplier: cutoffMultiplier
            )
            let filteredY = filters[kpIdx][1].filter(
                value: Double(position.y),
                timestamp: timestamp,
                cutoffMultiplier: cutoffMultiplier
            )

            return SIMD2<Float>(Float(filteredX), Float(filteredY))
        }
    }

    /// Apply Kalman filter to a keypoint position (thread-safe with Mutex)
    private func applyKalmanFilter(
        kpIdx: Int,
        position: SIMD2<Float>,
        confidence: Float,
        timestamp: TimeInterval,
        reduceSmoothing: Bool = false
    ) -> SIMD2<Float> {
        kalmanFiltersStorage.withLock { filters in
            guard kpIdx < filters.count else { return position }

            // For low confidence, rely more on prediction
            // For high confidence, rely more on measurement
            let measurementNoise = reduceSmoothing ? 0.01 : (confidence > 0.5 ? 0.05 : 0.2)

            return filters[kpIdx].update(
                measurement: position,
                timestamp: timestamp,
                measurementNoise: Float(measurementNoise)
            )
        }
    }

    /// Initialize Kalman filters for each keypoint (thread-safe with Mutex)
    private func initializeKalmanFilters(keypointCount: Int) {
        kalmanFiltersStorage.withLock { filters in
            if filters.count != keypointCount {
                filters = (0 ..< keypointCount).map { _ in
                    PoseKeypointKalmanFilter()
                }
            }
        }
    }

    /// Apply moving median filter (more robust to outliers than moving average)
    private func applyMovingMedian(
        keypoints: [FrameKeypoints],
        frameIdx: Int,
        kpIdx: Int,
        windowSize: Int
    ) -> SIMD2<Float> {
        let halfWindow = windowSize / 2
        let startIdx = max(0, frameIdx - halfWindow)
        let endIdx = min(keypoints.count - 1, frameIdx + halfWindow)

        var xs: [Float] = []
        var ys: [Float] = []

        for i in startIdx ... endIdx {
            let kp = keypoints[i].keypoints[kpIdx]
            if kp.confidence > 0.1 {
                xs.append(kp.x)
                ys.append(kp.y)
            }
        }

        guard !xs.isEmpty else {
            return keypoints[frameIdx].keypoints[kpIdx].position
        }

        xs.sort()
        ys.sort()

        let medianX = xs[xs.count / 2]
        let medianY = ys[ys.count / 2]

        return SIMD2<Float>(medianX, medianY)
    }

    /// Apply moving average filter
    private func applyMovingAverage(
        keypoints: [FrameKeypoints],
        frameIdx: Int,
        kpIdx: Int,
        windowSize: Int
    ) -> SIMD2<Float> {
        let halfWindow = windowSize / 2
        let startIdx = max(0, frameIdx - halfWindow)
        let endIdx = min(keypoints.count - 1, frameIdx + halfWindow)

        var sumX: Float = 0
        var sumY: Float = 0
        var count: Float = 0

        for i in startIdx ... endIdx {
            let kp = keypoints[i].keypoints[kpIdx]
            if kp.confidence > 0.1 {
                sumX += kp.x
                sumY += kp.y
                count += 1
            }
        }

        if count > 0 {
            return SIMD2<Float>(sumX / count, sumY / count)
        } else {
            return keypoints[frameIdx].keypoints[kpIdx].position
        }
    }
}

// MARK: - Factory Extension

@available(iOS 18, macOS 14, *)
extension Pose2DService where Self == VisionPose2DService {
    /// Create default Vision-based pose service
    public static var vision: VisionPose2DService {
        VisionPose2DService()
    }

    /// Create Vision service optimized for batch processing
    public static func vision(maxConcurrency: Int) -> VisionPose2DService {
        VisionPose2DService(maxConcurrency: maxConcurrency)
    }
}

// MARK: - One look at a live frame

/// What one look at a live camera frame found: the few points the swing watcher follows, and the
/// whole body for the screen (the framing check)
@available(iOS 18, macOS 15, *)
public struct LiveBody: Sendable {
    public let pose: LivePose?
    public let keypoints: FrameKeypoints?
    /// Set when the look could not be made at all (not when nobody was in the picture)
    public let failure: String?

    public init(pose: LivePose?, keypoints: FrameKeypoints?, failure: String? = nil) {
        self.pose = pose
        self.keypoints = keypoints
        self.failure = failure
    }
}

@available(iOS 18, macOS 15, *)
public extension VisionPose2DService {
    /// Looks for the golfer in one live camera frame. The frame arrives as the sensor delivers it;
    /// `orientation` says how to stand it up (`.right` for the back camera of an upright phone).
    ///
    /// It is made the way the analysis of a saved video makes its looks, which is known to work on
    /// the phone and in the simulator: a new request each time, off Swift's own threads. The live
    /// path used to keep one request and run it on an actor; in the simulator that request could
    /// not be set up at all (20 Nov 2026).
    func lookAtBody(in pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, timestamp: TimeInterval) async -> LiveBody {
        let frame = FrameData(
            frameIndex: 0,
            timestamp: timestamp,
            presentationTime: CMTime(seconds: timestamp, preferredTimescale: 600),
            pixelBuffer: pixelBuffer,
            frameRate: 60
        )
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                autoreleasepool {
                    guard let buffer = frame.pixelBuffer else {
                        continuation.resume(returning: LiveBody(pose: nil, keypoints: nil, failure: "no picture"))
                        return
                    }
                    let request = VNDetectHumanBodyPoseRequest()
                    let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation, options: [:])
                    do {
                        try handler.perform([request])
                    } catch {
                        continuation.resume(returning: LiveBody(pose: nil, keypoints: nil, failure: error.localizedDescription))
                        return
                    }
                    guard let best = (request.results ?? []).max(by: { $0.confidence < $1.confidence }) else {
                        continuation.resume(returning: LiveBody(pose: nil, keypoints: nil))
                        return
                    }
                    let points = try? self.convertVisionKeypoints(observation: best, threshold: self.minConfidence)
                    let keypoints = points.map {
                        FrameKeypoints(
                            frameId: frame.id,
                            frameIndex: 0,
                            timestamp: timestamp,
                            keypoints: $0,
                            boundingBox: self.calculateBoundingBox(from: $0),
                            clubKeypoints: nil,
                            isSmoothed: false
                        )
                    }
                    continuation.resume(returning: LiveBody(pose: LivePose(best), keypoints: keypoints))
                }
            }
        }
    }
}
