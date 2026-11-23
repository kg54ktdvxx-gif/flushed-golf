// MARK: - KalmanBallTracker.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Kalman filter implementation for smooth golf ball trajectory tracking.
// Reduces noise and fills gaps in ball detections.

import CoreGraphics
import Foundation

// Import constants
private typealias PhysicsConstants = CoreConstants.Physics

// MARK: - KalmanBallTracker

/// Kalman filter-based ball tracker for smooth trajectory estimation.
///
/// # Overview
/// Golf ball tracking from video often has:
/// - Missing detections (ball not detected in some frames)
/// - Noisy measurements (detection jitter)
/// - Variable detection confidence
///
/// The Kalman filter addresses these by:
/// - Predicting ball position when detection is missing
/// - Smoothing noisy measurements
/// - Weighting measurements by confidence
///
/// # Physics Model
/// Uses constant velocity model with gravity:
/// - State: [x, y, vx, vy] (position and velocity)
/// - Process noise accounts for acceleration changes
/// - Measurement noise based on detection confidence
///
/// ## Gravity in Normalized Coordinates
/// The tracker works in normalized screen coordinates (0-1). To model gravity:
///
/// **Physical gravity:** 9.81 m/s²
///
/// **Conversion to normalized coordinates:**
/// - Assume camera captures ~6m vertical field of view at golfer distance
/// - 1 normalized unit ≈ 6m
/// - Gravity ≈ 9.81 / 6 ≈ 1.6 normalized units/s²
///
/// This can be adjusted via the `cameraVerticalFOVMeters` parameter.
///
/// # Usage
/// ```swift
/// let tracker = KalmanBallTracker()
/// for detection in detections {
///     let smoothed = tracker.update(with: detection)
/// }
/// let trajectory = tracker.getSmoothedTrajectory()
/// ```
public struct KalmanBallTracker: Sendable {
    // MARK: - State

    /// Current position estimate
    private var posX: Float = 0
    private var posY: Float = 0

    /// Current velocity estimate
    private var velX: Float = 0
    private var velY: Float = 0

    /// Position uncertainty
    private var posUncertaintyX: Float = 1
    private var posUncertaintyY: Float = 1

    /// Velocity uncertainty
    private var velUncertaintyX: Float = 1
    private var velUncertaintyY: Float = 1

    /// Process noise (model uncertainty)
    private let processNoise: Float

    /// Base measurement noise
    private let baseMeasurementNoise: Float

    /// Gravity constant (normalized units per second²)
    private let gravity: Float

    /// Frame rate for time step calculations
    private let frameRate: Float

    /// History of smoothed positions
    private var smoothedPositions: [SmoothedBallPosition] = []

    /// Whether the filter has been initialized
    private var isInitialized: Bool = false

    /// Previous measurement position and frame index for velocity computation.
    /// Using measurement-to-measurement delta gives true velocity,
    /// unlike innovation/dt which only measures prediction error.
    /// Frame index tracks gaps between measurements so dt is correct.
    private var lastMeasX: Float?
    private var lastMeasY: Float?
    private var lastMeasFrameIndex: Int?

    // MARK: - Types

    /// Smoothed ball position with uncertainty estimate
    public struct SmoothedBallPosition: Sendable {
        public let frameIndex: Int
        public let timestamp: TimeInterval
        public let position: CGPoint
        public let velocity: CGPoint
        public let positionUncertainty: Float
        public let wasDetected: Bool

        public init(
            frameIndex: Int,
            timestamp: TimeInterval,
            position: CGPoint,
            velocity: CGPoint,
            positionUncertainty: Float,
            wasDetected: Bool
        ) {
            self.frameIndex = frameIndex
            self.timestamp = timestamp
            self.position = position
            self.velocity = velocity
            self.positionUncertainty = positionUncertainty
            self.wasDetected = wasDetected
        }
    }

    // MARK: - Constants

    /// Standard gravitational acceleration (m/s²)
    /// Uses centralized constant from CoreConstants.Physics
    private static let physicalGravity: Float = PhysicsConstants.gravity

    /// Default vertical field of view in meters
    /// Based on typical golf recording setup: camera 10m from golfer,
    /// capturing approximately 6m vertically
    private static let defaultVerticalFOVMeters: Float = PhysicsConstants.defaultCameraVerticalFOVMeters

    // MARK: - Initialization

    /// Create a new Kalman ball tracker.
    ///
    /// - Parameters:
    ///   - frameRate: Video frame rate (default 240 for slow-mo)
    ///   - processNoise: Process noise scale (default from CoreConstants)
    ///   - measurementNoise: Base measurement noise (default from CoreConstants)
    ///   - cameraVerticalFOVMeters: Vertical field of view in meters (default 6.0)
    ///     This determines how gravity maps to normalized coordinates.
    ///     Larger FOV = smaller apparent gravity in screen space.
    public init(
        frameRate: Float = CoreConstants.Video.defaultFrameRate,
        processNoise: Float = CoreConstants.KalmanFilters.Ball.processNoise,
        measurementNoise: Float = CoreConstants.KalmanFilters.Ball.measurementNoise,
        cameraVerticalFOVMeters: Float = CoreConstants.Physics.defaultCameraVerticalFOVMeters
    ) {
        self.frameRate = frameRate
        self.processNoise = processNoise
        self.baseMeasurementNoise = measurementNoise

        // Convert physical gravity to normalized screen coordinates
        // gravity_normalized = gravity_physical / vertical_fov_meters
        // Example: 9.81 / 6.0 ≈ 1.635 normalized units/s²
        self.gravity = Self.physicalGravity / cameraVerticalFOVMeters
    }

