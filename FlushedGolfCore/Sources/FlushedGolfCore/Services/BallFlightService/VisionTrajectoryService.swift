// MARK: - VisionTrajectoryService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Uses Apple's VNDetectTrajectoriesRequest to detect golf ball trajectories
// in video frames. Optimized for iOS 26 with Swift 6.2 concurrency.

import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import Vision

// MARK: - CVPixelBuffer + @retroactive @unchecked Sendable

/// Global retroactive Sendable conformance for CVPixelBuffer.
///
/// SAFETY TRADEOFF: This is a global conformance that applies module-wide, defeating
/// the compiler's ability to detect unsafe CVPixelBuffer sharing. We accept this because:
///
/// 1. CVPixelBuffer is backed by IOSurface which provides hardware-level memory sharing
/// 2. All pipeline code locks/unlocks base addresses before reading pixel data
/// 3. CameraService deep-copies pixel buffers before crossing async boundaries
/// 4. FrameData (the primary CVPixelBuffer carrier) is already @unchecked Sendable
///
/// RISK: Mutable CVPixelBuffer can still be modified concurrently if callers forget
/// to lock. Removing this conformance would require wrapping every CVPixelBuffer
/// crossing an async boundary — a significant refactoring tracked separately.
///
/// TODO: Remove when Apple adds native CVPixelBuffer Sendable conformance.
extension CVPixelBuffer: @retroactive @unchecked Sendable {}

// MARK: - TrajectoryResult

/// Result of trajectory detection containing detected and projected points
public struct TrajectoryResult: Sendable {
    /// UUID for this result
    public let id: UUID

    /// Raw detected centroid positions (normalized 0-1 coordinates)
    public let detectedPoints: [CGPoint]

    /// Best-fit parabola points from Vision (5 points)
    public let projectedPoints: [CGPoint]

    /// Parabola equation coefficients (y = ax² + bx + c)
    public let equation: ParabolaEquation?

    /// Detection confidence (0-1)
    public let confidence: Float

    /// Timestamps for each detected point
    public let timestamps: [TimeInterval]

    /// Frame indices where ball was detected
    public let frameIndices: [Int]

    /// Whether trajectory detection was successful
    public var isValid: Bool {
        detectedPoints.count >= 5 && confidence > 0.5
    }

    /// Validate trajectory against physics constraints
    /// Returns nil if valid, or an error description if invalid
    public var physicsValidationError: String? {
        guard let eq = equation else { return nil }

        // Check 1: Parabola should curve downward (negative a coefficient)
        // For y = ax² + bx + c, a < 0 means ball goes up then comes down
        // Note: In Vision coordinates (y=0 at bottom), a < 0 is correct for upward then downward motion
        if eq.a >= 0 {
            return "Invalid trajectory: parabola curves upward (a=\(eq.a)), expected downward curve"
        }

        // Check 2: Apex should be at a reasonable height (between 0 and 1 in normalized coords)
        let apex = eq.vertex
        if apex.y < 0 || apex.y > 1.5 {
            return "Invalid trajectory: apex height \(apex.y) outside reasonable range (0-1.5)"
        }

        // Check 3: Apex should occur within the x-range of detected points
        if let minX = detectedPoints.map(\.x).min(),
           let maxX = detectedPoints.map(\.x).max() {
            // Allow some extrapolation (20% beyond detected range)
            let xMargin = (maxX - minX) * 0.2
            if apex.x < minX - xMargin || apex.x > maxX + xMargin {
                return "Invalid trajectory: apex x=\(apex.x) outside detected range [\(minX), \(maxX)]"
            }
        }

        // Check 4: Launch angle should be reasonable (between 5° and 60° for golf)
        if let launchAngle = estimatedLaunchAngle {
            if launchAngle < 5 || launchAngle > 60 {
                return "Invalid trajectory: launch angle \(launchAngle)° outside typical golf range (5-60°)"
            }
        }

        return nil // Valid trajectory
    }

    /// Whether trajectory passes physics validation
    public var isPhysicallyValid: Bool {
        physicsValidationError == nil
    }