    /// Create a tracker with explicit gravity value for advanced use.
    ///
    /// - Parameters:
    ///   - frameRate: Video frame rate
    ///   - processNoise: Process noise scale
    ///   - measurementNoise: Base measurement noise
    ///   - normalizedGravity: Gravity in normalized units/s² (directly specified)
    public init(
        frameRate: Float,
        processNoise: Float,
        measurementNoise: Float,
        normalizedGravity: Float
    ) {
        self.frameRate = frameRate
        self.processNoise = processNoise
        self.baseMeasurementNoise = measurementNoise
        self.gravity = normalizedGravity
    }

    // MARK: - Public Methods

    /// Update the tracker with a new ball detection.
    ///
    /// - Parameters:
    ///   - position: Detected ball position (normalized 0-1)
    ///   - frameIndex: Frame index
    ///   - timestamp: Frame timestamp
    ///   - confidence: Detection confidence (0-1)
    /// - Returns: Smoothed position estimate
    public mutating func update(
        with position: CGPoint,
        frameIndex: Int,
        timestamp: TimeInterval,
        confidence: Float
    ) -> SmoothedBallPosition {
        if !isInitialized {
            // Initialize state with first detection
            posX = Float(position.x)
            posY = Float(position.y)
            velX = 0
            velY = 0
            isInitialized = true
            lastMeasX = Float(position.x)
            lastMeasY = Float(position.y)
            lastMeasFrameIndex = frameIndex

            let smoothed = SmoothedBallPosition(
                frameIndex: frameIndex,
                timestamp: timestamp,
                position: position,
                velocity: CGPoint.zero,
                positionUncertainty: sqrt(posUncertaintyX * posUncertaintyX + posUncertaintyY * posUncertaintyY),
                wasDetected: true
            )
            smoothedPositions.append(smoothed)
            return smoothed
        }

        // Time step
        let dt: Float = 1.0 / frameRate

        // Predict step
        predict(dt: dt)

        // Update step with measurement
        updateWithMeasurement(
            measX: Float(position.x),
            measY: Float(position.y),
            confidence: confidence,
            frameIndex: frameIndex
        )

        // Create smoothed position
        let smoothed = SmoothedBallPosition(
            frameIndex: frameIndex,
            timestamp: timestamp,
            position: CGPoint(x: CGFloat(posX), y: CGFloat(posY)),
            velocity: CGPoint(x: CGFloat(velX), y: CGFloat(velY)),
            positionUncertainty: sqrt(posUncertaintyX * posUncertaintyX + posUncertaintyY * posUncertaintyY),
            wasDetected: true
        )
        smoothedPositions.append(smoothed)

        return smoothed
    }

    /// Predict ball position for a frame without detection.
    ///
    /// Uses the motion model to estimate where the ball should be.
    ///
    /// - Parameters:
    ///   - frameIndex: Frame index
    ///   - timestamp: Frame timestamp
    /// - Returns: Predicted position
    public mutating func predictWithoutDetection(
        frameIndex: Int,
        timestamp: TimeInterval
    ) -> SmoothedBallPosition {
        guard isInitialized else {
            return SmoothedBallPosition(
                frameIndex: frameIndex,
                timestamp: timestamp,
                position: CGPoint.zero,
                velocity: CGPoint.zero,
                positionUncertainty: 1.0,
                wasDetected: false
            )
        }

        let dt: Float = 1.0 / frameRate

        // Predict without update (increases uncertainty)
        predict(dt: dt)

        let predicted = SmoothedBallPosition(
            frameIndex: frameIndex,
            timestamp: timestamp,
            position: CGPoint(x: CGFloat(posX), y: CGFloat(posY)),
            velocity: CGPoint(x: CGFloat(velX), y: CGFloat(velY)),
            positionUncertainty: sqrt(posUncertaintyX * posUncertaintyX + posUncertaintyY * posUncertaintyY),
            wasDetected: false
        )
        smoothedPositions.append(predicted)

        return predicted
    }

    /// Get the complete smoothed trajectory.
    public func getSmoothedTrajectory() -> [SmoothedBallPosition] {
        smoothedPositions
    }

    /// Reset the tracker for a new trajectory.
    public mutating func reset() {
        posX = 0
        posY = 0
        velX = 0
        velY = 0
        posUncertaintyX = 1
        posUncertaintyY = 1
        velUncertaintyX = 1
        velUncertaintyY = 1
        smoothedPositions.removeAll()
        isInitialized = false
        lastMeasX = nil
        lastMeasY = nil
        lastMeasFrameIndex = nil
    }