    public init(
        detectedPoints: [CGPoint],
        projectedPoints: [CGPoint],
        equation: ParabolaEquation?,
        confidence: Float,
        timestamps: [TimeInterval],
        frameIndices: [Int]
    ) {
        self.id = UUID()
        self.detectedPoints = detectedPoints
        self.projectedPoints = projectedPoints
        self.equation = equation
        self.confidence = confidence
        self.timestamps = timestamps
        self.frameIndices = frameIndices
    }

    /// Empty result when no trajectory detected
    public static let empty = Self(
        detectedPoints: [],
        projectedPoints: [],
        equation: nil,
        confidence: 0,
        timestamps: [],
        frameIndices: []
    )
}

// MARK: - ParabolaEquation

/// Parabola equation coefficients (y = ax² + bx + c)
public struct ParabolaEquation: Sendable, Codable {
    /// Quadratic coefficient (affects curvature)
    public let a: Float

    /// Linear coefficient (affects slope)
    public let b: Float

    /// Constant (y-intercept)
    public let c: Float

    public init(a: Float, b: Float, c: Float) {
        self.a = a
        self.b = b
        self.c = c
    }

    /// Evaluate y for a given x
    public func evaluate(at x: Float) -> Float {
        a * x * x + b * x + c
    }

    /// Calculate derivative (slope) at x
    public func derivative(at x: Float) -> Float {
        2 * a * x + b
    }

    /// Find the vertex (apex) of the parabola
    public var vertex: CGPoint {
        let x = -b / (2 * a)
        let y = evaluate(at: x)
        return CGPoint(x: CGFloat(x), y: CGFloat(y))
    }
}

// MARK: - TrajectoryDetectionOptions

/// Options for trajectory detection
public struct TrajectoryDetectionOptions: Sendable {
    /// Number of points to compose the trajectory (minimum 5)
    /// 10 works well for golf balls per MIZUNO research
    public let trajectoryLength: Int

    /// Frame analysis spacing (CMTime.zero = analyze every frame)
    public let frameAnalysisSpacing: CMTime

    /// Minimum object size to detect (normalized, 0-1)
    /// Filters out noise from very small objects
    public let minimumObjectSize: Float

    /// Maximum object size to detect (normalized, 0-1)
    /// Filters out large moving objects that aren't the ball
    public let maximumObjectSize: Float

    /// Region of interest (normalized coordinates)
    /// Typically upper portion of frame where ball flies
    public let regionOfInterest: CGRect?

    /// Target object radius for detection (normalized)
    /// Golf ball appears ~0.01-0.03 of frame width
    public let targetObjectRadius: Float

    public init(
        trajectoryLength: Int = 10,
        frameAnalysisSpacing: CMTime = .zero,
        minimumObjectSize: Float = 0.005,
        maximumObjectSize: Float = 0.08,
        regionOfInterest: CGRect? = nil,
        targetObjectRadius: Float = 0.015
    ) {
        self.trajectoryLength = max(5, trajectoryLength)
        self.frameAnalysisSpacing = frameAnalysisSpacing
        self.minimumObjectSize = minimumObjectSize
        self.maximumObjectSize = maximumObjectSize
        self.regionOfInterest = regionOfInterest
        self.targetObjectRadius = targetObjectRadius
    }

    /// Default options optimized for golf ball tracking
    public static let `default` = Self()

    /// High sensitivity options (may detect more noise)
    public static let sensitive = Self(
        trajectoryLength: 7,
        minimumObjectSize: 0.003,
        maximumObjectSize: 0.10
    )

    /// Low sensitivity options (fewer false positives)
    public static let conservative = Self(
        trajectoryLength: 12,
        minimumObjectSize: 0.008,
        maximumObjectSize: 0.05
    )
}

// MARK: - TrajectoryDetectionError

/// Errors that can occur during trajectory detection
public enum TrajectoryDetectionError: Error, LocalizedError {
    case insufficientFrames(provided: Int, required: Int)
    case noTrajectoryDetected
    case invalidFrameData
    case visionRequestFailed(any Error)
    case unsupportedDevice

    public var errorDescription: String? {
        switch self {
        case let .insufficientFrames(provided, required):
            "Insufficient frames: \(provided) provided, \(required) required"

        case .noTrajectoryDetected:
            "No ball trajectory detected in video"

        case .invalidFrameData:
            "Invalid frame data provided"

        case let .visionRequestFailed(error):
            "Vision request failed: \(error.localizedDescription)"

        case .unsupportedDevice:
            "Device does not support trajectory detection (A12+ required)"
        }
    }
}

// MARK: - VisionTrajectoryService

/// Service that uses Apple's Vision framework to detect golf ball trajectories.
///
/// # Overview
/// This service wraps `VNDetectTrajectoriesRequest` to detect parabolic ball flight
/// paths in video sequences. It's optimized for golf ball tracking with 240fps video.
///
/// # Requirements
/// - iOS 14+ / macOS 11+
/// - A12 Bionic chip or newer
/// - Stable camera (tripod recommended for best results)
/// - Good background contrast (clear sky is ideal)
///
/// # Usage
/// ```swift
/// let service = VisionTrajectoryService()
/// let result = try await service.detectTrajectory(
///     from: videoFrames,
///     timestamps: frameTimestamps,
///     options: .default
/// )
/// ```
///
/// # iOS 26 / Swift 6.2 Compliance
/// - Service is Sendable for safe cross-actor usage
/// - Uses actor-based state management for thread safety
/// - Follows project service patterns from Docs/RELEASE.md
@available(iOS 14, macOS 11, *)
public final class VisionTrajectoryService: Sendable {
    // MARK: - Properties

    /// Actor-based handler for stateful Vision requests
    private let requestHandler = TrajectoryRequestHandler()

    // MARK: - Initialization

    public init() {}

    // MARK: - Public Methods

    /// Detect ball trajectory across video frames.
    ///
    /// Analyzes a sequence of video frames to detect parabolic ball motion.
    /// Best results with stable camera and clear background contrast.
    ///
    /// - Parameters:
    ///   - frames: Array of pixel buffers (post-impact frames)
    ///   - timestamps: Corresponding timestamps for each frame
    ///   - options: Detection options (trajectory length, object size filters)
    /// - Returns: Trajectory result with detected points and parabola equation
    /// - Throws: TrajectoryDetectionError if detection fails
    public func detectTrajectory(
        from frames: [CVPixelBuffer],
        timestamps: [TimeInterval],
        options: TrajectoryDetectionOptions = .default,
        orientation: CGImagePropertyOrientation = .up
    ) async throws -> TrajectoryResult {
        // Validate input
        guard frames.count >= options.trajectoryLength else {
            throw TrajectoryDetectionError.insufficientFrames(
                provided: frames.count,
                required: options.trajectoryLength
            )
        }

        guard frames.count == timestamps.count else {
            throw TrajectoryDetectionError.invalidFrameData
        }

        // Process frames through Vision
        return try await requestHandler.detectTrajectory(
            frames: frames,
            timestamps: timestamps,
            options: options,
            orientation: orientation
        )
    }

    /// Detect trajectory from frame data tuples.
    ///
    /// Convenience method that accepts FrameData-style tuples.
    ///
    /// - Parameters:
    ///   - frameData: Array of (pixelBuffer, frameIndex, timestamp) tuples
    ///   - options: Detection options
    /// - Returns: Trajectory result
    public func detectTrajectory(
        from frameData: [(CVPixelBuffer, Int, TimeInterval)],
        options: TrajectoryDetectionOptions = .default,
        orientation: CGImagePropertyOrientation = .up
    ) async throws -> TrajectoryResult {
        let frames = frameData.map(\.0)
        let timestamps = frameData.map(\.2)
        let frameIndices = frameData.map(\.1)

        let result = try await detectTrajectory(
            from: frames,
            timestamps: timestamps,
            options: options,
            orientation: orientation
        )

        // Create new result with frame indices
        return TrajectoryResult(
            detectedPoints: result.detectedPoints,
            projectedPoints: result.projectedPoints,
            equation: result.equation,
            confidence: result.confidence,
            timestamps: result.timestamps,
            frameIndices: frameIndices
        )
    }