    /// Current estimated velocity (normalized units per second)
    public var currentVelocity: CGPoint {
        CGPoint(x: CGFloat(velX), y: CGFloat(velY))
    }

    /// Current estimated position
    public var currentPosition: CGPoint {
        CGPoint(x: CGFloat(posX), y: CGFloat(posY))
    }

    /// Current position uncertainty
    public var positionUncertainty: Float {
        sqrt(posUncertaintyX * posUncertaintyX + posUncertaintyY * posUncertaintyY)
    }

    // MARK: - Private Methods

    /// Predict step - propagate state forward using motion model
    private mutating func predict(dt: Float) {
        // Update position with velocity
        posX += velX * dt
        posY += velY * dt - 0.5 * gravity * dt * dt

        // Update velocity with gravity
        velY -= gravity * dt

        // Increase uncertainty (process noise)
        posUncertaintyX += processNoise
        posUncertaintyY += processNoise
        velUncertaintyX += processNoise * 10
        velUncertaintyY += processNoise * 10
    }

    /// Update step - incorporate measurement using simplified Kalman gain
    private mutating func updateWithMeasurement(measX: Float, measY: Float, confidence: Float, frameIndex: Int) {
        // Measurement noise scaled by inverse confidence
        let r = baseMeasurementNoise / max(confidence, 0.1)

        // Simplified Kalman gain calculation
        // K = P / (P + R)
        let kX = posUncertaintyX / (posUncertaintyX + r)
        let kY = posUncertaintyY / (posUncertaintyY + r)

        // Innovation (measurement residual)
        let innovationX = measX - posX
        let innovationY = measY - posY

        // Update position estimate
        posX += kX * innovationX
        posY += kY * innovationY

        // Estimate velocity from measurement-to-measurement delta.
        // Previous code used innovationX/dt (prediction error / dt) which systematically
        // underestimates velocity — during detection gaps, the prediction already accounts
        // for some of the motion, so the residual is smaller than actual velocity.
        // Fix: use actual measurement position change (measX - lastMeasX) / actualDt,
        // where actualDt accounts for gaps between measurements (not just 1/frameRate).
        if let prevMeasX = lastMeasX, let prevMeasY = lastMeasY,
           let prevFrame = lastMeasFrameIndex {
            let frameDelta = max(frameIndex - prevFrame, 1)
            let actualDt = Float(frameDelta) / frameRate

            // True measured velocity from consecutive measurement positions
            let measuredVelX = (measX - prevMeasX) / actualDt
            let measuredVelY = (measY - prevMeasY) / actualDt
            velX = velX * 0.7 + measuredVelX * 0.3
            velY = velY * 0.7 + measuredVelY * 0.3
        }

        // Track measurement positions and frame index for next velocity computation
        lastMeasX = measX
        lastMeasY = measY
        lastMeasFrameIndex = frameIndex

        // Update uncertainty
        posUncertaintyX = (1 - kX) * posUncertaintyX
        posUncertaintyY = (1 - kY) * posUncertaintyY
    }
}

// MARK: - Convenience Functions

extension KalmanBallTracker {
    /// Process a sequence of ball detections and fill gaps.
    ///
    /// - Parameters:
    ///   - detections: Array of (position, frameIndex, timestamp, confidence) tuples
    ///   - totalFrames: Total number of frames in the sequence
    /// - Returns: Complete trajectory with predictions for missing frames
    public static func processDetections(
        _ detections: [(CGPoint, Int, TimeInterval, Float)],
        totalFrames: Int,
        frameRate: Float
    ) -> [SmoothedBallPosition] {
        guard !detections.isEmpty else { return [] }

        var tracker = KalmanBallTracker(frameRate: frameRate)
        var results: [SmoothedBallPosition] = []

        // Sort detections by frame index
        let sorted = detections.sorted { $0.1 < $1.1 }

        // Create a map of frame index to detection
        var detectionMap: [Int: (CGPoint, TimeInterval, Float)] = [:]
        for (pos, frame, time, conf) in sorted {
            detectionMap[frame] = (pos, time, conf)
        }

        // Find frame range (safe: guard above ensures sorted is not empty)
        guard let firstDetection = sorted.first,
              let lastDetection = sorted.last else {
            return []
        }
        let minFrame = firstDetection.1
        let maxFrame = lastDetection.1

        // Process each frame
        for frameIndex in minFrame ... maxFrame {
            let timestamp = TimeInterval(frameIndex) / TimeInterval(frameRate)

            if let (pos, _, conf) = detectionMap[frameIndex] {
                // Have detection for this frame
                let smoothed = tracker.update(
                    with: pos,
                    frameIndex: frameIndex,
                    timestamp: timestamp,
                    confidence: conf
                )
                results.append(smoothed)
            } else {
                // No detection - predict
                let predicted = tracker.predictWithoutDetection(
                    frameIndex: frameIndex,
                    timestamp: timestamp
                )
                results.append(predicted)
            }
        }

        return results
    }
}