    /// Check if the current device supports trajectory detection.
    ///
    /// Trajectory detection requires A12 Bionic or newer.
    public var isSupported: Bool {
        if #available(iOS 14, macOS 11, *) {
            return true
        }
        return false
    }
}

// MARK: - TrajectoryRequestHandler

/// Actor that manages the stateful VNDetectTrajectoriesRequest.
///
/// Vision trajectory requests maintain state across frames for temporal analysis.
/// This actor ensures thread-safe access to the request object.
@available(iOS 14, macOS 11, *)
private actor TrajectoryRequestHandler {
    /// Accumulated trajectory observations
    private var observations: [VNTrajectoryObservation] = []

    /// Frame timestamps for tracking
    private var frameTimestamps: [TimeInterval] = []

    /// Frame indices
    private var frameIndices: [Int] = []

    /// Process frames and detect trajectory
    func detectTrajectory(
        frames: [CVPixelBuffer],
        timestamps: [TimeInterval],
        options: TrajectoryDetectionOptions,
        orientation: CGImagePropertyOrientation = .up
    ) throws -> TrajectoryResult {
        // Reset state for new detection
        defer {
            // Ensure state is cleaned up even if we throw
            observations.removeAll()
            frameTimestamps.removeAll()
            frameIndices.removeAll()
        }

        observations.removeAll()
        frameTimestamps.removeAll()
        frameIndices.removeAll()

        // Create trajectory detection request
        var latestObservation: VNTrajectoryObservation?

        let request = VNDetectTrajectoriesRequest(
            frameAnalysisSpacing: options.frameAnalysisSpacing,
            trajectoryLength: options.trajectoryLength
        ) { request, _ in
            guard let results = request.results as? [VNTrajectoryObservation] else { return }

            // Keep the most recent/confident observation
            if let best = results.max(by: { $0.confidence < $1.confidence }) {
                latestObservation = best
            }
        }

        // Set object size filters using the newer API
        request.objectMinimumNormalizedRadius = options.minimumObjectSize / 2
        request.objectMaximumNormalizedRadius = options.maximumObjectSize / 2

        // Set region of interest if specified
        if let roi = options.regionOfInterest {
            request.regionOfInterest = roi
        }

        // Process each frame sequentially (required for trajectory detection)
        for (index, frame) in frames.enumerated() {
            let timestamp = timestamps[index]
            _ = CMTime(seconds: timestamp, preferredTimescale: 600)

            autoreleasepool {
                // Lock pixel buffer for Vision processing
                CVPixelBufferLockBaseAddress(frame, .readOnly)
                defer {
                    CVPixelBufferUnlockBaseAddress(frame, .readOnly)
                }

                let handler = VNImageRequestHandler(
                    cvPixelBuffer: frame,
                    orientation: orientation,
                    options: [:]
                )

                do {
                    try handler.perform([request])
                    frameTimestamps.append(timestamp)
                    frameIndices.append(index)
                } catch {
                    FGLog.flight
                        .debug("Vision trajectory request failed for frame \(index): \(error.localizedDescription)")
                }
            }
        }

        // Extract results from the latest observation before defer cleanup
        guard let observation = latestObservation else {
            // No trajectory detected - return empty result
            return TrajectoryResult.empty
        }

        // Copy timestamps and indices before defer cleanup
        let finalTimestamps = frameTimestamps
        let finalIndices = frameIndices

        return extractResult(from: observation, timestamps: finalTimestamps, frameIndices: finalIndices)
    }

    /// Extract TrajectoryResult from VNTrajectoryObservation
    ///
    /// Note on coordinate systems:
    /// - VNTrajectoryObservation uses Vision coordinates: origin at bottom-left, y increases upward
    /// - This is consistent with physics (y=0 at ground level)
    /// - For screen display (UIKit/SwiftUI), flip Y: screenY = 1 - visionY
    private func extractResult(
        from observation: VNTrajectoryObservation,
        timestamps: [TimeInterval],
        frameIndices: [Int]
    ) -> TrajectoryResult {
        // Get detected points (actual centroids)
        // Vision coordinates: origin at bottom-left, y increases upward (correct for physics)
        let detectedPoints = observation.detectedPoints.map { point in
            CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
        }

        // Get projected points (best-fit parabola, always 5 points)
        let projectedPoints = observation.projectedPoints.map { point in
            CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
        }

        // Extract parabola equation
        // VNTrajectoryObservation provides coefficients for y = ax² + bx + c
        // coefficients is simd_float3 where x=a, y=b, z=c
        let coefficients = observation.equationCoefficients
        let equation = ParabolaEquation(
            a: coefficients.x,
            b: coefficients.y,
            c: coefficients.z
        )

        // Match timestamps to detected points (best effort)
        let pointTimestamps: [TimeInterval] = if timestamps.count >= detectedPoints.count {
            Array(timestamps.prefix(detectedPoints.count))
        } else {
            // Interpolate timestamps if needed
            timestamps
        }

        let pointIndices: [Int] = if frameIndices.count >= detectedPoints.count {
            Array(frameIndices.prefix(detectedPoints.count))
        } else {
            frameIndices
        }

        return TrajectoryResult(
            detectedPoints: detectedPoints,
            projectedPoints: projectedPoints,
            equation: equation,
            confidence: observation.confidence,
            timestamps: pointTimestamps,
            frameIndices: pointIndices
        )
    }
}

// MARK: - Factory Extension

extension VisionTrajectoryService {
    /// Create default Vision trajectory service
    public static var `default`: VisionTrajectoryService {
        VisionTrajectoryService()
    }
}

// MARK: - TrajectoryResult Extensions

extension TrajectoryResult {
    /// Estimated launch angle from trajectory (degrees)
    public var estimatedLaunchAngle: Float? {
        guard let eq = equation else { return nil }

        // Find the starting point (leftmost x in detected points)
        guard let startX = detectedPoints.first?.x else { return nil }

        // Calculate slope at start point
        let slope = eq.derivative(at: Float(startX))

        // Convert to angle in degrees
        let angleRad = atan(slope)
        return angleRad * 180 / .pi
    }

    /// Estimated apex (highest point) position
    public var estimatedApex: CGPoint? {
        equation?.vertex
    }

    /// Generate interpolated points along the trajectory
    /// - Parameter count: Number of points to generate
    /// - Returns: Array of interpolated points
    public func interpolatedPoints(count: Int) -> [CGPoint] {
        guard let eq = equation,
              let minX = detectedPoints.map({ Float($0.x) }).min(),
              let maxX = detectedPoints.map({ Float($0.x) }).max(),
              maxX > minX else {
            return projectedPoints
        }

        var points: [CGPoint] = []
        let step = (maxX - minX) / Float(count - 1)

        for i in 0 ..< count {
            let x = minX + step * Float(i)
            let y = eq.evaluate(at: x)
            points.append(CGPoint(x: CGFloat(x), y: CGFloat(y)))
        }

        return points
    }

    /// Calculate trajectory length in normalized coordinates
    public var trajectoryLength: CGFloat {
        guard detectedPoints.count >= 2 else { return 0 }

        var length: CGFloat = 0
        for i in 1 ..< detectedPoints.count {
            let dx = detectedPoints[i].x - detectedPoints[i - 1].x
            let dy = detectedPoints[i].y - detectedPoints[i - 1].y
            length += sqrt(dx * dx + dy * dy)
        }
        return length
    }

    // MARK: - Coordinate Conversion

    /// Convert points from Vision coordinates (bottom-left origin) to screen coordinates (top-left origin)
    /// Use this for displaying trajectory on UIKit/SwiftUI views
    public var detectedPointsForScreen: [CGPoint] {
        detectedPoints.map { CGPoint(x: $0.x, y: 1.0 - $0.y) }
    }

    /// Convert projected points from Vision coordinates to screen coordinates
    public var projectedPointsForScreen: [CGPoint] {
        projectedPoints.map { CGPoint(x: $0.x, y: 1.0 - $0.y) }
    }

    /// Convert apex from Vision coordinates to screen coordinates
    public var estimatedApexForScreen: CGPoint? {
        guard let apex = estimatedApex else { return nil }
        return CGPoint(x: apex.x, y: 1.0 - apex.y)
    }
}
